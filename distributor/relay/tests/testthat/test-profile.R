# Task 13: the measurement (quota weighting, discussion sessions read from Claude Code session logs, run_summary(), the trial
# profile). Session logs are hand-written fixtures in temp folders passed as `projects_dir` (ruling T13.1); nothing here
# opens the real ~/.claude/projects.

qrows <- function(model, input = 0, cache_write = 0, cache_read = 0, output = 0) {
  data.frame(model = model, input = input, cache_write = cache_write, cache_read = cache_read, output = output,
             stringsAsFactors = FALSE)
}

# A session log with the run's names filled in: the fixture session.jsonl (hand-written, one message spread over three
# lines, a truncated last line) with the run id, the run folder and text blocks of known length.
write_fixture_session <- function(id, dir, name = "sess-fixture.jsonl") {
  x <- readLines(test_path("fixtures", "session.jsonl"), warn = FALSE)
  x <- gsub("@@ID@@", id, x, fixed = TRUE)
  run <- gsub("\\", "/", run_paths(id)$run, fixed = TRUE)
  x <- gsub("@@RUN@@", run, x, fixed = TRUE)
  x <- gsub("@@RUNGB@@", paste0("/", tolower(substr(run, 1, 1)), substring(run, 3)), x, fixed = TRUE)   # the Git Bash form /c/...
  for (n in c(400, 800, 100, 60, 40)) x <- gsub(paste0("@@TEXT", n, "@@"), strrep("x", n), x, fixed = TRUE)
  write_lf(x, file.path(dir, name))
}

jl <- function(x) as.character(jsonlite::toJSON(x, auto_unbox = TRUE))
user_line <- function(text) jl(list(type = "user", message = list(role = "user", content = text)))
result_line <- function(tool_id, text) {
  jl(list(type = "user", message = list(role = "user", content = list(list(type = "tool_result", tool_use_id = tool_id, content = text)))))
}
tool_line <- function(msg_id, model, tool_id, name, input, output = 1) {
  jl(list(type = "assistant", message = list(id = msg_id, model = model,
    content = list(list(type = "tool_use", id = tool_id, name = name, input = input)),
    usage = list(input_tokens = 1, cache_creation_input_tokens = 0, cache_read_input_tokens = 0, output_tokens = output))))
}
usage_line <- function(msg_id, model, input = 0, cache_read = 0, output = 0) {
  jl(list(type = "assistant", message = list(id = msg_id, model = model, content = list(),
    usage = list(input_tokens = input, cache_creation_input_tokens = 0, cache_read_input_tokens = cache_read, output_tokens = output))))
}

toy <- function(env = parent.frame()) toy_run(workspace_source(env = env), env = env)

# Replace a function of the relay for the rest of the test (the relay's code lives in the global environment, so
# testthat's local_mocked_bindings(), which wants a package, does not apply).
mock_relay_function <- function(name, fn, env = parent.frame()) {
  old <- get(name, envir = globalenv())
  assign(name, fn, envir = globalenv())
  withr::defer(assign(name, old, envir = globalenv()), envir = env)
}

test_that("claude_quota: one Opus token is 2.3 Sonnet tokens, tokens are input + cache write + cache read + output", {
  expect_equal(OPUS_WEIGHT, 2.3)
  expect_equal(claude_quota(qrows("claude-opus-4-5", output = 1)), 2.3)
  expect_equal(claude_quota(qrows("claude-sonnet-4-5", output = 1)), 1)
  expect_equal(claude_quota(qrows("claude-opus-4-5", 1, 2, 3, 4)), 2.3 * 10)
  expect_equal(claude_quota(rbind(qrows("claude-opus-4-5", 10, 20, 30, 40), qrows("claude-sonnet-4-5", 1, 1, 1, 1))), 230 + 4)
  expect_equal(claude_quota(qrows("claude-opus-4-5", NA, 5, NA, 5)), 23)   # a missing count is 0
})

test_that("claude_quota: no rows give 0, and a model that is neither Opus nor Sonnet is left out and reported", {
  expect_identical(claude_quota(qrows("claude-opus-4-5")[0, ]), 0)
  rows <- rbind(qrows("claude-sonnet-4-5", output = 7), qrows("claude-haiku-4-5", output = 100))
  expect_equal(claude_quota(rows), 7)
  expect_equal(claude_other_tokens(rows), 100)
})

test_that("claude_quota weights Fable as Opus", {
  rows <- data.frame(model = c("claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5"),
                     input = c(10, 10, 10), cache_write = 0, cache_read = 0, output = 0)
  expect_equal(model_family(rows$model), c("fable", "opus", "sonnet"))
  expect_equal(claude_quota(rows), 10 + 2.3 * 20)
  expect_equal(claude_fable_tokens(rows), 10)
})

test_that("claude_other_models names every unweighted model", {
  rows <- data.frame(model = c("claude-haiku-5-5", "claude-haiku-5-5", "mystery"), input = c(1, 2, 4),
                     cache_write = 0, cache_read = 0, output = 0)
  expect_equal(claude_other_models(rows), c(`claude-haiku-5-5` = 3, mystery = 4))
  expect_equal(claude_other_tokens(rows), 7)
  expect_equal(claude_quota(rows), 0)
  expect_identical(claude_other_models(rows[0, ]), numeric(0))
  expect_equal(claude_fable_tokens(rows[0, ]), 0)
})

test_that("discussion_sessions deduplicates a message spread over several lines, keeping the largest output", {
  id <- toy(); d <- withr::local_tempdir(); write_fixture_session(id, d)
  s <- discussion_sessions(id, d)
  expect_equal(names(s), c("session", "kind", "cause", "model", "input", "cache_write", "cache_read", "output", "reread_est"))
  opus <- s[s$model == "claude-opus-4-5", ]; sonnet <- s[s$model == "claude-sonnet-4-5", ]
  # msg_A is three lines (output 5, 50, 120): counted once, with output 120 (not 175); msg_B, msg_D, msg_E count once each
  expect_equal(unlist(opus[c("input", "cache_write", "cache_read", "output")], use.names = FALSE), c(10 + 20 + 1 + 1, 100, 1000 + 2000, 120 + 30 + 1 + 1))
  expect_equal(unlist(sonnet[c("input", "cache_write", "cache_read", "output")], use.names = FALSE), c(5, 0, 500, 10))
  expect_equal(unique(s$session), "sess-fixture")
})

test_that("discussion_sessions skips a malformed line and counts it", {
  id <- toy(); d <- withr::local_tempdir(); write_fixture_session(id, d)
  s <- discussion_sessions(id, d)
  expect_equal(attr(s, "skipped"), 1L)          # the fixture's truncated last line
  expect_gt(sum(s$output), 0)                   # and the rest was read
  write_lf(c(readLines(file.path(d, "sess-fixture.jsonl")), "not json at all", "{\"type\":"), file.path(d, "sess-fixture.jsonl"))
  expect_equal(attr(discussion_sessions(id, d), "skipped"), 3L)
})

test_that("discussion_sessions: interview when the session ran relay.R start for this run, else discussion", {
  id <- toy(); other <- toy(); d <- withr::local_tempdir()
  start <- function(printed_id, name, text = "please start the run") {
    write_lf(c(user_line(text),
               tool_line("m1", "claude-opus-4-5", "toolu_s", "Bash", list(command = "Rscript C:/Dev/llm-relay/relay.R start C:/tmp/brief.md")),
               result_line("toolu_s", paste0("run id: ", printed_id, "\nrun folder: somewhere")),
               usage_line("m2", "claude-opus-4-5", output = 5), user_line(paste("later we talk about", id))),
             file.path(d, paste0(name, ".jsonl")))
  }
  start(id, "interview-session")
  start(other, "other-run-start")          # its start printed another run's id; it only mentions this one later
  write_lf(c(user_line(paste("a question about", id)), usage_line("m1", "claude-opus-4-5", output = 3)), file.path(d, "plain.jsonl"))
  s <- discussion_sessions(id, d)
  kinds <- tapply(s$kind, s$session, function(x) unique(x))
  expect_equal(kinds[["interview-session"]], "interview")
  expect_equal(kinds[["other-run-start"]], "discussion")
  expect_equal(kinds[["plain"]], "discussion")
  expect_equal(s$cause[s$session == "interview-session"], "none")
})

test_that("discussion_sessions: the cause is that of the briefing the first message names, unknown when none is named", {
  id <- toy(); d <- withr::local_tempdir(); p <- run_paths(id)
  write_briefing(id, "gate", "a body", cause = "relay")                      # 01-gate.md
  write_briefing(id, "refused", "a body", cause = "anyway")                  # 02-refused.md
  fwd_run <- gsub("\\", "/", p$run, fixed = TRUE)
  named <- function(file) write_lf(c(user_line(sprintf("Starting prompt: read %s/briefings/%s for run %s", fwd_run, file, id)),
                                     usage_line("m1", "claude-sonnet-4-5", output = 1)), file.path(d, paste0(sub("\\.md$", "", file), ".jsonl")))
  named("01-gate.md"); named("02-refused.md")
  write_lf(c(user_line(paste("no briefing path, only the run", id)), usage_line("m1", "claude-sonnet-4-5", output = 1)), file.path(d, "none.jsonl"))
  # a path of another run whose id ends with this run's id is not this run's briefing (the id needs a "/" before it)
  write_lf(c(user_line(sprintf("read %s/../other-%s/briefings/01-gate.md for run %s", fwd_run, id, id)),
             usage_line("m1", "claude-sonnet-4-5", output = 1)), file.path(d, "decoy.jsonl"))
  s <- discussion_sessions(id, d)
  cause <- function(session) s$cause[s$session == session]
  expect_equal(cause("01-gate"), "relay"); expect_equal(cause("02-refused"), "anyway"); expect_equal(cause("none"), "unknown")
  expect_equal(cause("decoy"), "unknown")
})

test_that("discussion_sessions keeps a model name only when it has the shape of one (M5)", {
  id <- toy(); d <- withr::local_tempdir()
  write_lf(c(user_line(paste("about", id)), usage_line("m1", "claude-sonnet-4-5", output = 1),
             usage_line("m2", "<synthetic>", output = 1), usage_line("m3", "evil model\nwith spaces and a path C:/x/y", output = 1),
             usage_line("m4", paste(rep("a", 80), collapse = ""), output = 1)), file.path(d, "m.jsonl"))
  s <- discussion_sessions(id, d)
  expect_setequal(s$model, c("claude-sonnet-4-5", "<synthetic>", "other"))
  expect_equal(s$output[s$model == "other"], 2)                  # both odd names, kept as tokens, named `other`
})

test_that("discussion_sessions leaves out the relay's own Claude calls, whose usage is already in runs.tsv (I3)", {
  id <- toy(); d <- withr::local_tempdir()
  log_row(id, list(run_id = id, step = "review", label = "code-1", attempt = 1L, role = "review", model = "claude-opus-4-5",
                   session = "sess-relay-review", input = 1, output = 1, counted = "yes"))
  log_row(id, list(run_id = id, step = "sonnet", label = "sonnet-1", attempt = 1L, role = "sonnet", model = "claude-sonnet-4-5",
                   session = "sess-relay-sonnet", input = 1, output = 1, counted = "yes"))
  for (name in c("sess-relay-review", "sess-relay-sonnet", "sess-carl"))
    write_lf(c(user_line(paste("packet for", id)), usage_line("m1", "claude-opus-4-5", output = 5)), file.path(d, paste0(name, ".jsonl")))
  expect_equal(unique(discussion_sessions(id, d)$session), "sess-carl")
})

test_that("discussion_sessions opens only logs modified since the run was created, minus a minute (I6)", {
  id <- toy(); d <- withr::local_tempdir()
  created <- as.POSIXct(read_state(id)$created, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  for (name in c("fresh", "slack", "old", "older")) write_lf(c(user_line(paste("about", id)), usage_line("m1", "claude-sonnet-4-5", output = 1)),
                                                              file.path(d, paste0(name, ".jsonl")))
  Sys.setFileTime(file.path(d, "slack.jsonl"), created - 30)
  Sys.setFileTime(file.path(d, "old.jsonl"), created - 3600)
  Sys.setFileTime(file.path(d, "older.jsonl"), created - 86400 * 30)
  opened <- character()
  mock_relay_function("read_session_bytes", function(path) { opened <<- c(opened, basename(path)); readBin(path, "raw", file.size(path)) })
  s <- discussion_sessions(id, d)
  expect_setequal(opened, c("fresh.jsonl", "slack.jsonl"))       # the old ones are never opened
  expect_setequal(unique(s$session), c("fresh", "slack"))
})

test_that("discussion_sessions: reread_est counts Read results inside the run folder only, as characters / 4", {
  id <- toy(); d <- withr::local_tempdir(); write_fixture_session(id, d)
  s <- discussion_sessions(id, d)
  # inside the run folder: toolu_1 (400 characters) and toolu_5 (40 characters, written as a Git Bash /c/... path). Outside:
  # another folder (800), a .. path that leaves the run folder (100), a sibling folder that shares the run folder's name as
  # a prefix (60).
  expect_equal(sum(s$reread_est), (400 + 40) / 4)
  expect_equal(s$reread_est[s$model == "claude-opus-4-5"], 110)        # on the session's main model
  expect_equal(s$reread_est[s$model == "claude-sonnet-4-5"], 0)
})

test_that("discussion_sessions finds the run id by whole-id fixed-string match", {
  # two runs made in the same minute: the second is `<id>-2`
  repo <- workspace_source(); brief <- fixture_brief(repo, withr::local_tempdir())
  at <- as.POSIXct("2026-10-30 08:00:00", tz = "UTC")
  id <- new_run(brief, at); id2 <- new_run(brief, at)
  expect_equal(id2, paste0(id, "-2"))
  d <- withr::local_tempdir()
  write_lf(c(user_line(paste0("run ", id, "-2 is the other one")), usage_line("m1", "claude-sonnet-4-5", output = 1)), file.path(d, "longer.jsonl"))
  write_lf(c(user_line(paste0("run ", sub("-", ".", id, fixed = TRUE))), usage_line("m1", "claude-sonnet-4-5", output = 1)), file.path(d, "regexish.jsonl"))
  write_lf(c(user_line(paste0("run (", id, ")")), usage_line("m1", "claude-sonnet-4-5", output = 1)), file.path(d, "exact.jsonl"))
  expect_equal(unique(discussion_sessions(id, d)$session), "exact")
  expect_equal(unique(discussion_sessions(paste0(id, "-2"), d)$session), "longer")
})

test_that("a run with no discussions gives zeros, not NA", {
  id <- toy(); d <- withr::local_tempdir()
  s <- discussion_sessions(id, d)
  expect_equal(nrow(s), 0L); expect_equal(attr(s, "skipped"), 0L)
  expect_identical(claude_quota(s), 0)
  expect_equal(nrow(discussion_sessions(id, file.path(d, "no-such-folder"))), 0L)
  run_summary(id, projects_dir = d)
  v <- utils::read.delim(native_file(run_paths(id)$run, "summary.tsv"), quote = "", colClasses = "character")
  zero <- c("fix_rounds","claude_counted_quota", "claude_relay_quota", "claude_discussion_relay_quota", "claude_reread_anyway_quota",
            "claude_logged_interview_quota", "claude_logged_anyway_quota", "claude_logged_unknown_quota", "sessions_interview",
            "sessions_relay", "sessions_anyway", "sessions_unknown", "claude_relay_calls", "qwen_calls", "qwen_output",
            "briefings_stops", "gate_runs", "gate_hit", "outside_stops", "outside_warnings")
  expect_equal(as.numeric(unlist(v[zero])), rep(0, length(zero)))
})

# A run with relay calls (and their own session logs), Qwen calls (two fix calls, one with a continuation), gate rows,
# briefings, a state whose fix_round was reset by a plan approval, and four sessions in a projects folder.
summary_fixture <- function(env = parent.frame()) {
  id <- toy(env); p <- run_paths(id); d <- withr::local_tempdir(.local_envir = env)
  log_row(id, list(run_id = id, step = "review", label = "code-1", attempt = 1L, role = "review", model = "claude-opus-4-5",
                   session = "sess-relay-review", seconds = 100, queue_wait_s = 30, input = 100, cache_write = 0, cache_read = 900,
                   output = 50, counted = "yes"))
  log_row(id, list(run_id = id, step = "sonnet", label = "sonnet-1", attempt = 1L, role = "sonnet", model = "claude-sonnet-4-5",
                   session = "sess-relay-sonnet", seconds = 50, queue_wait_s = 10, input = 20, cache_write = 30, cache_read = 100,
                   output = 50, counted = "yes"))
  log_row(id, list(run_id = id, step = "implement", label = "implement-1", attempt = 1L, role = "qwen", model = "qwen", seconds = 600,
                   queue_wait_s = 0, input = 99000, cache_read = 4000, output = 700, reasoning = 300, turns = 12, counted = "no"))
  log_row(id, list(run_id = id, step = "implement", label = "implement-1b", attempt = 2L, role = "qwen", model = "qwen", seconds = 60,
                   queue_wait_s = 0, input = 1000, cache_read = 500, output = 100, reasoning = 50, turns = 3, counted = "no"))
  for (a in c(1L, 2L, 1L)) {
    log_row(id, list(run_id = id, step = "fix", label = "fix", attempt = a, role = "qwen", model = "qwen", seconds = 1, queue_wait_s = 0,
                     input = 0, cache_read = 0, output = 0, reasoning = 0, turns = 0, counted = "no"))
  }
  # the driver's two transitions into a fix round (what fix_rounds counts: N2)
  write_lf(c("2026-10-30T08:00:00Z step review: needs_fixes -> fix", "2026-10-30T08:30:00Z step review: needs_fixes -> fix"), p$driver_log)
  gate_log(id, "review_code", "a", list(result = "pass", hits = empty_hits(), detail = ""))
  gate_log(id, "review_code", "a", list(result = "hit", hits = data.frame(file = c("a.R", "b.R"), shape = c("pn", "pn")), detail = ""))
  gate_log(id, "gate_ws", "b", list(result = "refused", hits = empty_hits(), detail = ""))
  write_briefing(id, "gate", c("BRIEFING-BODY-MARKER"), cause = "relay")
  write_briefing(id, "refused", c("BRIEFING-BODY-MARKER"), cause = "anyway")
  write_briefing(id, "outside", c("BRIEFING-BODY-MARKER"), cause = "relay")
  review <- native_file(p$logs, "code-1.review.md"); write_lf(c("- [defect] one", "", "VERDICT: needs_fixes"), review)
  review2 <- native_file(p$logs, "rereview-1.review.md"); write_lf(c("None.", "", "VERDICT: approved"), review2)
  update_state(id, fix_round = 0L, plan_revisions = 1L, active_seconds = 3600, outside_warnings = c("w one", "w two"), last_review = review2)
  # session 1: the fixture (names briefing 01-gate.md: relay). session 2: names 02-refused.md (anyway), reads 40 characters
  # inside the run folder, Sonnet 100 tokens. session 3: the interview, Opus 10 tokens. Sessions 4 and 5 are the relay's own
  # review and takeover calls (their ids are in runs.tsv): left out.
  write_fixture_session(id, d)
  fwd_run <- gsub("\\", "/", p$run, fixed = TRUE)
  write_lf(c(user_line(sprintf("read %s/briefings/02-refused.md run %s", fwd_run, id)),
             tool_line("m1", "claude-sonnet-4-5", "toolu_r", "Read", list(file_path = paste0(fwd_run, "/brief.md")), output = 100),
             result_line("toolu_r", strrep("y", 40))), file.path(d, "anyway-session.jsonl"))
  write_lf(c(user_line("start it"), tool_line("m1", "claude-opus-4-5", "toolu_s", "Bash", list(command = "Rscript relay.R start b.md"), output = 9),
             result_line("toolu_s", paste("run id:", id))), file.path(d, "interview-session.jsonl"))
  for (name in c("sess-relay-review", "sess-relay-sonnet"))
    write_lf(c(user_line(paste("review packet of", id)), usage_line("m1", "claude-opus-4-5", input = 7000, output = 7000)), file.path(d, paste0(name, ".jsonl")))
  list(id = id, p = p, d = d)
}

test_that("run_summary writes summary.tsv (one row) and SUMMARY.md from runs.tsv, gate.tsv, state, briefing headers and sessions", {
  fx <- summary_fixture()
  out <- run_summary(fx$id, status = "done", projects_dir = fx$d)
  expect_equal(out, fx$p$summary); expect_true(file.exists(fx$p$summary))
  lines <- readLines(native_file(fx$p$run, "summary.tsv"), warn = FALSE)
  expect_length(lines, 2L)
  v <- as.list(utils::read.delim(native_file(fx$p$run, "summary.tsv"), quote = "", colClasses = "character"))
  n <- function(k) as.numeric(v[[k]])
  expect_equal(v$status, "done")                                           # the end passed in, not the state's `running` (M1)
  # relay calls: Opus 1050 tokens x 2.3 + Sonnet 200
  expect_equal(n("claude_relay_calls"), 2); expect_equal(n("claude_relay_opus_tokens"), 1050); expect_equal(n("claude_relay_sonnet_tokens"), 200)
  expect_equal(n("claude_relay_quota"), 1050 * 2.3 + 200)
  # the fixture session (cause relay): Opus 32 + 100 + 3000 + 152 = 3284 x 2.3, Sonnet 515. The relay's own review and
  # takeover logs (14,000 Opus tokens each) are not discussions (I3).
  expect_equal(n("claude_discussion_relay_quota"), 3284 * 2.3 + 515)
  expect_equal(c(n("sessions_unknown"), n("claude_logged_unknown_quota")), c(0, 0))
  # the `anyway` session: only its re-reading estimate (40 / 4 = 10 tokens of Sonnet) counts; its 100 tokens are logged
  expect_equal(n("claude_reread_anyway_quota"), 10)
  expect_equal(n("claude_logged_anyway_quota"), 100 + 1)       # 100 output + the 1 input token the tool line carries
  expect_equal(n("claude_logged_interview_quota"), (9 + 1) * 2.3)
  expect_equal(n("claude_counted_quota"), 1050 * 2.3 + 200 + 3284 * 2.3 + 515 + 10)
  expect_equal(n("fable_tokens"), 0); expect_identical(v$other_models, "-")   # no Fable and no other model in this fixture
  expect_equal(c(n("sessions_relay"), n("sessions_anyway"), n("sessions_interview")), c(1, 1, 1))
  expect_equal(n("session_lines_skipped"), 1)
  # Qwen, wall time, queue wait; 100000 prints as 100000, not 1e+05 (M2)
  expect_equal(c(n("qwen_calls"), n("qwen_attempts"), n("qwen_input"), n("qwen_cache_read"), n("qwen_output"), n("qwen_reasoning"), n("qwen_turns")),
               c(3, 5, 100000, 4500, 800, 350, 15))
  expect_identical(v$qwen_input, "100000")
  expect_equal(n("active_seconds"), 3600); expect_equal(n("queue_wait_s"), 40)
  expect_gt(n("total_seconds"), -1)
  # quality: fix rounds from the driver log's transitions into `fix` (two) although state$fix_round was reset to 0 (I5, N2)
  expect_equal(v$final_verdict, "approved"); expect_equal(c(n("fix_rounds"), n("plan_revisions")), c(2, 1))
  # governance: briefings, gate, outside world
  expect_equal(c(n("briefings_stops"), n("briefings_gate"), n("briefings_refused"), n("briefings_outside"), n("briefings_carl")), c(3, 1, 1, 1, 0))
  expect_equal(c(n("briefings_relay"), n("briefings_anyway"), n("briefings_cause_unknown")), c(2, 1, 0))
  expect_equal(c(n("gate_runs"), n("gate_refused"), n("gate_hit"), n("gate_error"), n("gate_hits_total")), c(3, 1, 1, 0, 2))
  expect_equal(c(n("outside_stops"), n("outside_warnings")), c(1, 2))
  md <- paste(readLines(fx$p$summary, warn = FALSE), collapse = "\n")
  expect_match(md, "Status done.", fixed = TRUE); expect_match(md, "input 100000 (", fixed = TRUE)
  expect_match(md, "Keep or discard", fixed = TRUE); expect_match(md, "Pre-mortem", fixed = TRUE)
  expect_match(md, "[defect]", fixed = TRUE); expect_match(md, "ESTIMATED", fixed = TRUE)
  expect_false(grepl("sess-relay", md, fixed = TRUE))
})

test_that("run_summary counts a Fable call as Opus and names an unweighted model in summary.tsv", {
  fx <- summary_fixture()
  log_row(fx$id, list(run_id = fx$id, step = "review", label = "code-2", attempt = 1L, role = "review", model = "claude-fable-5-2",
                      session = "sess-fable", seconds = 1, queue_wait_s = 0, input = 10, cache_write = 0, cache_read = 0,
                      output = 0, counted = "yes"))
  log_row(fx$id, list(run_id = fx$id, step = "review", label = "code-3", attempt = 1L, role = "review", model = "claude-haiku-5-5",
                      session = "sess-haiku", seconds = 1, queue_wait_s = 0, input = 3, cache_write = 0, cache_read = 0,
                      output = 0, counted = "yes"))
  run_summary(fx$id, projects_dir = fx$d)
  v <- as.list(utils::read.delim(native_file(fx$p$run, "summary.tsv"), quote = "", colClasses = "character"))
  expect_equal(as.numeric(v$fable_tokens), 10)
  expect_identical(v$other_models, "claude-haiku-5-5=3")
  expect_equal(as.numeric(v$claude_relay_quota), 1050 * 2.3 + 200 + 10 * 2.3)   # Fable at the Opus weight; Haiku left out
})

test_that("SUMMARY.md and summary.tsv hold no session text, tool input, path or briefing body", {
  fx <- summary_fixture()
  run_summary(fx$id, projects_dir = fx$d)
  text <- paste(c(readLines(fx$p$summary, warn = FALSE), readLines(native_file(fx$p$run, "summary.tsv"), warn = FALSE)), collapse = "\n")
  for (marker in c("FIRST-MESSAGE-MARKER", "META-MARKER", "THINKING-MARKER", "elsewhere", "someone", "I will read the briefing",
                   "BRIEFING-BODY-MARKER", "brief.md", "toolu_", "relay.R start", "briefings/0"))
    expect_false(grepl(marker, text, fixed = TRUE), info = marker)
  expect_match(text, "sess-fixture", fixed = TRUE)                       # a session id is allowed
})

test_that("run_summary rewrites only above the marker: Carl's hand-filled lines survive a second run (I4)", {
  fx <- summary_fixture()
  run_summary(fx$id, projects_dir = fx$d)
  md <- readLines(fx$p$summary, warn = FALSE)
  expect_equal(sum(md == SUMMARY_MARKER), 1L)
  md[grep("Keep or discard", md, fixed = TRUE)] <- "- Keep or discard: keep CARL-HAND-MARKER"
  write_lf(md, fx$p$summary)
  log_row(fx$id, list(run_id = fx$id, step = "implement", label = "implement-9", attempt = 1L, role = "qwen", model = "qwen", counted = "no"))
  run_summary(fx$id, projects_dir = fx$d)
  md2 <- paste(readLines(fx$p$summary, warn = FALSE), collapse = "\n")
  expect_equal(lengths(regmatches(md2, gregexpr("CARL-HAND-MARKER", md2, fixed = TRUE))), 1L)   # kept, once
  expect_match(md2, "4 call(s)", fixed = TRUE)                                                  # while the part above was rewritten
  expect_equal(lengths(regmatches(md2, gregexpr(SUMMARY_MARKER, md2, fixed = TRUE))), 1L)
})

test_that("run_profile reads only: it writes and changes nothing in the run folder", {
  fx <- summary_fixture()
  before <- dir_md5(fx$p$run)
  v <- run_profile(fx$id, fx$d)
  expect_identical(dir_md5(fx$p$run), before)
  expect_false(file.exists(fx$p$summary)); expect_false(file.exists(native_file(fx$p$run, "summary.tsv")))
  expect_equal(v$status, "running"); expect_equal(v$fix_rounds, 2)                     # the state's own status by default
  expect_s3_class(attr(v, "sessions"), "data.frame")
})

test_that("changed_lines counts lines added plus deleted between the review repo's root commit and HEAD", {
  id <- toy(); p <- run_paths(id)
  expect_true(is.na(changed_lines(id)))                                  # no review repo: NA, not 0
  make_git_repo(p$review, list("R/f.R" = paste0("f", 1:40, " <- ", 1:40)))
  write_lf(c(paste0("g", 1:2, " <- ", 1:2), paste0("f", 3:40, " <- ", 3:40), c("a", "b", "c")), file.path(p$review, "R", "f.R"))
  git(p$review, "add", "--all"); git(p$review, "commit", "-q", "-m", "round")
  expect_equal(changed_lines(id), 5 + 2)
})

test_that("the driver writes the summary at the end of a run: done, refused, and a takeover that failed (I4)", {
  fx <- drive_fixture(oc = c("edit R/f.R; report Implemented"), claude = c("ok:approved"), texts = list(approved = APPROVED))
  drive(fx$id)
  expect_equal(read_state(fx$id)$status, "done", info = paste(readLines(fx$p$driver_log, warn = FALSE), collapse = "\n"))
  md <- paste(readLines(fx$p$summary, warn = FALSE), collapse = "\n")
  expect_match(md, "Summary of run", fixed = TRUE); expect_match(md, "Status done.", fixed = TRUE)
  v <- utils::read.delim(native_file(fx$p$run, "summary.tsv"), quote = "", colClasses = "character")
  expect_equal(v$final_verdict, "approved"); expect_equal(as.numeric(v$claude_relay_calls), 1); expect_equal(v$status, "done")
  expect_gt(as.numeric(v$changed_lines), 0)

  refused <- drive_fixture(oc = "edit R/f.R; report Implemented", claude = "ok:approved", texts = list(approved = APPROVED), set = list(class = "b"))
  drive(refused$id)
  expect_equal(read_state(refused$id)$status, "refused")
  expect_equal(utils::read.delim(native_file(refused$p$run, "summary.tsv"), quote = "", colClasses = "character")$status, "refused")
  expect_true(file.exists(refused$p$summary))

  failed <- drive_fixture(oc = c("edit R/f.R; report Implemented", "edit R/f.R; report Fixed once", "edit R/f.R; report Fixed twice"),
                          claude = c("ok:fixes", "ok:fixes", "ok:fixes", "edit R/f.R; ok:takeover", "ok:fixes"),
                          texts = list(fixes = NEEDS_FIXES, takeover = c("Takeover done.", "SONNET-REPORT-MARKER")))
  drive(failed$id)
  expect_equal(read_state(failed$id)$stop$kind, "takeover_failed")
  v <- utils::read.delim(native_file(failed$p$run, "summary.tsv"), quote = "", colClasses = "character")
  expect_equal(v$status, "takeover_failed"); expect_equal(as.numeric(v$claude_relay_calls), 5); expect_equal(as.numeric(v$fix_rounds), 2)
})

test_that("a summary that fails never loses the stop: the briefing and ping still go out (I4)", {
  mock_relay_function("run_summary", function(...) stop("boom SUMMARY-SECRET"))
  fx <- drive_fixture(oc = "edit R/f.R; report Implemented", claude = "ok:approved", texts = list(approved = APPROVED), set = list(class = "b"))
  drive(fx$id)
  expect_equal(read_state(fx$id)$status, "refused")
  expect_false(is.null(briefing_of(fx, "refused"))); expect_false(file.exists(fx$p$summary))
  expect_match(log_text(fx$p$driver_log), "SUMMARY.md could not be written", fixed = TRUE)
  expect_false(grepl("SUMMARY-SECRET", log_text(fx$p$driver_log), fixed = TRUE))          # the message goes to driver_errors.log only
  expect_match(log_text(native_file(fx$p$logs, "driver_errors.log")), "SUMMARY-SECRET", fixed = TRUE)
  expect_equal(toast_text(fx), sprintf("run %s: needs you (refused)", fx$id))
})

# --- stage2/profile.R pieces --------------------------------------------------------------------------------------------

run_sheet_fixture <- function(env = parent.frame()) {
  path <- file.path(withr::local_tempdir(.local_envir = env), "RUN_SHEET.md")
  write_lf(c("## Baselines (existing data, not re-run)",
             "| task | Sonnet medium impl (in tok, bench_runs) | Sonnet xhigh impl (pilot2, x1/x2) | hidden target | grade (xhigh) |",
             "|---|---|---|---|---|",
             "| ebic_cap | 0.43-0.80M | 1.68M / 1.75M | 14/14 | 99 / 99 |",
             "| sidecar_v2 | 0.74-0.82M | 2.93M / 2.98M | 84/84 | 100 / 100 |",
             "| bughunt | none | 21.8M / 29.5M | 10/10 | 99 / 99 |",
             "",
             "| ebic_cap | 0.10M | 2.33 / 2.40M | a RESULTS.md-style row (implementation + review): not this table |"), path)
  path
}
SIZES <- data.frame(task = c("ebic_cap", "sidecar_v2", "bughunt"), changed_lines = c(42, 238, 835),
                    provenance = c("a", "b", "c"), stringsAsFactors = FALSE)
RATES <- c(ebic = 1.715e6 / 42, sidecar = 2.955e6 / 238, bughunt = 25.65e6 / 835)

test_that("stage1_baseline: implementation tokens only (the review is added once, later), median per changed line", {
  b <- stage1_baseline(run_sheet_fixture(), SIZES)
  expect_equal(b$per_task$task, c("ebic_cap", "sidecar_v2", "bughunt"))
  expect_equal(b$per_task$baseline_tokens, c(1.715e6, 2.955e6, 25.65e6))   # mean of the two pilot values of the RUN_SHEET column
  expect_equal(b$per_task$changed_lines, c(42, 238, 835))
  expect_equal(b$tokens_per_line, stats::median(unname(RATES)))
  expect_equal(rate_median(b$per_task, 58), stats::median(c(RATES[["ebic"]], RATES[["sidecar"]], 25.65e6 / 58)))
})

test_that("stage1_baseline stops, naming what is missing, when RUN_SHEET.md or the sizes are unusable", {
  path <- run_sheet_fixture(); write_lf("nothing here", path)
  expect_error(stage1_baseline(path, SIZES), "ebic_cap")
  expect_error(stage1_baseline(run_sheet_fixture(), SIZES[1:2, ]), "sizes must give")
})

test_that("trial_profile: one table, a run that stopped shown with its status, a run that cannot be profiled, speed, estimate", {
  a <- toy(); b <- toy()
  make_git_repo(run_paths(a)$review, list("R/f.R" = paste0("f", 1:40, " <- ", 1:40)))          # a: 7 changed lines
  write_lf(c(paste0("g", 1:2, " <- ", 1:2), paste0("f", 3:40, " <- ", 3:40), c("a", "b", "c")), file.path(run_paths(a)$review, "R", "f.R"))
  git(run_paths(a)$review, "add", "--all"); git(run_paths(a)$review, "commit", "-q", "-m", "round")
  update_state(a, created = "2026-10-30T08:00:00Z", status = "done")
  update_state(b, created = "2026-10-30T09:00:00Z", status = "stopped", stop = list(kind = "harness", resume_step = "review", briefing = NULL, n = NULL, what = NULL))
  ids <- c(a, b, "no-such-run-1")
  d <- withr::local_tempdir()
  x <- trial_profile(ids, run_sheet_fixture(), SIZES, c("round-2 increment only" = 58), projects_dir = d)
  expect_equal(names(x$table), c("measure", ids))
  st <- function(id) x$table[[id]][x$table$measure == "status"]
  expect_equal(c(st(a), st(b), st("no-such-run-1")), c("done", "stopped", "profile failed"))
  expect_match(x$table[["no-such-run-1"]][x$table$measure == "profile_note"], "could not be built", fixed = TRUE)
  fin <- function(id) as.POSIXct(read_state(id)$updated, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  expect_equal(x$wall_seconds_together, as.numeric(difftime(max(fin(a), fin(b)), as.POSIXct("2026-10-30T08:00:00Z", format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"), units = "secs")))
  # Fable M2: the estimate at each of the three Stage 1 rates (min, median, max); the median is the point estimate
  expect_equal(colnames(x$estimate_tokens), c("min", "median", "max"))
  expect_equal(unname(x$estimate_tokens[a, ]), c(min(RATES), stats::median(RATES), max(RATES)) * 7 + 0.67e6 * 2.3)
  expect_true(is.na(x$estimate_tokens[b, "median"]))                      # no changed-line count for b: NA, not a number
  # the second axis: bughunt's size (recorded, and the named cases), at the median rate
  expect_equal(colnames(x$bughunt_estimate), c("recorded", "round-2 increment only"))
  expect_equal(x$bughunt_estimate[a, "recorded"], stats::median(unname(RATES)) * 7 + 0.67e6 * 2.3)
  expect_equal(x$bughunt_estimate[a, "round-2 increment only"],
               stats::median(c(RATES[["ebic"]], RATES[["sidecar"]], 25.65e6 / 58)) * 7 + 0.67e6 * 2.3)
  txt <- paste(format_trial_profile(x), collapse = "\n")
  expect_match(txt, "ESTIMATE", fixed = TRUE); expect_match(txt, "IMPLEMENTATION", fixed = TRUE)
  expect_match(txt, "point estimate of an n = 3 analogy", fixed = TRUE)
  expect_match(txt, "round-2 increment only", fixed = TRUE); expect_match(txt, "not assessable in this trial", fixed = TRUE)
  expect_match(txt, "call(s) with partial or missing usage", fixed = TRUE)               # Fable M1, in the per-run line
  expect_match(txt, "weighted at the Opus rate", fixed = TRUE)                            # Fable M3
  expect_match(txt, "exclude dev/", fixed = TRUE)                                         # Fable M5
  # follow-up 2026-11-02, Part 2: the imputed review is the Opus median, weighted; the counting mismatch stays a caveat
  expect_equal(IMPUTED_REVIEW_TOKENS, 1541000)
  expect_match(txt, "the imputed review: 0.67M Opus tokens (reviewer-test median) x 2.3 = 1.54M Sonnet-equivalents", fixed = TRUE)
  expect_false(grepl("unweighted", txt, fixed = TRUE)); expect_false(grepl("would weigh 2.3", txt, fixed = TRUE))
  expect_match(txt, "the Stage 1 baseline counts implementer input tokens (fresh and cache reads) only, while the relay's counted quota also counts", fixed = TRUE)
  expect_match(txt, "output and cache writes, so the two are not counted alike", fixed = TRUE)
  expect_false(grepl("upper bound", txt, fixed = TRUE))                                   # C1: 645 is the recorded size
  expect_match(txt, "profile failed", fixed = TRUE); expect_match(txt, "not done", fixed = TRUE)
  # N5: no second-axis cases at all still formats
  y <- trial_profile(c(a), run_sheet_fixture(), SIZES, projects_dir = d)
  expect_match(paste(format_trial_profile(y), collapse = "\n"), "point estimate of an n = 3 analogy", fixed = TRUE)
})

test_that("stage2/profile.R records bughunt at 645 changed lines with its provenance (C1)", {
  src <- readLines(file.path(relay_root(), "stage2", "profile.R"), warn = FALSE)
  expect_true(any(grepl("changed_lines = c(42, 238, 645)", src, fixed = TRUE)))
  expect_true(any(grepl("9fbfabc 11a29c3", src, fixed = TRUE)))
  expect_false(any(grepl("upper.bound", src)))
})

test_that("a Claude call cut before its result line counts its assistant usage, deduplicated, and is marked partial (Fable M1)", {
  lines <- c('{"type":"system","subtype":"init","session_id":"s1","model":"claude-opus-4-5"}',
             '{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000,"output_tokens":5}}}',
             '{"type":"assistant","message":{"id":"m1","usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000,"output_tokens":50}}}',
             '{"type":"assistant","message":{"id":"m2","usage":{"input_tokens":1,"cache_creation_input_tokens":0,"cache_read_input_tokens":2000,"output_tokens":7}}}')
  s <- parse_stream(stream_file(lines))
  expect_false(s$ok); expect_true(s$usage_partial)
  expect_equal(unname(s$usage), c(11, 100, 3000, 57))
  full <- parse_stream(stream_file(c(lines, '{"type":"result","subtype":"success","is_error":false,"result":"x","usage":{"input_tokens":1,"cache_creation_input_tokens":2,"cache_read_input_tokens":3,"output_tokens":4}}')))
  expect_false(full$usage_partial); expect_equal(unname(full$usage), c(1, 2, 3, 4))
  none <- parse_stream(stream_file(lines[1]))
  expect_false(none$usage_partial); expect_true(all(is.na(none$usage)))
  # in the profile: the row counts, and the per-run figure says how many calls were partial or missing
  id <- toy()
  log_row(id, list(run_id = id, step = "review", label = "code-1", attempt = 1L, role = "review", model = "claude-opus-4-5",
                   input = 11, cache_write = 100, cache_read = 3000, output = 57, counted = "yes", note = "guard_blocks=0 usage_partial"))
  log_row(id, list(run_id = id, step = "review", label = "code-2", attempt = 1L, role = "review", model = "claude-opus-4-5", counted = "yes"))
  v <- run_profile(id, withr::local_tempdir())
  expect_equal(v$claude_relay_quota, 3168 * 2.3)
  expect_equal(v$claude_calls_partial_or_missing_usage, 2)
})

test_that("a re-read on an unknown or other model is weighted at the Opus rate (Fable M3)", {
  fx <- summary_fixture()
  d <- fx$d
  fwd_run <- gsub("\\", "/", fx$p$run, fixed = TRUE)
  unlink(list.files(d, full.names = TRUE))
  write_lf(c(user_line(sprintf("read %s/briefings/02-refused.md run %s", fwd_run, fx$id)),
             tool_line("m1", "a-model-of-another-kind", "toolu_r", "Read", list(file_path = paste0(fwd_run, "/brief.md")), output = 100),
             result_line("toolu_r", strrep("y", 400))), file.path(d, "anyway-other.jsonl"))
  v <- run_profile(fx$id, d)
  expect_equal(v$claude_reread_anyway_quota, 100 * 2.3)
})

test_that("the session column keeps only a name of a session id's shape (Fable F7), and fix rounds count once (N2)", {
  fx <- summary_fixture()
  write_lf(c(user_line(paste("about", fx$id)), usage_line("m1", "claude-sonnet-4-5", output = 1)), file.path(fx$d, "odd name (C-x).jsonl"))
  s <- attr(run_profile(fx$id, fx$d), "sessions")
  expect_true("other" %in% s$session); expect_false(any(grepl("odd name", s$session, fixed = TRUE)))
  # a fix round resumed after a harness stop is one round: the driver log's transitions count, not the calls
  log_row(fx$id, list(run_id = fx$id, step = "fix", label = "fix-resumed", attempt = 1L, role = "qwen", model = "qwen", counted = "no"))
  expect_equal(run_profile(fx$id, fx$d)$fix_rounds, 2)
})

test_that("the closing briefing of a refused run counts in its own SUMMARY.md (N3); SUMMARY.md lists each briefing's kind and cause (Fable M6, M4)", {
  fx <- summary_fixture()
  run_summary(fx$id, status = "refused", projects_dir = fx$d, closing = "refused")
  v <- utils::read.delim(native_file(fx$p$run, "summary.tsv"), quote = "", colClasses = "character")
  expect_equal(as.numeric(v$briefings_refused), 2); expect_equal(as.numeric(v$briefings_stops), 4)
  md <- paste(readLines(fx$p$summary, warn = FALSE), collapse = "\n")
  expect_match(md, "- 01-gate.md: gate, cause relay (counted)", fixed = TRUE)
  expect_match(md, "- 02-refused.md: refused, cause anyway (logged; re-reading estimate counted)", fixed = TRUE)
  expect_match(md, "the closing refused briefing, written after this summary: cause relay", fixed = TRUE)
  expect_match(md, "Briefings I had to ask to have unpacked", fixed = TRUE)
})

test_that("ping_to_continue_s comes from the driver log's stop and continue times (Fable M4)", {
  id <- toy(); p <- run_paths(id)
  write_lf(c("2026-10-30T08:00:00Z driver: started at step gate_ws (pid 1)",
             "2026-10-30T08:10:00Z step review: needs_carl -> stopped carl",
             "2026-10-30T08:40:00Z continue: resumed at step review (after a carl stop)",
             "2026-10-30T09:00:00Z step implement: harness_error -> stopped harness",
             "2026-10-30T09:05:00Z continue: resumed at step implement (after a harness stop)",
             # Carl's own stop: no ping, so neither this continue nor its wait counts (final fix 2, M-3)
             "2026-10-30T10:00:00Z stop: stopped by Carl (the driver and 2 process(es) below it ended)",
             "2026-10-30T13:00:00Z continue: resumed at step implement (status was stopped_by_carl)",
             # a continue whose last boundary is Carl's stop is not counted even when it names a stop kind
             "2026-10-30T14:00:00Z stop: stopped by Carl (no driver was running)",
             "2026-10-30T15:00:00Z continue: resumed at step implement (after a harness stop)"), p$driver_log)
  v <- run_profile(id, withr::local_tempdir())
  expect_equal(v$continues, 2); expect_equal(v$ping_to_continue_s, 30 * 60 + 5 * 60)
})

# --- dry-run fix 2: /clear-started sessions, subagent transcripts, forks of a relay review ------------------------------
# Log shapes seen live in the dry run (stage2/FACTS.md; .superpowers/sdd/2026-10-29-stage2-relay/dryrun-sessionlog-check.md,
# points 5 and 6; the controller's count-only check of toy run 2's fork).

CLEAR_LINE <- "<command-name>/clear</command-name> <command-message>clear</command-message> <command-args></command-args>"
MODEL_LINE <- "<command-name>/model</command-name> <command-message>model</command-message> <command-args>opus</command-args>"
meta_line <- function(text) jl(list(type = "user", isMeta = TRUE, message = list(role = "user", content = text)))
# The same line with a uuid and a timestamp: a fork's copies keep the reviewer's uuids, its own lines get new ones.
with_ids <- function(line, uuid, ts) {
  o <- jsonlite::fromJSON(line, simplifyVector = FALSE); o$uuid <- uuid; o$timestamp <- ts; jl(o)
}
# Briefings 01-harness (cause anyway) and 02-carl (cause relay); returns the run folder with "/" separators.
two_briefings <- function(id) {
  write_briefing(id, "harness", "a body", cause = "anyway"); write_briefing(id, "carl", "a body", cause = "relay")
  gsub("\\", "/", run_paths(id)$run, fixed = TRUE)
}

test_that("a session started with /clear (and /model) is tied to the briefing its pasted prompt names (dry run, point 5)", {
  id <- toy(); d <- withr::local_tempdir(); fwd_run <- two_briefings(id)
  clear_started <- function(path_text, name) {
    write_lf(c(meta_line("<local-command-caveat>Caveat: the messages below were generated by the user</local-command-caveat>"),
               user_line(CLEAR_LINE), user_line(MODEL_LINE),
               user_line(sprintf("Continue run %s: read %s first", id, path_text)),
               usage_line("m1", "claude-opus-4-5", input = 10, output = 20)), file.path(d, paste0(name, ".jsonl")))
  }
  clear_started(paste0(fwd_run, "/briefings/02-carl.md"), "clear-fwd")
  clear_started(gsub("/", "\\", paste0(fwd_run, "/briefings/02-carl.md"), fixed = TRUE), "clear-back")
  write_lf(c(user_line(CLEAR_LINE), user_line("  <command-message>x</command-message>"),
             user_line(paste0("<local-command-stdout>run ", id, "</local-command-stdout>")),
             usage_line("m1", "claude-sonnet-4-5", output = 5)), file.path(d, "commands-only.jsonl"))
  s <- discussion_sessions(id, d)
  cause <- function(session) unique(s$cause[s$session == session])
  expect_equal(cause("clear-fwd"), "relay"); expect_equal(cause("clear-back"), "relay")
  expect_equal(cause("commands-only"), "unknown")
  v <- run_profile(id, d)
  expect_equal(v$claude_discussion_relay_quota, 2 * 30 * 2.3)
  expect_equal(v$claude_counted_quota, 2 * 30 * 2.3)
  expect_equal(c(v$sessions_relay, v$sessions_unknown, v$claude_logged_unknown_quota), c(2, 1, 5))
  # D: the SUMMARY.md wording for sessions tied to no briefing
  run_summary(id, projects_dir = d)
  md <- paste(readLines(run_paths(id)$summary, warn = FALSE), collapse = "\n")
  expect_match(md, paste0("(1 session(s) tied to no briefing: the first message names none and it is no fork of a relay review; ",
                          "for example a session that drives the trial)"), fixed = TRUE)
})

# A parent session `name` in project folder `proj` (its lines `parent`, or no file when NULL) and its subagent transcripts:
# each element of `agents` is the lines of <proj>/<name>/subagents/agent-<element name>.jsonl (Claude Code's layout,
# dry-run check point 6). Returns the subagents folder.
write_group <- function(proj, name, parent = NULL, agents = list()) {
  sub <- file.path(proj, name, "subagents"); dir.create(sub, recursive = TRUE, showWarnings = FALSE)
  if (!is.null(parent)) write_lf(parent, file.path(proj, paste0(name, ".jsonl")))
  for (a in names(agents)) write_lf(agents[[a]], file.path(sub, paste0("agent-", a, ".jsonl")))
  sub
}

test_that("subagent transcripts count with their parent session, as one session (dry run, point 6)", {
  id <- toy(); d <- withr::local_tempdir(); fwd_run <- two_briefings(id); proj <- file.path(d, "C--proj")
  created <- as.POSIXct(read_state(id)$created, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  sub <- write_group(proj, "parent-1",
    parent = c(user_line(sprintf("read %s/briefings/02-carl.md", fwd_run)), usage_line("p1", "claude-opus-4-5", input = 100)),
    agents = list(a1 = c(user_line("do a subtask"), usage_line("s1", "claude-sonnet-4-5", input = 7, output = 3)),   # names no run
                  a2 = c(user_line(paste("check run", id)), usage_line("s2", "claude-sonnet-4-5", output = 11)),
                  a3 = c(user_line(paste("old run", id)), usage_line("s3", "claude-sonnet-4-5", output = 1000))))
  write_lf("{\"agentType\": \"x\"}", file.path(sub, "agent-a1.meta.json"))
  Sys.setFileTime(file.path(sub, "agent-a3.jsonl"), created - 3600)                  # older than the run: never opened
  opened <- character()
  mock_relay_function("read_session_bytes", function(path) { opened <<- c(opened, basename(path)); readBin(path, "raw", file.size(path)) })
  s <- discussion_sessions(id, d)
  expect_equal(unique(s$session), "parent-1")
  expect_equal(unique(s$cause), "relay"); expect_equal(unique(s$kind), "discussion")
  expect_equal(s$input[s$model == "claude-opus-4-5"], 100)
  sonnet <- s[s$model == "claude-sonnet-4-5", ]
  expect_equal(c(sonnet$input, sonnet$output), c(7, 3 + 11))
  expect_false("agent-a3.jsonl" %in% opened)
  v <- run_profile(id, d)
  expect_equal(v$sessions_relay, 1); expect_equal(v$claude_discussion_relay_quota, 100 * 2.3 + 21)
})

test_that("a subagent group takes kind and cause from its parent; without a parent that mentions the run it is unknown", {
  id <- toy(); d <- withr::local_tempdir(); fwd_run <- two_briefings(id); proj <- file.path(d, "C--proj")
  write_group(proj, "parent-2", parent = c(user_line("unrelated work"), usage_line("p2", "claude-opus-4-5", output = 500)),
              agents = list(b1 = c(user_line(paste("about run", id)), usage_line("s1", "claude-sonnet-4-5", output = 4)),
                            b2 = c(user_line("nothing of the run"), usage_line("s2", "claude-sonnet-4-5", output = 60))))
  write_group(proj, "parent-3", parent = c(user_line(sprintf("read %s/briefings/01-harness.md", fwd_run)), usage_line("p3", "claude-opus-4-5", output = 1)),
              agents = list(c1 = c(user_line(sprintf("read %s/briefings/02-carl.md", fwd_run)), usage_line("s3", "claude-sonnet-4-5", output = 1))))
  write_group(proj, "parent-4", parent = c(user_line(paste("about run", id)), usage_line("p4", "claude-opus-4-5", output = 1)),
              agents = list(d1 = c(user_line("start it"),
                                   tool_line("s4", "claude-sonnet-4-5", "toolu_s", "Bash", list(command = "Rscript relay.R start b.md")),
                                   result_line("toolu_s", paste("run id:", id)))))
  write_group(proj, "odd name (x)", agents = list(e1 = c(user_line(paste("about run", id)), usage_line("s5", "claude-sonnet-4-5", output = 1))))
  s <- discussion_sessions(id, d)
  expect_setequal(unique(s$session), c("parent-2", "parent-3", "parent-4", "other"))
  g2 <- s[s$session == "parent-2", ]
  expect_equal(unique(g2$cause), "unknown")
  expect_equal(g2$model, "claude-sonnet-4-5"); expect_equal(g2$output, 4)          # neither the parent's usage nor b2's
  expect_equal(unique(s$cause[s$session == "parent-3"]), "anyway")                  # the parent decides, not the subagent
  expect_equal(unique(s$kind[s$session == "parent-4"]), "interview")                # a subagent ran the start
  expect_equal(unique(s$cause[s$session == "parent-4"]), "none")
  expect_equal(unique(s$cause[s$session == "other"]), "unknown")                    # no parent file at all
})

test_that("the subagent transcripts of a relay call's own session are left out with it (I3)", {
  id <- toy(); d <- withr::local_tempdir()
  log_row(id, list(run_id = id, step = "review", label = "code-1", attempt = 1L, role = "review", model = "claude-opus-4-5",
                   session = "own-rev", input = 1, output = 1, counted = "yes"))
  write_group(file.path(d, "C--packet"), "own-rev", parent = c(user_line(paste("packet for", id)), usage_line("r1", "claude-opus-4-5", output = 5)),
              agents = list(f1 = c(user_line(paste("packet for", id)), usage_line("r2", "claude-sonnet-4-5", output = 9))))
  expect_equal(nrow(discussion_sessions(id, d)), 0L)
})

# Toy run 2's shape (part C): the relay's review session `rev-S` (a review row in runs.tsv) and Carl's `--fork-session` of
# it, `fork-F`, whose first four lines are copies of the reviewer's (same uuids, message ids and usage), followed by its
# own question (10:00 UTC) and one answer. The copies hold a Read of a file inside the run folder, and the copied review
# prompt names briefing 01 (cause relay): a copied line must give neither usage, re-reading nor the first message.
# Briefings 02-carl (anyway) and 03-outside (relay) both name `--resume rev-S`; tests set their times.
fork_fixture <- function(env = parent.frame()) {
  id <- toy(env); d <- withr::local_tempdir(.local_envir = env); p <- run_paths(id); fwd_run <- gsub("\\", "/", p$run, fixed = TRUE)
  log_row(id, list(run_id = id, step = "review", label = "code-1", attempt = 1L, role = "review", model = "claude-opus-4-5",
                   session = "rev-S", input = 3000, output = 300, counted = "yes"))
  review <- c(with_ids(user_line(sprintf("Review the packet of run %s; see %s/briefings/01-harness.md", id, fwd_run)), "u1", "2026-11-06T08:00:00.000Z"),
              with_ids(tool_line("rA", "claude-opus-4-5", "toolu_c", "Read", list(file_path = paste0(fwd_run, "/brief.md")), output = 100),
                       "u2", "2026-11-06T08:00:10.000Z"),
              with_ids(result_line("toolu_c", strrep("z", 400)), "u3", "2026-11-06T08:00:11.000Z"),
              with_ids(usage_line("rB", "claude-opus-4-5", input = 2000, output = 200), "u4", "2026-11-06T08:01:00.000Z"))
  dir.create(file.path(d, "C--packet")); dir.create(file.path(d, "C--proj"))
  write_lf(review, file.path(d, "C--packet", "rev-S.jsonl"))
  write_lf(c(review, with_ids(user_line("what does the second finding mean?"), "f1", "2026-11-06T10:00:00.000Z"),
             with_ids(usage_line("fA", "claude-opus-4-5", input = 5, output = 7), "f2", "2026-11-06T10:00:05.000Z")),
           file.path(d, "C--proj", "fork-F.jsonl"))
  write_briefing(id, "harness", "a body", cause = "relay")                                                          # 01
  b2 <- write_briefing(id, "carl", c("a question", "claude --resume rev-S --fork-session"), cause = "anyway")      # 02
  b3 <- write_briefing(id, "outside", c("claude --resume rev-S --fork-session"), cause = "relay")                  # 03
  list(id = id, d = d, p = p, b2 = b2, b3 = b3, fwd_run = fwd_run, fork = file.path(d, "C--proj", "fork-F.jsonl"))
}
utc <- function(x) as.POSIXct(x, tz = "UTC")
fork_row <- function(fx) { s <- discussion_sessions(fx$id, fx$d); s[s$session == "fork-F", ] }

test_that("a fork of a relay review counts only its own lines and takes the newest briefing offering it before the fork (part C)", {
  fx <- fork_fixture()
  Sys.setFileTime(fx$b2, utc("2026-11-06 09:00:00")); Sys.setFileTime(fx$b3, utc("2026-11-06 11:00:00"))
  s <- discussion_sessions(fx$id, fx$d)
  expect_equal(unique(s$session), "fork-F")                                          # rev-S itself stays out (I3)
  f <- fork_row(fx)
  expect_equal(f$cause, "anyway"); expect_equal(f$model, "claude-opus-4-5")
  expect_equal(unlist(f[SESSION_TOKEN_COLUMNS], use.names = FALSE), c(5, 0, 0, 7))  # only its own message
  expect_equal(f$reread_est, 0)                                                      # the copied Read is the reviewer's
  v <- run_profile(fx$id, fx$d)
  expect_equal(v$claude_counted_quota, 3300 * 2.3)                                   # the review once, from runs.tsv
  expect_equal(v$claude_logged_anyway_quota, 12 * 2.3)
  # both written before the fork: the newer one (03, relay)
  Sys.setFileTime(fx$b2, utc("2026-11-06 08:30:00")); Sys.setFileTime(fx$b3, utc("2026-11-06 09:30:00"))
  expect_equal(fork_row(fx)$cause, "relay")
  # neither written before the fork's first own line: unknown, logged, and the copied review not counted again
  Sys.setFileTime(fx$b2, utc("2026-11-06 10:30:00")); Sys.setFileTime(fx$b3, utc("2026-11-06 11:00:00"))
  expect_equal(fork_row(fx)$cause, "unknown")
  v <- run_profile(fx$id, fx$d)
  expect_equal(v$claude_logged_unknown_quota, 12 * 2.3); expect_equal(v$claude_counted_quota, 3300 * 2.3)
  # a fork whose own first message names a briefing takes that one's cause (01-harness: relay)
  x <- readLines(fx$fork, warn = FALSE)
  x[5] <- with_ids(user_line(sprintf("read %s/briefings/01-harness.md", fx$fwd_run)), "f1", "2026-11-06T10:00:00.000Z")
  write_lf(x, fx$fork)
  expect_equal(fork_row(fx)$cause, "relay")
})

test_that("a fork's briefing is also found through the briefing's backup resume script (part C)", {
  fx <- fork_fixture()
  # 02 names the session only in logs/backup_resume-02.ps1 (the form backup_lines() writes for a governed source)
  write_lf(c(readLines(fx$b2, warn = FALSE)[1:4], "a question", "(b) the resume command is in logs/backup_resume-02.ps1"), fx$b2)
  dir.create(fx$p$logs, showWarnings = FALSE)
  script <- native_file(fx$p$logs, "backup_resume-02.ps1")
  write_lf("cd 'x'; claude --resume rev-S --fork-session --add-dir 'y'", script)
  Sys.setFileTime(fx$b2, utc("2026-11-06 09:00:00")); Sys.setFileTime(fx$b3, utc("2026-11-06 11:00:00"))
  expect_equal(fork_row(fx)$cause, "anyway")
  unlink(script)
  expect_equal(fork_row(fx)$cause, "unknown")
})

# --- dry-run fix 3, C: fix 2's deferred minors ------------------------------------------------------------------------

# Two relay review sessions rev-S and rev-T, review rows in runs.tsv in `order`, two lines each (rev-T three with
# `t_lines = 3`); fork-F copies all of them, then asks its own question at 10:00. Briefing 02 (anyway) offers rev-S,
# 03 (relay) offers rev-T, both written at 09:00, before the fork.
tie_fixture <- function(order, t_lines = 2, env = parent.frame()) {
  id <- toy(env); d <- withr::local_tempdir(.local_envir = env)
  for (s in order) log_row(id, list(run_id = id, step = "review", label = paste0("code-", s), attempt = 1L, role = "review",
                                    model = "claude-opus-4-5", session = s, input = 1, output = 1, counted = "yes"))
  review <- function(tag, n) vapply(seq_len(n), function(k) with_ids(usage_line(paste0(tag, "m", k), "claude-opus-4-5", output = 100),
                                                                     paste0(tag, k), sprintf("2026-11-06T08:0%d:00.000Z", k)), "")
  s <- review("s", 2); t <- review("t", t_lines)
  dir.create(file.path(d, "C--packet")); dir.create(file.path(d, "C--proj"))
  write_lf(s, file.path(d, "C--packet", "rev-S.jsonl")); write_lf(t, file.path(d, "C--packet", "rev-T.jsonl"))
  write_lf(c(s, t, with_ids(user_line(paste("a question about run", id)), "f1", "2026-11-06T10:00:00.000Z"),
             with_ids(usage_line("fA", "claude-opus-4-5", output = 7), "f2", "2026-11-06T10:00:05.000Z")),
           file.path(d, "C--proj", "fork-F.jsonl"))
  write_briefing(id, "harness", "a body", cause = "relay")                                                  # 01
  b2 <- write_briefing(id, "carl", "claude --resume rev-S --fork-session", cause = "anyway")               # 02
  b3 <- write_briefing(id, "carl", "claude --resume rev-T --fork-session", cause = "relay")                # 03
  Sys.setFileTime(b2, utc("2026-11-06 09:00:00")); Sys.setFileTime(b3, utc("2026-11-06 09:00:00"))
  list(id = id, d = d)
}

test_that("a fork copying equally many lines of two relay sessions is tied to the one first in runs.tsv (dry-run fix 3, C)", {
  f <- fork_row(tie_fixture(c("rev-S", "rev-T")))
  expect_equal(f$cause, "anyway")                                                    # rev-S, offered by 02
  expect_equal(f$output, 7)                                                          # neither session's copies count
  expect_equal(fork_row(tie_fixture(c("rev-T", "rev-S")))$cause, "relay")            # rev-T first: 03
  expect_equal(fork_row(tie_fixture(c("rev-S", "rev-T"), t_lines = 3))$cause, "relay")   # more copied lines beat the order
})

# What the code does (pinned, not endorsed): an own session's log that is older than the run's creation (minus the
# minute of slack) is never opened, and one that cannot be read gives no uuids. Either way the fork's copies of it are
# not recognised: they count as the fork's own lines (the review's usage twice, its Read as re-reading) and the copied
# review prompt, which names briefing 01, is the fork's first message. An unreadable log is counted in attr "unreadable".
test_that("an own session's log older than the run, or unreadable: the fork's copies count as its own (dry-run fix 3, C)", {
  own_lines <- c(input = 1 + 2000 + 5, cache_write = 0, cache_read = 0, output = 100 + 200 + 7)
  fx <- fork_fixture()
  created <- as.POSIXct(read_state(fx$id)$created, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  Sys.setFileTime(file.path(fx$d, "C--packet", "rev-S.jsonl"), created - 3600)
  s <- discussion_sessions(fx$id, fx$d); f <- s[s$session == "fork-F", ]
  expect_equal(unlist(f[SESSION_TOKEN_COLUMNS]), own_lines)
  expect_equal(f$reread_est, 400 / 4)
  expect_equal(f$cause, "relay")                                                     # 01-harness, from the copied prompt
  expect_equal(attr(s, "unreadable"), 0)
  fx <- fork_fixture()
  mock_relay_function("read_session_bytes", function(path) {
    if (basename(path) == "rev-S.jsonl") stop("locked")
    readBin(path, "raw", file.size(path))
  })
  s <- discussion_sessions(fx$id, fx$d); f <- s[s$session == "fork-F", ]
  expect_equal(unlist(f[SESSION_TOKEN_COLUMNS]), own_lines)
  expect_equal(f$cause, "relay")
  expect_equal(attr(s, "unreadable"), 1)
})

test_that("a relay.R start copied into a fork does not make the fork an interview (dry-run fix 3, C)", {
  id <- toy(); d <- withr::local_tempdir()
  log_row(id, list(run_id = id, step = "review", label = "code-1", attempt = 1L, role = "review", model = "claude-opus-4-5",
                   session = "rev-S", input = 1, output = 1, counted = "yes"))
  start <- function(u1, u2) c(
    with_ids(tool_line("rS", "claude-opus-4-5", "toolu_s", "Bash", list(command = "Rscript C:/Dev/llm-relay/relay.R start C:/tmp/brief.md")),
             u1, "2026-11-06T08:00:00.000Z"),
    with_ids(result_line("toolu_s", paste0("run id: ", id, "\nrun folder: somewhere")), u2, "2026-11-06T08:00:05.000Z"))
  own <- c(with_ids(user_line(paste("a question about run", id)), "f1", "2026-11-06T10:00:00.000Z"),
           with_ids(usage_line("fA", "claude-opus-4-5", output = 7), "f2", "2026-11-06T10:00:05.000Z"))
  dir.create(file.path(d, "C--packet")); dir.create(file.path(d, "C--proj"))
  write_lf(start("u1", "u2"), file.path(d, "C--packet", "rev-S.jsonl"))
  write_lf(c(start("u1", "u2"), own), file.path(d, "C--proj", "fork-F.jsonl"))
  write_lf(c(start("g1", "g2"), own), file.path(d, "C--proj", "plain-P.jsonl"))     # the control: the same start, its own lines
  s <- discussion_sessions(id, d)
  expect_equal(unique(s$kind[s$session == "fork-F"]), "discussion")
  expect_equal(unique(s$kind[s$session == "plain-P"]), "interview")
})
