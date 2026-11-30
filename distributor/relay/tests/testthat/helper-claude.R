# Test helpers for the Claude calls (Task 8): a toy run with a packet and a review tree, the fake claude's scenario
# and probe files, a fixture user-settings file, and child R processes that hold the machine-wide lock. Nothing here
# starts the real claude: RELAY_FAKE_CLAUDE (setup.R) points at relay/tests/fakes/fake_claude.R.

# A run whose packet holds DIFF.txt, with a scenario for the fake claude, a private STATE folder (so the lock is the
# test's own), a fast lock poll, and a fixture ~/.claude folder (settings.json with two shell allow rules, a Read
# allow rule and a deny rule). `verdict` is the text an `ok` line returns; write `{OK}` in the scenario for its path.
claude_fixture <- function(scenario, verdict = "VERDICT: approved", env = parent.frame(), repo = workspace_source(env = env)) {
  id <- toy_run(repo, env = env)
  p <- run_paths(id)
  dir.create(p$packet, showWarnings = FALSE)
  write_lf("diff --git a/R/f.R b/R/f.R", file.path(p$packet, "DIFF.txt", fsep = "\\"))
  ok_file <- withr::local_tempfile(fileext = ".txt", .local_envir = env)
  write_lf(verdict, ok_file)
  scen <- withr::local_tempfile(fileext = ".scn", .local_envir = env)
  write_lf(gsub("{OK}", ok_file, scenario, fixed = TRUE), scen)
  cdir <- withr::local_tempdir(.local_envir = env)
  write_lf(c('{"permissions": {',
             '  "allow": ["Bash(npx gsd-core *)", "Read(.planning/*)", "PowerShell(Get-ChildItem *)"],',
             '  "deny": ["Bash(qwentin guard override*)"]},',
             ' "defaultMode": "auto"}'), file.path(cdir, "settings.json"))
  withr::local_envvar(RELAY_FAKE_CLAUDE_SCENARIO = scen, RELAY_STATE = withr::local_tempdir(.local_envir = env),
                      RELAY_LOCK_POLL_S = "0.2", RELAY_CLAUDE_DIR = cdir, .local_envir = env)
  record_chain(id)
  list(id = id, p = run_paths(id), scen = scen, repo = repo)
}

# Store the outside world as it is now as the run's chain record (what step_gate_ws and every clean comparison do), so
# that claude_call() finds nothing changed. A test that edits a stop-tier file on purpose calls it again afterwards.
record_chain <- function(id) {
  update_state(id, outside_chain = chain_of(outside_stop_tier(id)))
  invisible(id)
}

# A review tree under `dir`: sync.conf (when `push_dirs` is not NULL), the named top-level files and folders.
make_tree <- function(dir, push_dirs = c("analysis", "src", "doc"), files = c("README.md", "CLAUDE.md"),
                      dirs = c("src", "doc", "devel", "scenario", ".git")) {
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  if (!is.null(push_dirs)) write_lf(c("# sync settings", paste("push_dirs =", paste(push_dirs, collapse = " "))),
                                    file.path(dir, "sync.conf"))
  for (f in files) write_lf("x", file.path(dir, f))
  for (d in dirs) { dir.create(file.path(dir, d), showWarnings = FALSE); write_lf("y", file.path(dir, d, "a.R")) }
  dir
}

claude_calls <- function(fx) {
  nf <- paste0(fx$scen, ".n")
  if (file.exists(nf)) as.integer(readLines(nf, warn = FALSE)[1]) else 0L
}

# The arguments the fake received in call n (unescaped).
claude_args <- function(fx, n = 1L) {
  f <- paste0(fx$scen, ".args", n)
  x <- strsplit(rawToChar(readBin(f, "raw", file.size(f))), "\n", fixed = TRUE)[[1]]
  vapply(x, function(a) {
    out <- ""; i <- 1L; ch <- strsplit(a, "")[[1]]
    while (i <= length(ch)) {
      if (ch[i] == "\\" && i < length(ch)) {
        nx <- ch[i + 1L]
        out <- paste0(out, switch(nx, n = "\n", r = "\r", "\\" = "\\", paste0("\\", nx))); i <- i + 2L
      } else { out <- paste0(out, ch[i]); i <- i + 1L }
    }
    out
  }, "", USE.NAMES = FALSE)
}

# The values of a variadic flag: the arguments after `flag` up to the next one starting with "--".
flag_values <- function(argv, flag) {
  i <- match(flag, argv)
  if (is.na(i)) return(NULL)
  rest <- argv[-seq_len(i)]
  stop_at <- which(startsWith(rest, "--"))[1]
  if (is.na(stop_at)) rest else rest[seq_len(stop_at - 1L)]
}

claude_probe <- function(fx, n = 1L) {
  kv <- strsplit(readLines(paste0(fx$scen, ".probe", n), warn = FALSE), "\t", fixed = TRUE)
  stats::setNames(lapply(kv, function(x) if (length(x) >= 2L) x[2] else ""), vapply(kv, `[`, "", 1L))
}

claude_times <- function(fx, n = 1L) as.numeric(readLines(paste0(fx$scen, ".t", n), warn = FALSE))

# A stream-json file from the given lines (CRLF endings when crlf = TRUE, as a Windows tool could write).
stream_file <- function(lines, crlf = FALSE, env = parent.frame()) {
  f <- withr::local_tempfile(fileext = ".jsonl", .local_envir = env)
  writeBin(charToRaw(enc2utf8(paste0(paste(lines, collapse = if (crlf) "\r\n" else "\n"), "\n"))), f)
  f
}

# Replace a relay function (setup.R sources relay/R into the global environment) for the rest of the calling test,
# e.g. to stand in for ps. The original is restored when the test ends.
mock_relay_fn <- function(name, value, env = parent.frame()) {
  old <- get(name, envir = globalenv())
  assign(name, value, envir = globalenv())
  withr::defer(assign(name, old, envir = globalenv()), envir = env)
}

# Evaluate `expr` with an elapsed-time limit, so a lock test whose guard is broken fails instead of waiting forever.
within_seconds <- function(s, expr) {
  setTimeLimit(elapsed = s, transient = TRUE)
  on.exit(setTimeLimit(elapsed = Inf), add = TRUE)
  expr
}

# --- child processes that hold the lock -----------------------------------------------------------------------------

lock_child_script <- function() {
  f <- file.path(tempdir(), "relay-lock-child.R")
  if (!file.exists(f)) {
    writeLines(c(
      "a <- commandArgs(TRUE); root <- a[1]; hold <- as.numeric(a[2]); out <- a[3]; touch <- a[4]",
      "for (f in sort(list.files(file.path(root, 'relay', 'R'), pattern = '\\\\.R$', full.names = TRUE))) sys.source(f, envir = globalenv())",
      "r <- with_claude_lock('lockchild', {",
      "  t0 <- as.numeric(Sys.time()); Sys.sleep(hold)",
      "  if (touch != '-') cat('changed while the lock was held\\n', file = touch, append = TRUE)",
      "  c(t0, as.numeric(Sys.time())) })",
      "writeLines(format(c(r$value, r$wait_s), digits = 17), out)"), f)
  }
  f
}

# Start an R child that takes the claude lock, holds it `hold` seconds (appending a line to `touch` just before it
# lets go, when given) and writes "<start> <end> <wait_s>" to its out file. The child sees the test's RELAY_STATE.
start_lock_child <- function(hold, touch = "-") {
  out <- tempfile("lock-child-", fileext = ".txt")
  rscript <- file.path(R.home("bin"), "Rscript.exe")
  proc <- processx::process$new(rscript, c("--vanilla", lock_child_script(), relay_root(), hold, out, touch),
                                env = c("current", R_LIBS = paste(.libPaths(), collapse = ";")),
                                stdout = "|", stderr = "|", cleanup_tree = TRUE)
  list(proc = proc, out = out)
}

# Wait until the lock exists and names a lock child (run id "lockchild") as its holder. (Rscript.exe starts R as its
# own child, so the holder's pid is not the pid processx reports.)
wait_for_lock_holder <- function(timeout = 30) {
  owner <- file.path(state_root(), "claude.lock", "owner")
  t0 <- Sys.time()
  while (as.numeric(difftime(Sys.time(), t0, units = "secs")) < timeout) {
    if (file.exists(owner)) {
      x <- tryCatch(read_lock_owner(file.path(state_root(), "claude.lock")), error = function(e) NULL)
      if (!is.null(x) && identical(x$run_id, "lockchild")) return(invisible(TRUE))
    }
    Sys.sleep(0.05)
  }
  stop("the child never took the lock")
}

lock_child_result <- function(child) {
  child$proc$wait(60000)
  if (!file.exists(child$out)) stop("lock child failed: ", child$proc$read_all_error())
  as.numeric(readLines(child$out, warn = FALSE))
}
