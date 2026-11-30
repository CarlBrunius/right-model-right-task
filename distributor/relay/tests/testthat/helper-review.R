# Test helpers for the review step (Task 9): a toy run with a real workspace, review repo and base gate (the real
# scanner, with a temp policy and allow list), the fake claude's scenario, and a stand-in for one finished Qwen round
# (files in ws, a report, a runs.tsv row, a checks file, a snapshot). Nothing here starts the real claude.

# A text file for a fake claude `ok <file>` command, owned by the calling test.
ok_text <- function(text, env = parent.frame()) {
  f <- withr::local_tempfile(fileext = ".txt", .local_envir = env)
  write_lf(text, f)
  f
}

# The toy run of claude_fixture() with its workspace and review repo made, the base gate passed (the repo holds a
# doc/identifiers.tsv defining the shape `xq`: XQ plus five digits) and base test counts in the state. `scenario` is
# the fake claude's scenario (one line per call; "" means any call fails).
review_fixture <- function(scenario, verdict = "VERDICT: approved", env = parent.frame()) {
  local_gate_policy(env)
  repo <- workspace_source(files = list("README.md" = "toy repository", "R/f.R" = paste0("f", 1:40, " <- ", 1:40),
                                        ".gitignore" = "results/",
                                        "doc/identifiers.tsv" = c("name\tpattern", "xq\tXQ[0-9]{5}")), env = env)
  fx <- claude_fixture(scenario, verdict, env = env, repo = repo)
  make_workspace(fx$id)
  g <- gate_workspace(fx$id)
  stopifnot(identical(g$result, "pass"))
  update_state(fx$id, base_counts = list(passed = 5, failed = 0))
  fx
}

# One finished Qwen round: `files` (path -> text) written in ws, `report` as the call's final message, one runs.tsv row
# (`step` is implement, fix, retry, plan or revise; `attempt` 1 starts a call, 2 is a continuation), for a code step a
# checks file, then snapshot(). `label` names the attempt's files. Returns the review repo's new HEAD.
qwen_done <- function(fx, label, step, files = list(), report = "Done.", attempt = 1L, snap = TRUE,
                      checks = c("tests passed 5 failed 0 ran yes (base passed 5 failed 0)", "stray -", "report yes", "fails none")) {
  p <- fx$p
  for (f in names(files)) {
    target <- file.path(p$ws, f)
    dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)
    write_lf(files[[f]], target)
  }
  if (!is.null(report)) write_lf(report, native_file(p$logs, paste0(label, ".report.md")))
  log_row(fx$id, list(run_id = fx$id, step = step, label = label, attempt = attempt, role = "qwen", outcome = "ok",
                      counted = "no"))
  if (step %in% c("implement", "fix", "retry")) write_lf(checks, native_file(p$logs, paste0(label, ".checks.txt")))
  if (snap) snapshot(fx$id, label)$commit
}

# One of Carl's answers as `relay continue` leaves it (dry-run fix 6, round 1): answers\<name> holding `text`, its sha
# recorded in state$carl_answers. Returns the file's path.
continued_answer <- function(fx, name, text) {
  f <- native_file(fx$p$answers, name)
  write_lf(text, f)
  rec <- read_state(fx$id)$carl_answers
  rec <- if (is.list(rec)) rec else list()
  rec[[f]] <- file_sha256(f)
  update_state(fx$id, carl_answers = rec)
  f
}

# The lines of a packet file.
packet_lines <- function(fx, name) readLines(native_file(fx$p$packet, name), warn = FALSE)
