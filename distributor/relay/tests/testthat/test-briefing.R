# Task 10: briefings (the files the relay writes when it stops and needs Carl), handovers and the ping.
# Nothing here starts the real toast or claude: RELAY_FAKE_TOAST (setup.R) points at relay/tests/fakes/fake_toast.R.

btext <- function(path) paste(readLines(path, warn = FALSE), collapse = "\n")
fwd <- function(x) gsub("\\", "/", x, fixed = TRUE)

# A run with a brief and spec-v1 only (no workspace): enough for briefings that read the state.
plain_run <- function(env = parent.frame()) {
  id <- toy_run(workspace_source(env = env), env = env)
  list(id = id, p = run_paths(id))
}

# Every briefing file of a run as one text.
all_briefings <- function(id) {
  f <- list.files(run_paths(id)$briefings, full.names = TRUE)
  paste(unlist(lapply(f, readLines, warn = FALSE)), collapse = "\n")
}

# A governed run (push_dirs = tests) whose last Qwen round changed one file inside push_dirs and two outside it (one of
# them new, with MARKER in its name), with a plan, a packet, a review file and a state that has everything a briefing reads.
governed_run <- function(push_dirs = "tests", env = parent.frame()) {
  fx <- review_fixture("", env = env)
  qwen_done(fx, "implement", "implement",
            list("R/f.R" = paste0("g", 1:40, " <- ", 1:40), "devel/MARKER-notes.txt" = "notes",
                 "tests/testthat/test-toy.R" = "test_that('x', 1)"))
  write_lf("# plan", native_file(fx$p$plan, "PLAN-v1.md"))
  review <- native_file(fx$p$logs, "code-1.review.md")
  write_lf(c("review text", "", "VERDICT: needs_fixes"), review)
  update_state(fx$id, push_dirs = push_dirs, last_review = review, review_session = "sess-abc123", has_code = TRUE,
               step = "review", status = "stopped", outside_warnings = "MARKERWARN: the R library changed")
  write_packet(fx$id, "code")
  pass_gates(fx)
  fx
}

# Run the real gates over the review tree and the packet the way run_review() does, so that the state holds gate
# evidence (ruling G): the review tree at its HEAD and every file now in packet/.
pass_gates <- function(fx) {
  expect_equal(gated_review_tree(fx$id)$result, "pass")
  listed <- list.files(fx$p$packet); full <- native_file(fx$p$packet, listed); diff <- listed == "DIFF.txt"
  expect_equal(gated_packet(fx$id, "review_code", files = full[!diff], diff_file = if (any(diff)) full[diff])$result, "pass")
}

# Gate evidence by hand for a run with no workspace: the files (name -> text) written into packet/ with their shas recorded.
mark_packet_gated <- function(r, files = list("DIFF.txt" = "x")) {
  dir.create(r$p$packet, showWarnings = FALSE)
  for (f in names(files)) write_lf(files[[f]], file.path(r$p$packet, f))
  full <- native_file(r$p$packet, names(files))
  update_state(r$id, packet_gated = as.list(stats::setNames(vapply(full, file_sha256, ""), full)))
}

# ---- the layout and the continue block --------------------------------------------------------------------------------

test_that("a carl briefing has the four parts and a continue block naming the files", {
  r <- governed_run(push_dirs = NULL); id <- r$id                               # gate evidence for the tree and the packet
  b <- readLines(write_briefing(id, "carl", c("## Recap", "", "reviewer's text"), cause = "anyway"))
  expect_equal(b[1], paste0("# run ", id, ": carl"))
  expect_true("Cause: anyway" %in% b)
  expect_true("reviewer's text" %in% b)
  expect_true(any(grepl("answers/answer-01.md", b, fixed = TRUE)))
  expect_true(any(grepl("relay.R continue", b, fixed = TRUE)))
  expect_true(any(grepl("claude --resume", b, fixed = TRUE)))
  # the starting prompt names the briefing, the brief and the newest spec, by absolute path with forward slashes
  txt <- paste(b, collapse = "\n")
  for (f in c(file.path(r$p$briefings, "01-carl.md"), r$p$brief, file.path(r$p$spec, "spec-v1.md"))) {
    expect_true(grepl(fwd(f), txt, fixed = TRUE), info = f)
  }
  expect_true(grepl("spec/spec-v2.md", txt, fixed = TRUE))                 # the changed spec, if the decision needs one
  expect_true(grepl(paste0("relay.R continue ", id), txt, fixed = TRUE))
  expect_false(grepl("\\", txt, fixed = TRUE))                              # paths in continue blocks use /
})

test_that("a briefing glosses its cause on line 5 and keeps its 4 header lines (dry-run fix 2, E)", {
  r <- plain_run()
  expect_equal(BRIEFING_CAUSE_GLOSS[["anyway"]],
               paste("(anyway: this question would have come up working with Claude alone; the discussion is logged, and only an",
                     "estimate of its re-reading of the run's files counts against the relay.)"))
  expect_equal(BRIEFING_CAUSE_GLOSS[["relay"]], "(relay: the relay caused this stop; the discussion counts against the relay.)")
  for (cause in c("anyway", "relay")) {
    path <- write_briefing(r$id, "harness", "body", cause = cause)
    b <- readLines(path, warn = FALSE)
    expect_equal(b[1:4], c(paste0("# run ", r$id, ": harness"), "", paste0("Cause: ", cause), ""))
    expect_equal(b[5], BRIEFING_CAUSE_GLOSS[[cause]])
    expect_equal(briefing_file_cause(path), cause)
  }
})

test_that("a quoted reviewer briefing appears without its own Cause line; its cause is still the header's (E)", {
  r <- plain_run(); id <- r$id
  dir.create(r$p$logs, showWarnings = FALSE)
  review <- native_file(r$p$logs, "code-1.review.md")
  for (case in list(c("Cause: anyway", "anyway"), c("**Cause: relay**", "relay"), c("Cause: `anyway`", "anyway"))) {
    write_lf(c("- [carl] which?", "", "## Briefing for Carl", "### Recap", "QUOTED-MARKER", case[1], "", "VERDICT: needs_carl"), review)
    parts <- carl_briefing(id, read_state(id), review)
    path <- write_briefing(id, "carl", parts$body, cause = parts$cause)
    b <- readLines(path, warn = FALSE)
    expect_true("QUOTED-MARKER" %in% b, info = case[1])
    expect_false(case[1] %in% b[-3], info = case[1])                                     # line 3 is the header's own
    expect_equal(grep(REVIEW_CAUSE_LINE, b, ignore.case = TRUE), 3L, info = case[1])      # only the header's own line
    expect_equal(briefing_file_cause(path), case[2], info = case[1])
  }
})

test_that("a continue block names the next spec version", {
  r <- plain_run()
  write_lf("v2", native_file(r$p$spec, "spec-v2.md"))
  txt <- btext(write_briefing(r$id, "harness", "body"))
  expect_true(grepl(fwd(file.path(r$p$spec, "spec-v2.md")), txt, fixed = TRUE))
  expect_true(grepl("spec/spec-v3.md", txt, fixed = TRUE))
})

test_that("briefings are numbered and counted in state", {
  r <- plain_run(); id <- r$id
  expect_equal(read_state(id)$briefing_count, 0L)
  p1 <- write_briefing(id, "carl", "one")
  expect_equal(basename(p1), "01-carl.md")
  expect_equal(read_state(id)$briefing_count, 1L)
  p2 <- write_briefing(id, "harness", "two")
  expect_equal(basename(p2), "02-harness.md")
  expect_equal(read_state(id)$briefing_count, 2L)
  expect_true(grepl("answers/answer-02.md", btext(p2), fixed = TRUE))       # the answer file takes the briefing's number
  expect_true(file.exists(p2))
  expect_error(write_briefing(id, "nonsense", "x"), "kind")
  expect_error(write_briefing(id, "carl", "x", cause = "because"), "cause")
  expect_equal(read_state(id)$briefing_count, 2L)                           # a refused call changes nothing
})

test_that("write_briefing raises the count before it writes: a left-over file never blocks later briefings (final review M6)", {
  r <- plain_run(); id <- r$id
  dir.create(run_paths(id)$briefings, showWarnings = FALSE)
  write_lf("left over", briefing_path(id, 1, "carl"))
  expect_error(write_briefing(id, "carl", "one"), "exists already")
  expect_equal(read_state(id)$briefing_count, 1L)                           # the number is used up, not reused
  expect_equal(basename(write_briefing(id, "harness", "two")), "02-harness.md")
  expect_equal(read_state(id)$briefing_count, 2L)
})

test_that("the kinds that a Claude session may take up get a continue block; the others do not", {
  r <- plain_run(); id <- r$id
  has_continue <- function(kind, body = "x") grepl("claude --resume|relay.R continue", btext(write_briefing(id, kind, body)))
  for (k in c("carl", "ceiling", "harness", "outside")) expect_true(has_continue(k), info = k)
  expect_false(has_continue("refused", "x"))
  expect_false(has_continue("done", "x"))
})

test_that("a continue block names the gated copies in packet/, the review in logs/ and never ws/.relay (R2)", {
  fx <- governed_run(push_dirs = NULL)
  txt <- btext(write_briefing(fx$id, "carl", "x"))
  for (f in c("PLAN.md", "REPORT.md", "DIFF.txt")) expect_true(grepl(paste0(fwd(file.path(fx$p$packet, f))), txt, fixed = TRUE), info = f)
  expect_true(grepl(fwd(file.path(fx$p$logs, "code-1.review.md")), txt, fixed = TRUE))
  expect_false(grepl(".relay", txt, fixed = TRUE))
  expect_false(grepl(fwd(fx$p$ws), txt, fixed = TRUE))
  expect_true(grepl("claude --resume sess-abc123", txt, fixed = TRUE))
  # a governed source whose review folder has no sync.conf fails the deny-rule check: no resume line, and no error text
  update_state(fx$id, push_dirs = "tests")
  txt2 <- btext(write_briefing(fx$id, "carl", "x"))
  expect_false(grepl("claude --resume", txt2, fixed = TRUE))
  expect_true(grepl("left out", txt2, fixed = TRUE))
})

mark_tree_gated <- function(r) update_state(r$id, tree_gated_head = git_one(r$p$review, c("rev-parse", "HEAD")))

test_that("the backup resume command repeats the deny rules, each quoted so that a path with a space stays one argument (T10.3, I4)", {
  repo <- workspace_source(files = list("README.md" = "x", "sync.conf" = "push_dirs = analysis", "analysis/a.R" = "1",
                                        "my notes/x.txt" = "n", "devel/b.R" = "2"))
  id <- toy_run(repo); p <- run_paths(id)
  make_workspace(id)
  mark_packet_gated(list(id = id, p = p)); mark_tree_gated(list(id = id, p = p))
  update_state(id, push_dirs = "analysis", review_session = "sess-abc123")
  rules <- review_deny_rules(p$review, "analysis")
  expect_true(any(grepl("my notes", rules, fixed = TRUE)))                  # the rule that holds a space
  txt <- btext(write_briefing(id, "carl", "x"))
  # I4: the rules name folders outside push_dirs, so the command is in a file for Carl's terminal, not in the briefing
  expect_false(grepl("devel|my notes|--disallowedTools|claude --resume", txt))
  expect_true(grepl("the resume command is in logs/backup_resume-01.ps1. Open it in your own terminal, not through Claude.", txt, fixed = TRUE))
  ps1 <- native_file(p$logs, "backup_resume-01.ps1")
  expect_equal(readBin(ps1, "raw", 4L), as.raw(c(0xEF, 0xBB, 0xBF, 0x63)))  # UTF-8 with a BOM (PowerShell 5.1), then "c"
  line <- sub("^﻿", "", readLines(ps1, warn = FALSE, encoding = "UTF-8"))
  expect_length(line, 1L)
  expect_true(startsWith(line, "cd "))
  expect_false(grepl("\\", line, fixed = TRUE))
  # parse it the way PowerShell does: a function `claude` prints its arguments one per line
  script <- withr::local_tempfile(fileext = ".ps1")
  write_lf(c("function claude { $args | ForEach-Object { $_ } }", line, "(Get-Location).Path"), script)
  r <- run_prog("powershell", c("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script), wd = tempdir(), timeout = 120)
  out <- strsplit(gsub("\r", "", r$stdout, fixed = TRUE), "\n", fixed = TRUE)[[1]]
  # M1: the same flags as the review call it resumes (claude_call(): --strict-mcp-config, --tools Read,Grep,Glob)
  expect_equal(out[-length(out)], c("--resume", "sess-abc123", "--fork-session", "--add-dir", fwd(p$review), "--setting-sources", "user",
                                    "--strict-mcp-config", "--tools", "Read,Grep,Glob", "--disallowedTools", rules))
  expect_equal(tolower(normalizePath(out[length(out)])), tolower(normalizePath(p$packet)))
  # a source without sync.conf has no rules and no --disallowedTools
  # (the command stays inline, and no file is written)
  repo2 <- workspace_source()
  r2 <- list(id = toy_run(repo2)); r2$p <- run_paths(r2$id); make_workspace(r2$id)
  update_state(r2$id, review_session = "sess-abc123")
  mark_packet_gated(r2); mark_tree_gated(r2)
  txt2 <- btext(write_briefing(r2$id, "carl", "x"))
  expect_true(grepl("--strict-mcp-config --tools 'Read,Grep,Glob'", txt2, fixed = TRUE))
  expect_false(grepl("--disallowedTools|backup_resume", txt2))
  expect_length(list.files(r2$p$logs, pattern = "^backup_resume"), 0L)
  # without gate evidence for the packet folder the resume line (it starts there) is left out
  r3 <- list(id = toy_run(repo2)); r3$p <- run_paths(r3$id); make_workspace(r3$id)
  update_state(r3$id, review_session = "sess-abc123"); mark_tree_gated(r3)
  dir.create(r3$p$packet, showWarnings = FALSE); write_lf("ungated", file.path(r3$p$packet, "DIFF.txt"))
  expect_false(grepl("claude --resume", btext(write_briefing(r3$id, "carl", "x")), fixed = TRUE))
  # without a tree-gate pass at the current HEAD the line is left out too (it adds the review folder)
  r4 <- list(id = toy_run(repo2)); r4$p <- run_paths(r4$id); make_workspace(r4$id)
  update_state(r4$id, review_session = "sess-abc123"); mark_packet_gated(r4)
  txt4 <- btext(write_briefing(r4$id, "carl", "x"))
  expect_false(grepl("claude --resume", txt4, fixed = TRUE))
  expect_false(grepl(fwd(r4$p$review), txt4, fixed = TRUE))
})

# I4 (DEMO6 inverted): a base folder outside push_dirs is never named in a briefing, and the review tree is only handed
# over with a tree-gate pass at its current HEAD.
test_that("I4: a folder outside push_dirs never appears in a briefing; the resume command is in a file; no tree pass, no line", {
  local_gate_policy()
  repo <- workspace_source(files = list("README.md" = "x", "sync.conf" = "push_dirs = tests", "tests/test-a.R" = "1",
                                        "PRIVATE-cohort-names/a.txt" = "n", "doc/identifiers.tsv" = c("name\tpattern", "xq\tXQ[0-9]{5}")))
  fx <- claude_fixture("", repo = repo)
  make_workspace(fx$id)
  expect_equal(gate_workspace(fx$id)$result, "pass")
  update_state(fx$id, base_counts = list(passed = 5, failed = 0))
  qwen_done(fx, "implement", "implement", list("tests/test-b.R" = "2"))
  update_state(fx$id, push_dirs = "tests", review_session = "sess-abc123", has_code = TRUE, step = "review")
  write_packet(fx$id, "code")
  pass_gates(fx)
  rules <- review_deny_rules(fx$p$review, "tests")
  expect_true(any(grepl("PRIVATE-cohort-names", rules, fixed = TRUE)))
  kinds <- list(carl = "x", ceiling = briefing_body(fx$id, "ceiling"), harness = briefing_body(fx$id, "harness"),
                outside = briefing_body(fx$id, "outside", names = "guard"))
  for (k in names(kinds)) write_briefing(fx$id, k, kinds[[k]])
  txt <- all_briefings(fx$id)
  expect_false(grepl("PRIVATE-cohort-names", txt, fixed = TRUE))
  expect_equal(length(gregexpr("backup_resume-0[1-4].ps1", txt)[[1]]), 4L)    # (b) names the file once per briefing ...
  one <- btext(file.path(fx$p$briefings, "01-carl.md"))
  expect_equal(length(gregexpr("backup_resume", one, fixed = TRUE)[[1]]), 1L)  # ... and only in part (b), never in the prompt (a)
  for (n in 1:4) {
    cmd <- readLines(native_file(fx$p$logs, sprintf("backup_resume-%02d.ps1", n)), warn = FALSE)
    expect_true(grepl("PRIVATE-cohort-names", cmd, fixed = TRUE), info = n)   # the command does hold the rules
  }
  # (2) a new folder is snapshotted and no tree gate has passed at the new HEAD: no folder name, no review path, no file
  qwen_done(fx, "fix-1", "fix", list("PRIVATE-new-folder/x.txt" = "y", "tests/test-c.R" = "3"))
  path <- write_briefing(fx$id, "carl", "x")
  txt5 <- btext(path)
  expect_false(grepl("PRIVATE-new-folder|PRIVATE-cohort-names", txt5))
  expect_false(grepl(fwd(fx$p$review), txt5, fixed = TRUE))
  expect_false(grepl("claude --resume", txt5, fixed = TRUE))
  expect_false(file.exists(native_file(fx$p$logs, "backup_resume-05.ps1")))
})

test_that("without a review session the backup line is left out and says so", {
  r <- plain_run()
  txt <- btext(write_briefing(r$id, "carl", "x"))
  expect_false(grepl("claude --resume", txt, fixed = TRUE))
  expect_true(grepl("no review session", txt, fixed = TRUE))
})

# ---- handover and takeover_failed ---------------------------------------------------------------------------------------

test_that("handover and takeover_failed briefings never mention relay continue (a takeover prompt instead)", {
  fx <- governed_run(push_dirs = NULL)
  for (k in c("handover", "takeover_failed")) {
    txt <- btext(write_briefing(fx$id, k, briefing_body(fx$id, k)))
    expect_false(grepl("relay(\\.R)? continue", txt), info = k)
    expect_false(grepl("answers/answer-", txt, fixed = TRUE), info = k)
    expect_true(grepl("take over", txt, ignore.case = TRUE), info = k)
    expect_true(grepl(fwd(file.path(fx$p$packet, "DIFF.txt")), txt, fixed = TRUE), info = k)
    expect_false(grepl(".relay", txt, fixed = TRUE), info = k)               # R2: never ws/.relay
  }
})

test_that("a handover body has the diff stat, the test counts, what is settled and what is open (item 6)", {
  fx <- governed_run(push_dirs = NULL)
  txt <- btext(write_briefing(fx$id, "handover", briefing_body(fx$id, "handover")))
  expect_true(grepl("tests/testthat/test-toy.R", txt, fixed = TRUE))        # the diff stat of ws against base
  expect_true(grepl("3 files changed", txt, fixed = TRUE))
  expect_true(grepl("passed 5, failed 0", txt, fixed = TRUE))               # the last test counts
  expect_true(grepl(fwd(file.path(fx$p$packet, "PLAN.md")), txt, fixed = TRUE))    # the current plan: the gated copy
  expect_true(grepl("needs_fixes", txt, fixed = TRUE))                       # the last verdict
  expect_true(grepl(fwd(file.path(fx$p$logs, "code-1.review.md")), txt, fixed = TRUE))   # what is open
  expect_true(grepl(fwd(fx$p$ws), txt, fixed = TRUE))                        # take it over in ws ...
  expect_true(grepl(fwd(read_brief(fx$p$brief)$fields$repo), txt, fixed = TRUE))   # ... or in the real repo
})

test_that("takeover_failed names its reason in fixed words and refuses an unknown one", {
  fx <- governed_run(push_dirs = NULL)
  expect_true(grepl("changed nothing", paste(briefing_body(fx$id, "takeover_failed", reason = "empty_diff"), collapse = " ")))
  expect_error(briefing_body(fx$id, "takeover_failed", reason = "see MARKER-reason"))
})

# ---- the gate, and what never reaches a Claude session after it (T9.2, T10.2, R3) -------------------------------------

gate_hit_fixture <- function(env = parent.frame()) {
  r <- plain_run(env)
  hits <- data.frame(file = c("devel/MARKER-hit-a.txt", "devel/MARKER-hit-b.txt"), shape = c("xq", "xq"), stringsAsFactors = FALSE)
  gate_log(r$id, "review_code", "a", list(result = "hit", hits = hits, error = "", detail = ""))
  c(r, list(hits = hits))
}

test_that("a gate briefing gives counts and shape names, names logs/gate_hits.tsv, has no hit file and no starting prompt (T10.2)", {
  r <- gate_hit_fixture()
  txt <- btext(write_briefing(r$id, "gate", briefing_body(r$id, "gate", hits = r$hits)))
  expect_false(grepl("MARKER-hit", txt, fixed = TRUE))                        # no hit file path
  expect_true(grepl("logs/gate_hits.tsv", txt, fixed = TRUE))
  expect_true(grepl("open this in your own terminal, not through Claude", txt, fixed = TRUE))
  expect_true(grepl("2 file(s)", txt, fixed = TRUE))                          # counts ...
  expect_true(grepl("xq", txt, fixed = TRUE))                                 # ... and shape names
  expect_false(grepl("starting prompt", txt, ignore.case = TRUE))
  expect_false(grepl("claude --resume|answers/answer-|packet/", txt))
  expect_false(grepl("devel/", txt, fixed = TRUE))
})

test_that("the general gate-stop briefing gives the vouch and continue lines for PowerShell with the run id", {
  r <- gate_hit_fixture()
  body <- paste(briefing_body(r$id, "gate", hits = r$hits), collapse = "\n")
  relay_r <- ps_arg(slash_path(file.path(relay_root(), "relay.R")))
  expect_true(grepl(paste0("To vouch for the matched file(s), PowerShell: Rscript ", relay_r, " vouch ", r$id), body, fixed = TRUE))
  expect_true(grepl(paste0("Then continue, PowerShell: Rscript ", relay_r, " continue ", r$id), body, fixed = TRUE))
  expect_true(grepl("continue accepts those vouches by itself and says so. Hits on lines added in the diff cannot be vouched: edit the file instead.",
                    body, fixed = TRUE))
})

test_that("the answer and review-to-Qwen gate bodies are unchanged", {
  r <- gate_hit_fixture()
  said <- "the send gate matched 1 identifier(s) of shape(s) xq"
  ans <- paste(briefing_body(r$id, "gate", answer = list(file = "answers/answer-01.md", said = said)), collapse = "\n")
  rev <- paste(briefing_body(r$id, "gate", review = list(file = "logs/code-1.review.md", said = said)), collapse = "\n")
  for (txt in list(ans, rev)) {
    expect_false(grepl("To vouch for the matched file(s)", txt, fixed = TRUE))   # no vouch line in either ...
    expect_false(grepl("Then continue, PowerShell", txt, fixed = TRUE))
    expect_true(grepl("A vouch in the data guard does not clear this check", txt, fixed = TRUE))   # ... existing text intact
  }
  expect_true(grepl("stopped one of your answers", ans, fixed = TRUE))
  expect_true(grepl("stopped the last review", rev, fixed = TRUE))
})

test_that("a gate error briefing quotes only the fixed message, never stderr, and with after_gate names no packet/ (T9.2, R3)", {
  r <- gate_hit_fixture()
  p <- r$p
  write_lf("review", native_file(p$logs, "code-1.review.md")); update_state(r$id, last_review = native_file(p$logs, "code-1.review.md"),
                                                                              review_session = "sess-abc123")
  mark_packet_gated(r)                                                          # evidence exists: after_gate must still win
  gate_stderr_log(r$id, "review_code", "STDERR-MARKER: the scanner said something about devel/MARKER-hit-a.txt")
  msg <- "gate scanner: file unreadable"
  gate_log(r$id, "review_code", "a", list(result = "error", hits = r$hits[0, ], error = msg, detail = "STDERR-MARKER detail"))
  txt <- btext(write_briefing(r$id, "harness", briefing_body(r$id, "harness", message = msg, after_gate = TRUE), after_gate = TRUE))
  expect_true(grepl(msg, txt, fixed = TRUE))                                    # the fixed message is the cause
  expect_false(grepl("packet", txt, fixed = TRUE))                              # not a word about packet/
  expect_true(grepl(fwd(p$briefings), txt, fixed = TRUE))
  expect_false(grepl("code-1.review.md", txt, fixed = TRUE))                   # counts only: no review named either (final fix 2)
  expect_true(grepl("relay.R continue", txt, fixed = TRUE))
  expect_false(grepl("claude --resume", txt, fixed = TRUE))                     # the backup resume starts in packet/
  # a message that is not one of the fixed gate messages is never quoted
  txt2 <- paste(briefing_body(r$id, "harness", message = "STDERR-MARKER from the scanner", after_gate = TRUE), collapse = "\n")
  expect_false(grepl("STDERR-MARKER", txt2, fixed = TRUE))
  # after_gate = TRUE forces the counts-only form in every kind, also where gate evidence exists
  for (k in c("handover", "takeover_failed", "carl", "ceiling", "outside")) {
    body <- if (k %in% c("handover", "takeover_failed")) briefing_body(r$id, k, after_gate = TRUE) else "x"
    t <- btext(write_briefing(r$id, k, body, after_gate = TRUE))
    expect_false(grepl("packet", t, fixed = TRUE), info = k)
    expect_false(grepl("STDERR-MARKER", t, fixed = TRUE), info = k)
  }
  # without after_gate the same evidence does let the packet be named (so the loop above tests the switch)
  expect_true(grepl("packet", btext(write_briefing(r$id, "carl", "x")), fixed = TRUE))
})

# Ruling G: a briefing names a file only when the state shows that exactly that content was gated and passed.
no_packet_word <- function(txt, info) expect_false(grepl("packet", txt, fixed = TRUE), info = info)

test_that("G1: a path-name hit in the review tree keeps every file name out of the diff stat (DEMO3 inverted, C1)", {
  fx <- governed_run(push_dirs = NULL)
  expect_true(grepl("tests/testthat/test-toy.R", btext(write_briefing(fx$id, "handover", briefing_body(fx$id, "handover"))), fixed = TRUE))
  qwen_done(fx, "fix-1", "fix", list("tests/XQ12345-data.R" = "1"))            # a new snapshot, then the tree gate hits on a path name
  g <- gated_review_tree(fx$id)
  expect_equal(g$result, "hit")
  expect_true(any(grepl("XQ12345", g$hits$file, fixed = TRUE)))
  for (k in c("handover", "takeover_failed", "done")) {
    txt <- btext(write_briefing(fx$id, k, briefing_body(fx$id, k)))
    expect_false(grepl("XQ12345", txt, fixed = TRUE), info = k)
    expect_false(grepl("test-toy.R", txt, fixed = TRUE), info = k)              # counts only: no name at all
    expect_true(grepl("File names are not listed", txt, fixed = TRUE), info = k)
    expect_true(grepl("4 file(s) changed", txt, fixed = TRUE), info = k)
  }
})

test_that("G2: a review-tree pass after a packet hit does not make the withheld packet nameable (DEMO2 inverted, I1a)", {
  fx <- governed_run(push_dirs = NULL)
  qwen_done(fx, "fix-1", "fix", list("tests/testthat/test-toy.R" = "test_that('y', 2)"), report = "Done, see XQ12345.")
  ev <- run_review(fx$id, "code")
  expect_equal(ev$event, "gate_hit")
  expect_true(any(grepl("XQ12345", readLines(file.path(fx$p$packet, "REPORT.md"), warn = FALSE), fixed = TRUE)))
  expect_equal(gated_review_tree(fx$id)$result, "pass")                         # the driver gates the review tree before a handover
  for (k in c("handover", "carl", "harness", "done")) {
    body <- if (k == "carl") "x" else briefing_body(fx$id, k)
    no_packet_word(btext(write_briefing(fx$id, k, body)), k)
  }
})

test_that("G3: an R error inside write_packet leaves no packet evidence, so no packet file is named (DEMO4 inverted, I1b)", {
  fx <- governed_run(push_dirs = NULL)
  qwen_done(fx, "fix-1", "fix", list("tests/testthat/test-toy.R" = "test_that('y', 2)"), report = "UNGATED-QWEN-MARKER")
  ev <- run_review(fx$id, "rereview")                                           # no last_review_commit: write_packet stops after REPORT.md
  expect_equal(ev$event, "harness_error")
  expect_true(any(grepl("UNGATED-QWEN-MARKER", readLines(file.path(fx$p$packet, "REPORT.md"), warn = FALSE), fixed = TRUE)))
  expect_null(read_state(fx$id)$packet_gated)
  for (k in c("harness", "carl", "handover")) {
    body <- if (k == "carl") "x" else briefing_body(fx$id, k)
    no_packet_word(btext(write_briefing(fx$id, k, body)), k)
  }
})

test_that("G4: missing or stale evidence gives counts only and names no packet file", {
  fx <- governed_run(push_dirs = NULL)
  names_packet <- function() grepl("packet", btext(write_briefing(fx$id, "carl", "x")), fixed = TRUE)
  names_files <- function() grepl("test-toy.R", btext(write_briefing(fx$id, "handover", briefing_body(fx$id, "handover"))), fixed = TRUE)
  expect_true(names_packet()); expect_true(names_files())                       # control: the evidence is good
  good_head <- read_state(fx$id)$tree_gated_head
  # a packet file changed after the gate
  write_lf("changed after the gate", file.path(fx$p$packet, "REPORT.md"))
  expect_false(names_packet())
  # the record is missing
  update_state(fx$id, packet_gated = NULL)
  expect_false(names_packet())
  # a record of everything now on disk makes it nameable; an extra file the gate never saw does not
  full <- native_file(fx$p$packet, list.files(fx$p$packet))
  update_state(fx$id, packet_gated = as.list(stats::setNames(vapply(full, file_sha256, ""), full)))
  expect_true(names_packet())
  write_lf("extra", file.path(fx$p$packet, "EXTRA.md"))
  expect_false(names_packet())
  # the tree evidence: missing, another commit, or HEAD moved after the pass
  expect_true(names_files())
  update_state(fx$id, tree_gated_head = NULL); expect_false(names_files())
  update_state(fx$id, tree_gated_head = "0123456789abcdef0123456789abcdef01234567"); expect_false(names_files())
  update_state(fx$id, tree_gated_head = good_head); expect_true(names_files())
  qwen_done(fx, "fix-1", "fix", list("tests/testthat/test-more.R" = "1"))      # HEAD moves
  expect_false(names_files())
})

test_that("G5: the recording helpers clear the evidence before a gate run, so a hit or an error leaves it empty", {
  fx <- governed_run(push_dirs = NULL)
  expect_true(is.character(read_state(fx$id)$tree_gated_head))
  expect_true(length(unlist(read_state(fx$id)$packet_gated)) > 0L)
  # a second tree gate that hits (a new file with an identifier in its name, same HEAD is not needed: the clear is first)
  write_lf("1", file.path(fx$p$review, "tests", "XQ12345-late.R"))
  expect_equal(gated_review_tree(fx$id)$result, "hit")
  expect_null(read_state(fx$id)$tree_gated_head)
  # a second packet gate that hits: a packet file now holds an identifier
  write_lf("XQ12345", file.path(fx$p$packet, "REPORT.md"))
  listed <- list.files(fx$p$packet); full <- native_file(fx$p$packet, listed); diff <- listed == "DIFF.txt"
  expect_equal(gated_packet(fx$id, "review_code", files = full[!diff], diff_file = full[diff])$result, "hit")
  expect_null(read_state(fx$id)$packet_gated)
})

test_that("I2: the handover never names plan/PLAN-vN.md; the gated copy only with packet evidence, never called approved (DEMO5 inverted)", {
  fx <- governed_run(push_dirs = NULL)
  txt <- btext(write_briefing(fx$id, "handover", briefing_body(fx$id, "handover")))
  expect_true(grepl(fwd(file.path(fx$p$packet, "PLAN.md")), txt, fixed = TRUE))   # gated copy, as of the last review
  expect_false(grepl("PLAN-v1.md", txt, fixed = TRUE))
  expect_false(grepl("approved", txt, ignore.case = TRUE))
  write_lf("# plan v2 with XQ54321", native_file(fx$p$plan, "PLAN-v2.md"))
  ev <- run_review(fx$id, "code")
  expect_equal(ev$event, "gate_hit")                                            # PLAN.md in the packet holds the identifier
  txt2 <- btext(write_briefing(fx$id, "handover", briefing_body(fx$id, "handover")))
  expect_false(grepl("packet", txt2, fixed = TRUE))
  expect_false(grepl("PLAN-v2.md", txt2, fixed = TRUE))
  expect_true(grepl("Plan version 2 exists", txt2, fixed = TRUE))
})

test_that("I3: a takeover prompt names the briefing's own file, also when another briefing was written in between", {
  fx <- governed_run(push_dirs = NULL)
  for (k in c("handover", "takeover_failed")) {
    body <- briefing_body(fx$id, k)
    write_briefing(fx$id, "carl", "a briefing written between building the body and writing it")
    path <- write_briefing(fx$id, k, body)
    txt <- btext(path)
    expect_true(grepl(paste0("briefings/", basename(path), " (this briefing)"), txt, fixed = TRUE), info = k)
    expect_false(grepl("@@", txt, fixed = TRUE), info = k)
  }
})

test_that("M2: an unsafe shape name in hits stays out of the gate body; a last_review outside logs/ is not named", {
  r <- plain_run()
  hits <- data.frame(file = c("a", "b"), shape = c("xq", "evil shape; MARKER-shape"), stringsAsFactors = FALSE)
  expect_false(any(grepl("MARKER", briefing_body(r$id, "gate", hits = hits), fixed = TRUE)))
  expect_true(any(grepl("xq", briefing_body(r$id, "gate", hits = hits), fixed = TRUE)))
  dir.create(file.path(r$p$ws, ".relay"), recursive = TRUE)
  write_lf("qwen text", file.path(r$p$ws, ".relay", "MARKER-review.md"))
  update_state(r$id, last_review = file.path(r$p$ws, ".relay", "MARKER-review.md"))
  expect_false(grepl("MARKER-review", btext(write_briefing(r$id, "carl", "x")), fixed = TRUE))
  expect_false(grepl("MARKER-review", paste(briefing_body(r$id, "handover"), collapse = "\n"), fixed = TRUE))
})

test_that("M3: a diff stat that cannot be built says so in fixed words and writes a fixed line to the driver log", {
  r <- plain_run()                                                              # no review repo
  txt <- paste(briefing_body(r$id, "handover"), collapse = "\n")
  expect_true(grepl("could not be summarised (see logs/driver.log)", txt, fixed = TRUE))
  expect_true(grepl("could not be summarised", btext(r$p$driver_log), fixed = TRUE))
  expect_false(grepl("fatal|rev-parse", btext(r$p$driver_log)))
})

test_that("M4: outside briefings gloss each check name; brief.md is left out when it may have been rewritten", {
  fx <- governed_run(push_dirs = NULL)
  b <- paste(briefing_body(fx$id, "outside", names = c("claude_hooks", "run_control")), collapse = "\n")
  expect_true(grepl("claude_hooks (your Claude Code hooks folder)", b, fixed = TRUE))
  expect_true(grepl("run_control (this run's own control files", b, fixed = TRUE))
  brief <- fwd(fx$p$brief)
  expect_true(grepl(paste0("- ", brief, " (the task brief)"), btext(write_briefing(fx$id, "outside", b)), fixed = TRUE))
  t2 <- btext(write_briefing(fx$id, "outside", b, untrusted_brief = TRUE))      # run_control: the gated copy instead
  expect_false(grepl(brief, t2, fixed = TRUE))
  expect_true(grepl(fwd(file.path(fx$p$packet, "BRIEF.md")), t2, fixed = TRUE))
  write_lf("rewritten by Qwen's shell", fx$p$brief)                            # a changed brief.md is not named either (sha check)
  t3 <- btext(write_briefing(fx$id, "carl", "x"))
  expect_false(grepl(paste0("- ", brief), t3, fixed = TRUE))
})

test_that("an untrusted takeover_failed or handover briefing leaves brief.md out of its starting prompt (Task 11 review, M6)", {
  fx <- governed_run(push_dirs = NULL)
  brief <- fwd(fx$p$brief)
  for (k in c("takeover_failed", "handover")) {
    trusted <- btext(write_briefing(fx$id, k, briefing_body(fx$id, k)))
    expect_true(grepl(paste0("- ", brief, " (the task brief)"), trusted, fixed = TRUE), info = k)
    expect_false(grepl("@@BRIEFING_", trusted, fixed = TRUE), info = k)                       # every placeholder filled in
    untrusted <- btext(write_briefing(fx$id, k, briefing_body(fx$id, k), untrusted_brief = TRUE))
    expect_false(grepl(brief, untrusted, fixed = TRUE), info = k)
    expect_true(grepl(" (this briefing)", untrusted, fixed = TRUE), info = k)
  }
})

test_that("a gate error briefing needs one of the fixed gate messages to quote it", {
  r <- plain_run()
  expect_equal(sum(grepl("class refused", briefing_body(r$id, "harness", message = "class refused: only class a may be sent",
                                                           after_gate = TRUE))), 1L)
})

# ---- the other bodies -----------------------------------------------------------------------------------------------------

test_that("refused, outside, ceiling and harness bodies are plain language with the four parts", {
  fx <- governed_run(push_dirs = NULL)
  update_state(fx$id, stop = list(kind = "ceiling", resume_step = "fix", briefing = 1L, n = 1L, what = "hours"), active_seconds = 11 * 3600)
  four <- c("## Recap", "## The question or decision", "## Options", "## What the relay does after the answer")
  for (b in list(briefing_body(fx$id, "refused"), briefing_body(fx$id, "outside", names = c("claude_hooks", "guard")),
                 briefing_body(fx$id, "ceiling"), briefing_body(fx$id, "harness"),
                 briefing_body(fx$id, "gate", hits = data.frame(file = "a", shape = "xq")))) {
    expect_true(all(four %in% b))
  }
  expect_true(any(grepl("11", briefing_body(fx$id, "ceiling"))))              # hours used
  expect_true(any(grepl("claude_hooks (your Claude Code hooks folder), guard (the llm-relay's data guard folder)",
                        briefing_body(fx$id, "outside", names = c("claude_hooks", "guard")), fixed = TRUE)))
  # a name that is not a plain label is not quoted
  expect_false(any(grepl("MARKER", briefing_body(fx$id, "outside", names = c("guard", "C:/x/MARKER y")), fixed = TRUE)))
  # a harness stop without a fixed message points to the driver log instead of quoting anything
  expect_true(any(grepl("logs/driver.log", briefing_body(fx$id, "harness", message = "MARKER-free-text"), fixed = TRUE)))
  expect_false(any(grepl("MARKER", briefing_body(fx$id, "harness", message = "MARKER-free-text"), fixed = TRUE)))
})

test_that("the done summary lists spec changes, counts what was not checked and reminds Carl he decides", {
  fx <- governed_run(push_dirs = NULL)
  body <- function(...) paste(briefing_body(fx$id, "done", ...), collapse = "\n")
  txt <- body(unscannable = 3L)
  expect_true(grepl("3 file(s) at the starting code could not be scanned", txt, fixed = TRUE))
  expect_true(grepl("1 outside-world warning(s)", txt, fixed = TRUE))
  expect_false(grepl("MARKERWARN", txt, fixed = TRUE))                          # counts, not the warnings' text
  expect_true(grepl("passed 5, failed 0", txt, fixed = TRUE))
  expect_true(grepl(fwd(file.path(fx$p$logs, "code-1.review.md")), txt, fixed = TRUE))
  expect_true(grepl(fwd(file.path(fx$p$packet, "DIFF.txt")), txt, fixed = TRUE))
  expect_true(grepl("Carl decides", txt, fixed = TRUE))
  expect_true(grepl("No spec changes", txt, fixed = TRUE))
  write_lf("changed spec", native_file(fx$p$spec, "spec-v2.md"))
  txt2 <- body(unscannable = NA_integer_)
  expect_true(grepl(fwd(file.path(fx$p$spec, "spec-v2.md")), txt2, fixed = TRUE))   # to take into the real repo
  expect_false(grepl("No spec changes", txt2, fixed = TRUE))
  expect_true(grepl("not recorded", txt2, fixed = TRUE))                         # an unknown unscannable count is said so
})

test_that("trial fix 7: the done briefing lists the Minor points of a Minor-only approval; counts only when it may not name the review", {
  fx <- governed_run(push_dirs = NULL)
  review <- native_file(fx$p$logs, "code-1.review.md")
  body <- function(...) paste(briefing_body(fx$id, "done", unscannable = 0L, ...), collapse = "\n")
  expect_false(grepl("Minor review points", body(), fixed = TRUE))                    # needs_fixes: not a Minor-only approval
  write_lf(c("- [defect] Minor - R/f.R:2 stale comment. MINOR-DONE-MARKER", "  - **Fix:** update it.", "",
             "- [plan] Minor, PLAN.md:4 wording", "", "VERDICT: approved"), review)
  txt <- body()
  expect_match(txt, "## Minor review points not fixed", fixed = TRUE)
  expect_match(txt, "MINOR-DONE-MARKER", fixed = TRUE); expect_match(txt, "  - **Fix:** update it.", fixed = TRUE)
  expect_match(txt, "PLAN.md:4 wording", fixed = TRUE)
  # with counts only, or a voided review record, the points are counted, not quoted
  counted <- body(after_gate = TRUE)
  expect_match(counted, "## Minor review points not fixed", fixed = TRUE)
  expect_match(counted, "2 Minor point(s)", fixed = TRUE); expect_false(grepl("MINOR-DONE-MARKER", counted, fixed = TRUE))
  write_lf("VERDICT: approved", review)
  expect_false(grepl("Minor review points", body(), fixed = TRUE))                    # a clean approval: no heading
})

test_that("second final review F2: the done briefing says approved only when the last review's verdict is approved", {
  fx <- governed_run(push_dirs = NULL)
  review <- native_file(fx$p$logs, "code-1.review.md")
  body <- function(...) paste(briefing_body(fx$id, "done", unscannable = 0L, ...), collapse = "\n")
  write_lf(NEEDS_FIXES, review)                                                       # a run that reached done without approval
  txt <- body()
  expect_false(grepl("approved the work", txt, fixed = TRUE))
  expect_match(txt, "without an approving review", fixed = TRUE)
  write_lf(APPROVED, review)
  expect_match(body(), "the last Opus review approved the work", fixed = TRUE)
  update_state(fx$id, review_void = TRUE)                                             # a voided review record: no approval claimed
  expect_false(grepl("approved the work", body(), fixed = TRUE))
})

test_that("second final review C1: a Minor-only review under a needs_fixes line is no approval, and nothing says a verdict was overridden", {
  fx <- governed_run(push_dirs = NULL)
  review <- native_file(fx$p$logs, "code-1.review.md")
  body <- function(...) paste(briefing_body(fx$id, "done", unscannable = 0L, ...), collapse = "\n")
  write_lf(c("- [defect] Minor - R/f.R:2 stale comment", "", "VERDICT: needs_fixes"), review)
  expect_false(grepl("Minor review points", body(), fixed = TRUE))
  expect_false(grepl("VERDICT line said", body(), fixed = TRUE))
  write_lf(c("- [defect] Minor - R/f.R:2 stale comment", "", "VERDICT: approved"), review)
  expect_match(body(), "## Minor review points not fixed", fixed = TRUE)
  expect_false(grepl("VERDICT line said", body(), fixed = TRUE))
})

test_that("second final review C2: the done briefing lists the approving plan review's Minor points; counts only when it may not name reviews", {
  fx <- governed_run(push_dirs = NULL)
  plan <- native_file(fx$p$logs, "plan-1.review.md")
  body <- function(...) paste(briefing_body(fx$id, "done", unscannable = 0L, ...), collapse = "\n")
  write_lf(c("- [plan] Minor - PLAN.md:3 name the helper. PLAN-POINT-MARKER", "  - **Fix:** name it.", "", "VERDICT: approved"), plan)
  expect_false(grepl("Minor points of the plan review", body(), fixed = TRUE))       # no approving plan review recorded
  update_state(fx$id, approved_plan_review = plan)
  txt <- body()
  expect_match(txt, "## Minor points of the plan review", fixed = TRUE)
  expect_match(txt, "PLAN-POINT-MARKER", fixed = TRUE); expect_match(txt, "  - **Fix:** name it.", fixed = TRUE)
  expect_match(txt, "PLAN_REVIEW_POINTS.md", fixed = TRUE)
  counted <- body(after_gate = TRUE)
  expect_match(counted, "## Minor points of the plan review", fixed = TRUE)
  expect_match(counted, "1 Minor point(s)", fixed = TRUE); expect_false(grepl("PLAN-POINT-MARKER", counted, fixed = TRUE))
  update_state(fx$id, review_void = TRUE)                                             # voided records: counts only too
  expect_false(grepl("PLAN-POINT-MARKER", body(), fixed = TRUE))
  update_state(fx$id, review_void = NULL)
  write_lf("VERDICT: approved", plan)
  expect_false(grepl("Minor points of the plan review", body(), fixed = TRUE))       # a clean plan approval: no section
  update_state(fx$id, approved_plan_review = file.path(withr::local_tempdir(), "plan-1.review.md"))   # not in logs\: ignored
  expect_false(grepl("Minor points of the plan review", body(), fixed = TRUE))
})

# ---- governed sources: the packet's hiding applies to every briefing (R1) -------------------------------------------------

test_that("a governed source: the name of a changed file outside push_dirs appears in no briefing, only a count (R1)", {
  fx <- governed_run()                                                          # push_dirs = tests
  update_state(fx$id, stop = list(kind = "ceiling", resume_step = "fix", briefing = 1L, n = 1L, what = "revisions"))
  write_briefing(fx$id, "handover", briefing_body(fx$id, "handover"))
  write_briefing(fx$id, "takeover_failed", briefing_body(fx$id, "takeover_failed"))
  write_briefing(fx$id, "done", briefing_body(fx$id, "done", unscannable = 0L))
  write_briefing(fx$id, "harness", briefing_body(fx$id, "harness"))
  write_briefing(fx$id, "ceiling", briefing_body(fx$id, "ceiling"))
  write_briefing(fx$id, "outside", briefing_body(fx$id, "outside", names = "guard"))
  write_briefing(fx$id, "refused", briefing_body(fx$id, "refused"))
  write_briefing(fx$id, "carl", "A question from the reviewer.")
  txt <- all_briefings(fx$id)
  expect_false(grepl("MARKER", txt, fixed = TRUE))
  expect_false(grepl("R/f.R", txt, fixed = TRUE))                                # a base file changed outside push_dirs
  expect_true(grepl("tests/testthat/test-toy.R", txt, fixed = TRUE))             # the shown path is in the stat
  expect_true(grepl("2 changed file(s) outside the shared folders, not shown", txt, fixed = TRUE))
  # control: the same run not governed shows the names (so the test above can see them)
  update_state(fx$id, push_dirs = NULL)
  open <- btext(write_briefing(fx$id, "handover", briefing_body(fx$id, "handover")))
  expect_true(grepl("MARKER-notes.txt", open, fixed = TRUE))
})

# ---- the ping ---------------------------------------------------------------------------------------------------------------

scen_file <- function(mode = "ok", env = parent.frame()) {
  f <- withr::local_tempfile(fileext = ".scn", .local_envir = env)
  write_lf(mode, f)
  withr::local_envvar(RELAY_FAKE_TOAST_SCENARIO = f, .local_envir = env)
  f
}

test_that("the ping text is status only and the title is llm-relay", {
  r <- plain_run(); scen <- scen_file()
  ping(r$id, "carl")
  expect_equal(readLines(paste0(scen, ".args"), warn = FALSE),
               c("-Phone", "-Title", "llm-relay", "-Text", sprintf("run %s: needs you (carl)", r$id)))
  ping(r$id, "takeover_failed")
  expect_equal(readLines(paste0(scen, ".args"), warn = FALSE)[5], sprintf("run %s: needs you (takeover_failed)", r$id))
  ping(r$id, "done")
  expect_equal(readLines(paste0(scen, ".args"), warn = FALSE)[5], sprintf("run %s: done", r$id))
  ping(r$id, "handover")
  expect_equal(readLines(paste0(scen, ".args"), warn = FALSE)[5], sprintf("run %s: handed over", r$id))
})

test_that("ping has no free-text argument and refuses a kind outside the fixed set (T10.1)", {
  r <- plain_run(); scen <- scen_file()
  expect_equal(names(formals(ping)), c("run_id", "kind"))
  expect_error(ping(r$id, "needs you (carl)"), "kind")
  expect_error(ping(r$id, "SECRET: the estimate is 0.3"), "kind")
  expect_false(file.exists(paste0(scen, ".args")))                              # nothing was sent
  for (k in c("carl", "gate", "refused", "outside", "ceiling", "harness", "takeover_failed")) expect_error(ping(r$id, k), NA)
})

test_that("a failing toast does not stop the run: a phone push failure, a bad exit status and a missing fake are logged (T10.1)", {
  r <- plain_run(); id <- r$id
  log_text <- function() btext(run_paths(id)$driver_log)
  scen_file("phone_fail")
  expect_error(ping(id, "carl"), NA)
  expect_true(grepl("phone push failed", log_text(), fixed = TRUE))             # detected from the output: the exit status is 0
  expect_false(grepl("SECRET-TOPIC-MARKER", log_text(), fixed = TRUE))          # the toast's own text is not copied
  scen_file("exit1")
  expect_error(ping(id, "harness"), NA)
  expect_true(grepl("toast exited with status 1", log_text(), fixed = TRUE))
  withr::local_envvar(RELAY_FAKE_TOAST = NA)                                    # the real toast is refused in test mode
  expect_error(ping(id, "gate"), NA)
  expect_true(grepl("toast could not be run", log_text(), fixed = TRUE))
  # a good ping logs nothing
  withr::local_envvar(RELAY_FAKE_TOAST = file.path(relay_root(), "relay", "tests", "fakes", "fake_toast.R"))
  scen_file("ok")
  n <- length(readLines(run_paths(id)$driver_log))
  ping(id, "done")
  expect_equal(length(readLines(run_paths(id)$driver_log)), n)
})
