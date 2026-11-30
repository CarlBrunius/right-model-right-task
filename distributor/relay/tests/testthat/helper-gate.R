# Test helpers for the send gate (Task 6), reusable by later tasks that need a gate to pass or fail.

# An R script that stands in for node (RELAY_FAKE_NODE): prints `stdout` (and `stderr` on stderr) and exits with
# `status`. With `args_file` it first writes the arguments it was given there, one per line. The script lives in a
# temp file owned by `env`.
fake_node_script <- function(stdout, status = 0L, args_file = NULL, stderr = NULL, env = parent.frame()) {
  f <- withr::local_tempfile(fileext = ".R", .local_envir = env)
  q <- function(x) paste(deparse(x), collapse = "")
  write_lf(c(
    if (!is.null(args_file)) sprintf("writeLines(commandArgs(trailingOnly = TRUE), %s)", q(args_file)),
    if (!is.null(stderr)) sprintf("cat(%s, file = stderr())", q(stderr)),
    sprintf("cat(%s)", q(stdout)),
    sprintf("quit(save = 'no', status = %d)", as.integer(status))
  ), f)
  f
}

# The JSON line gate_scan.mjs prints. `hits`: list of c(file = , shape = ).
gate_json <- function(status, hits = list(), unscannable = 0L, error = "", files = NULL) {
  x <- list(status = status, hits = lapply(hits, as.list), unscannable = unscannable, error = error)
  if (!is.null(files)) x$files <- lapply(files, as.list)
  paste0(as.character(jsonlite::toJSON(x, auto_unbox = TRUE)), "\n")
}

# A temp egress policy (no governed projects, `.rds` a raw data container) and an allow list with only its header
# line, set as RELAY_POLICY and RELAY_ALLOW for the caller's scope: the real scanner never reads Carl's files.
local_gate_policy <- function(env = parent.frame()) {
  d <- withr::local_tempdir(.local_envir = env)
  policy <- file.path(d, "policy.json")
  allow <- file.path(d, "allow.tsv")
  write_lf('{"governed_projects": [], "deny_extensions": [".rds"]}', policy)
  write_lf("sha256\tpath\tadded", allow)
  withr::local_envvar(RELAY_POLICY = policy, RELAY_ALLOW = allow, .local_envir = env)
  list(policy = policy, allow = allow)
}
