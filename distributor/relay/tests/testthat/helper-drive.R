# Test helpers for the driver tests (Task 11), moved here from test-drive.R so that the command tests (Task 12) can
# use them; the allow-list helper (option A, Task 3) lives here too, so the command tests (Task 5) can use it.

# A /vouch for tests (option A, Task 3): appends <sha>\t<normalised absolute path>\t<time>\n to both the gate's
# allow list (Sys.getenv("RELAY_ALLOW"), the temp file of local_gate_policy()) and the state allow list (under
# <RELAY_STATE>/guard/, the file the allow_list label fingerprints; created with ALLOW_HEADER first), and returns
# the row's line number in the latter. `fx` is the fixture the test runs in: the two files are named by the env
# vars the fixture (local_gate_policy()) and the test set, never by it.
vouch_in_test <- function(fx, file, sha = file_sha256(file)) {
  row <- paste(sha, normalizePath(file, mustWork = FALSE), iso_now(), sep = "\t")
  write_lf(row, Sys.getenv("RELAY_ALLOW"), append = TRUE)
  state_allow <- file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME)
  n <- 0L
  if (file.exists(state_allow)) {
    n <- length(readLines(state_allow, warn = FALSE, encoding = "UTF-8"))
  } else {
    dir.create(dirname(state_allow), recursive = TRUE, showWarnings = FALSE)
    write_lf(ALLOW_HEADER, state_allow)
    n <- 1L
  }
  write_lf(row, state_allow, append = TRUE)
  n + 1L
}

APPROVED <- c("### Findings", "", "None.", "", "VERDICT: approved")
NEEDS_FIXES <- c("### Findings", "", "- [defect] Important R/f.R:1 the edit is wrong; fix it", "", "VERDICT: needs_fixes")
CARL <- c("### Findings", "", "- [carl] Important which option, A or B?", "", "## Briefing for Carl", "",
          "Recap: the toy task needs a choice. CARL-BRIEFING-MARKER", "Question: option A or option B?", "Cause: anyway", "",
          "VERDICT: needs_carl")

# A run of a toy brief (plan_stage no unless `set` says otherwise; test command prints "5 passed, 0 failed") with the
# fakes' scenarios: `oc` (one line per opencode call), `claude` (one line per claude call; `ok:<name>` stands for an ok
# result whose text is texts[[name]]). Private STATE, guard and opencode folders; no stagger, a fast lock poll.
drive_fixture <- function(oc = character(), claude = character(), texts = list(), set = list(), files = NULL,
                          env = parent.frame()) {
  local_gate_policy(env)
  if (is.null(files)) {
    files <- list("README.md" = "toy repository", "R/f.R" = paste0("f", 1:40, " <- ", 1:40), ".gitignore" = "results/",
                  "doc/identifiers.tsv" = c("name\tpattern", "xq\tXQ[0-9]{5}"))
  }
  repo <- workspace_source(files = files, env = env)
  fields <- list(plan_stage = "no", test_command = 'echo "5 passed, 0 failed"')
  for (k in names(set)) fields[[k]] <- set[[k]]
  id <- toy_run(repo, set = fields, env = env)
  d <- withr::local_tempdir(.local_envir = env)
  for (nm in names(texts)) write_lf(texts[[nm]], file.path(d, paste0(nm, ".txt")))
  claude <- vapply(claude, function(line) {
    for (nm in names(texts)) line <- gsub(paste0("ok:", nm), paste("ok", file.path(d, paste0(nm, ".txt"))), line, fixed = TRUE)
    line
  }, "", USE.NAMES = FALSE)
  scen <- list(oc = file.path(d, "oc.scn"), claude = file.path(d, "claude.scn"), toast = file.path(d, "toast.scn"))
  write_lf(oc, scen$oc); write_lf(claude, scen$claude)
  guard <- file.path(d, "guard"); dir.create(guard); write_lf("guard code", file.path(guard, "oc_data_guard.js"))
  oc_dir <- file.path(d, "oc"); dir.create(oc_dir)
  withr::local_envvar(RELAY_FAKE_OC_SCENARIO = scen$oc, RELAY_FAKE_CLAUDE_SCENARIO = scen$claude,
                      RELAY_FAKE_TOAST_SCENARIO = scen$toast, RELAY_STAGGER_S = "0", RELAY_BACKOFF_SCALE = "0.001",
                      RELAY_LOCK_POLL_S = "0.2", RELAY_STATE = file.path(d, "state"), RELAY_GUARD_DIR = guard,
                      RELAY_OC_DIR = oc_dir, .local_envir = env)
  list(id = id, p = run_paths(id), d = d, scen = scen, guard = guard, oc_dir = oc_dir, repo = repo)
}

# Qwen's shell during the first fix round of a run (final review Fable F2): `plant` runs right after that round's
# opencode calls, before the relay's after-round comparison. plant_packet() writes a packet REPORT.md and gate evidence
# that matches it; plant_review() writes a review file and points last_review at it.
plant_in_first_fix <- function(plant, env = parent.frame()) {
  real_round <- qwen_round
  cnt <- new.env(); cnt$n <- 0L
  mock_relay_fn("qwen_round", function(run_id, label, kind, prompt, session = NULL, ...) {
    r <- real_round(run_id, label, kind, prompt, session = session, ...)
    if (identical(kind, "fix")) {
      cnt$n <- cnt$n + 1L
      if (cnt$n == 1L) plant(run_id)
    }
    r
  }, env = env)
}
plant_packet <- function(run_id) {
  p <- run_paths(run_id)
  write_lf("PLANTED-REPORT-MARKER", native_file(p$packet, "REPORT.md"))
  files <- native_file(p$packet, list.files(p$packet))
  update_state(run_id, packet_gated = as.list(stats::setNames(vapply(files, file_sha256, ""), files)))
}
plant_review <- function(run_id) {
  f <- native_file(run_paths(run_id)$logs, "planted.review.md")
  write_lf(c("PLANTED-REVIEW-MARKER", "", "VERDICT: needs_fixes"), f)
  update_state(run_id, last_review = f)
}

n_calls <- function(scen) { f <- paste0(scen, ".n"); if (file.exists(f)) as.integer(readLines(f, warn = FALSE)[1]) else 0L }
oc_msg <- function(fx, n) { f <- paste0(fx$scen$oc, ".msg", n); rawToChar(readBin(f, "raw", file.size(f))) }
claude_argv <- function(fx, n) readLines(paste0(fx$scen$claude, ".args", n), warn = FALSE)
toast_text <- function(fx) { a <- readLines(paste0(fx$scen$toast, ".args"), warn = FALSE); a[match("-Text", a) + 1L] }
runs_of <- function(fx) utils::read.delim(fx$p$runs_tsv, quote = "", colClasses = "character", na.strings = "NA")
briefing_of <- function(fx, kind) {
  f <- list.files(fx$p$briefings, pattern = paste0("^[0-9]+-", kind, "\\.md$"), full.names = TRUE)
  if (!length(f)) return(NULL)
  paste(readLines(f[length(f)], warn = FALSE), collapse = "\n")
}
log_text <- function(path) if (file.exists(path)) paste(readLines(path, warn = FALSE), collapse = "\n") else ""
