# The only place the relay starts external programs: relay_programs(), child_env() and run_prog().
# Every other relay file calls run_prog(); a static test (test-no-direct-processes.R) enforces this.
# Tests swap in fake programs with RELAY_FAKE_<NAME> (an R script, run through Rscript).

PROGRAM_NAMES <- c("opencode", "claude", "git", "rscript", "node", "bash", "powershell", "toast", "ocstats", "dialog",
                   "vouch")

# Programs that must never run for real in a test: a missing fake is an error. The dialog would show a box to Carl
# (and wait for him), and the vouch script shows the guard's dialog and writes his real allow list.
REFUSED_IN_TEST <- c("opencode", "claude", "toast", "ocstats", "dialog", "vouch")

in_test_mode <- function() identical(Sys.getenv("RELAY_TEST"), "1") || identical(Sys.getenv("TESTTHAT"), "true")

must_exist <- function(path, what) {
  if (!file.exists(path)) stop(what, " not found: ", path, call. = FALSE)
  path
}

local_app_data <- function() {
  v <- Sys.getenv("LOCALAPPDATA")
  if (!nzchar(v)) stop("LOCALAPPDATA is not set", call. = FALSE)
  native_path(v)
}

git_bash_path <- function() file.path(local_app_data(), "Programs", "Git", "bin", "bash.exe", fsep = "\\")

rscript_path <- function() {
  # R.home("bin") is bin/x64 on a 64-bit R (which holds an Rscript.exe too); fall back to R_HOME/bin.
  cand <- file.path(c(R.home("bin"), file.path(R.home(), "bin")), "Rscript.exe")
  cand <- cand[file.exists(cand)]
  if (!length(cand)) stop("Rscript.exe not found under ", R.home(), call. = FALSE)
  native_path(cand[1])
}

on_path <- function(cmd) {
  p <- unname(Sys.which(cmd))
  if (!nzchar(p)) stop(cmd, " not found on PATH", call. = FALSE)
  native_path(p)
}

powershell_path <- function() {
  fixed <- file.path(Sys.getenv("SystemRoot"), "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
  if (nzchar(Sys.getenv("SystemRoot")) && file.exists(fixed)) native_path(fixed) else on_path("powershell")
}

opencode_path <- function() {
  # The newest WinGet install of opencode 2 (Anomaly.OpenCode). No fallback to opencode 1 (SST.opencode): the relay
  # runs `opencode run --standalone` and ocstats reads opencode 2's session tables.
  found <- Sys.glob(file.path(local_app_data(), "Microsoft", "WinGet", "Packages", "Anomaly.OpenCode_*",
                              "opencode.exe"))
  if (!length(found)) stop("opencode.exe not found under the WinGet packages folder", call. = FALSE)
  native_path(found[which.max(file.mtime(found))])
}

real_program <- function(name) {
  switch(name,
    opencode = opencode_path(),
    claude = must_exist(file.path(Sys.getenv("USERPROFILE"), ".local", "bin", "claude.exe", fsep = "\\"), "claude.exe"),
    git = on_path("git"),
    rscript = rscript_path(),
    node = on_path("node"),
    bash = must_exist(git_bash_path(), "Git Bash"),
    powershell = powershell_path(),
    toast = c(powershell_path(), "-NoProfile", "-File",
              must_exist(file.path(local_app_data(), "onboard-tools", "toast.ps1", fsep = "\\"), "toast.ps1")),
    ocstats = c(on_path("node"),
                must_exist(file.path(relay_root(), "relay", "node", "oc_stats.mjs", fsep = "\\"), "oc_stats.mjs")),
    dialog = c(powershell_path(), "-NoProfile", "-File",
               must_exist(file.path(relay_root(), "relay", "dialog", "ask_carl.ps1", fsep = "\\"), "ask_carl.ps1")),
    vouch = c(on_path("node"),
              must_exist(file.path(relay_root(), "guard", "oc_data_guard_vouch.mjs", fsep = "\\"), "oc_data_guard_vouch.mjs"))
  )
}

# The command prefix (program followed by fixed leading arguments) for one program, resolved now.
relay_program <- function(name) {
  if (!is.character(name) || length(name) != 1L || !name %in% PROGRAM_NAMES) {
    stop("Unknown program '", paste(format(name), collapse = " "), "'; known: ",
         paste(PROGRAM_NAMES, collapse = ", "), call. = FALSE)
  }
  # A fake only makes sense in test mode: outside it, a stray RELAY_FAKE_* would silently replace a real program.
  if (!in_test_mode()) {
    stray <- paste0("RELAY_FAKE_", toupper(PROGRAM_NAMES))
    stray <- stray[nzchar(Sys.getenv(stray))]
    if (length(stray)) {
      stop(paste(stray, collapse = ", "), " set outside test mode (neither RELAY_TEST=1 nor TESTTHAT=true); unset ",
           if (length(stray) > 1L) "them" else "it", call. = FALSE)
    }
  }
  fake_var <- paste0("RELAY_FAKE_", toupper(name))
  fake <- Sys.getenv(fake_var)
  if (nzchar(fake)) {
    if (!file.exists(fake)) stop(fake_var, " names a script that does not exist: ", fake, call. = FALSE)
    return(c(rscript_path(), native_path(normalizePath(fake, winslash = "\\"))))
  }
  if (name %in% REFUSED_IN_TEST && in_test_mode()) {
    stop("Refusing to start the real ", name, " in test mode: set ", fake_var,
         " to a fake script (relay/tests/fakes)", call. = FALSE)
  }
  real_program(name)
}

# A named collection of the eleven command prefixes. Each entry is resolved at access (so a fake set after
# this file was sourced is used, and a missing fake only fails for the program that is requested).
relay_programs <- function() {
  programs <- new.env(parent = emptyenv())
  for (nm in PROGRAM_NAMES) {
    local({
      this <- nm
      makeActiveBinding(this, function() relay_program(this), programs)
    })
  }
  lockEnvironment(programs, bindings = TRUE)
  programs
}

# --- environment for child processes -------------------------------------------------------------------------

points_into_root <- function(value) {
  entries <- strsplit(value, ";", fixed = TRUE)[[1]]
  entries <- entries[nzchar(entries)]
  if (!length(entries)) return(FALSE)
  canon <- function(x) sub("/+$", "", tolower(normalizePath(x, winslash = "/", mustWork = FALSE)))
  root <- canon(relay_root())
  entries <- canon(entries)
  any(entries == root | startsWith(entries, paste0(root, "/")))
}

# The environment a child process starts with: the current one, minus Claude Code's own variables (CLAUDECODE,
# CLAUDE_PID, every CLAUDE_CODE_*: a launching session's messaging token and socket must not reach a child, whose
# shell Qwen can read), renv's and opencode's, any variable named like a credential (TOKEN, SECRET, PASSWORD,
# API_KEY, APIKEY, or ending in _PAT), every GIT_* (GIT_CONFIG_COUNT/KEY/VALUE, GIT_CONFIG_PARAMETERS, GIT_DIR, ... in the
# launching shell would configure or redirect the relay's own git calls: dry-run fix 3), XDG_CONFIG_HOME (a child would
# read git and opencode config from a folder the stop tier does not watch: round 1, M2), PWD and OLDPWD (opencode
# follows PWD over its real working directory, so a PWD left by the launching shell moved Qwen's project folder out
# of the workspace: dry-run fix 5), and any R library/profile
# variable that points into the relay's root; plus CLAUDE_CODE_GIT_BASH_PATH, HOME = USERPROFILE and, for a run,
# TEMP/TMP/R_LIBS inside that run's folder and RELAY_RUN_ID = the run id (the mark `stop` and `handover` sweep for,
# commands.R). `extra` is added last, after the drops (GIT_ISOLATED_ENV reaches git that way).
# RELAY_* variables pass through (a detached driver must inherit RELAY_TEST and RELAY_FAKE_*).
child_env <- function(run_id = NULL, extra = character()) {
  cur <- Sys.getenv()
  env <- stats::setNames(as.character(cur), names(cur))
  up <- toupper(names(env))
  drop <- up %in% c("CLAUDECODE", "CLAUDE_PID", "XDG_CONFIG_HOME") | startsWith(up, "CLAUDE_CODE_") |
    up %in% c("PWD", "OLDPWD") | startsWith(up, "RENV_") | startsWith(up, "OPENCODE_") | startsWith(up, "GIT_") |
    grepl("TOKEN|SECRET|PASSWORD|API_KEY|APIKEY|_PAT$", up)
  for (v in c("R_LIBS", "R_LIBS_USER", "R_LIBS_SITE", "R_PROFILE_USER")) {
    i <- which(up == v)
    if (length(i) && any(vapply(env[i], points_into_root, logical(1)))) drop[i] <- TRUE
  }
  env <- env[!drop]

  # HOME = USERPROFILE (ruling X1): R started without HOME sets its own (R_USER, here a OneDrive Documents folder),
  # and a child would then read the wrong global git config and default excludes file and resolve `~` there.
  profile <- Sys.getenv("USERPROFILE")
  if (!nzchar(profile)) stop("USERPROFILE is not set; child processes need it as HOME", call. = FALSE)
  set <- c(CLAUDE_CODE_GIT_BASH_PATH = git_bash_path(), HOME = profile)
  if (!is.null(run_id)) {
    p <- run_paths(run_id)
    set <- c(set, TEMP = p$tmp, TMP = p$tmp, R_LIBS = p$rlib, RELAY_RUN_ID = run_id)
  }
  extra <- unlist(as.list(extra))
  if (length(extra)) {
    if (is.null(names(extra)) || any(!nzchar(names(extra)))) stop("extra must be a named character vector", call. = FALSE)
    set <- c(set, extra)
  }
  set <- set[!duplicated(toupper(names(set)), fromLast = TRUE)]   # Windows names are case-insensitive
  env <- env[!toupper(names(env)) %in% toupper(names(set))]
  c(env, set)
}

# --- the runner ----------------------------------------------------------------------------------------------

# Run one program to completion (or timeout) and return list(status, timed_out, seconds, stdout, stderr).
# Never errors on a non-zero status; stdin is the null device. stdout/stderr = NULL captures the stream as
# text; a file path sends it to that file and returns the path in its place. With cleanup_tree = TRUE
# (the default) processx kills the child's whole process tree when it ends; only a detached launch passes FALSE.
run_prog <- function(name, args, wd, env = child_env(), timeout = Inf, stdout = NULL, stderr = NULL,
                     cleanup_tree = TRUE) {
  if (!is.character(env) || is.null(names(env)) || anyNA(names(env)) || any(!nzchar(names(env)))) {
    stop("env must be a fully named character vector (no NULL, no \"current\")", call. = FALSE)
  }
  cmd <- relay_program(name)
  to_file <- function(path) if (is.null(path)) "|" else native_path(normalizePath(path, winslash = "\\", mustWork = FALSE))
  proc <- processx::process$new(
    command = cmd[1], args = c(cmd[-1], as.character(args)), wd = wd, env = env, stdin = NULL,
    stdout = to_file(stdout), stderr = to_file(stderr), cleanup_tree = cleanup_tree,
    windows_hide_window = TRUE, encoding = "UTF-8"
  )
  # As processx::run() does: with cleanup_tree, kill every process the child left behind (they carry its
  # environment marker) even after it exited; without it, only a still-running child.
  on.exit({
    if (cleanup_tree) proc$kill_tree() else if (proc$is_alive()) proc$kill()
  }, add = TRUE)

  out <- character(); err <- character()
  drain <- function() {   # non-blocking; keeps only non-empty chunks
    if (is.null(stdout)) { x <- proc$read_output(); if (nzchar(x)) out <<- c(out, x) }
    if (is.null(stderr)) { x <- proc$read_error(); if (nzchar(x)) err <<- c(err, x) }
  }
  piped <- is.null(stdout) || is.null(stderr)
  t0 <- proc.time()[["elapsed"]]
  timed_out <- FALSE
  while (proc$is_alive()) {
    if (proc.time()[["elapsed"]] - t0 > timeout) {
      timed_out <- TRUE
      # Keep the pipes open so that what the child already wrote can still be read below.
      if (cleanup_tree) proc$kill_tree(close_connections = FALSE) else proc$kill(close_connections = FALSE)
      break
    }
    if (piped) proc$poll_io(100) else proc$wait(100)
    drain()
  }
  proc$wait(5000)
  # Pick up what is left in the pipes without waiting for EOF (a grandchild may still hold them).
  repeat {
    before <- length(out) + length(err)
    drain()
    if (length(out) + length(err) == before || (!is.null(stdout) && !is.null(stderr))) break
  }
  seconds <- proc.time()[["elapsed"]] - t0
  list(
    status = if (timed_out) NA_integer_ else as.integer(proc$get_exit_status()),
    timed_out = timed_out,
    seconds = seconds,
    stdout = if (is.null(stdout)) paste(out, collapse = "") else stdout,
    stderr = if (is.null(stderr)) paste(err, collapse = "") else stderr
  )
}
