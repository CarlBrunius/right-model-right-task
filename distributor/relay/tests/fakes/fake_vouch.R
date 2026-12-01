# Fake of the data guard's vouch script, started through RELAY_FAKE_VOUCH (never the real script: it shows Carl a
# dialog and writes his real allow list). Base R only: the fake runs with the child environment, which has no relay
# library.
#
# Called with one argument, an absolute file path. It learns the state allow list's path from the environment
# variable RELAY_FAKE_VOUCH_STATE_ALLOW, which a test sets; the fake never spells the file name. Unset (or no
# argument): exit status 1, nothing written.
# When the argument's normalised path (case-insensitive, either slash) is already the path of a row in the state
# allow list, it prints `Already vouched` (no path) and adds nothing. Otherwise it appends
# <sha256 of the file>\t<normalised absolute path>\t<time> to RELAY_ALLOW (when set) and to the state allow list
# (created with the header line when absent) and prints `Vouched: 1 file`. It counts calls in
# <RELAY_FAKE_VOUCH_STATE_ALLOW>.n (one number, rewritten each call), as fake_dialog.R does. Exit status 0 in both
# the vouched and the already-vouched case.

state_allow <- Sys.getenv("RELAY_FAKE_VOUCH_STATE_ALLOW")
args <- commandArgs(trailingOnly = TRUE)
if (!nzchar(state_allow) || length(args) != 1L) quit(status = 1)
path <- args[1]
if (!file.exists(path) || dir.exists(path)) quit(status = 1)
n_file <- paste0(state_allow, ".n")
dir.create(dirname(state_allow), recursive = TRUE, showWarnings = FALSE)
n <- if (file.exists(n_file)) as.integer(readLines(n_file, n = 1L, warn = FALSE)[1]) + 1L else 1L
writeLines(as.character(n), n_file)
norm <- function(p) tolower(normalizePath(p, winslash = "/", mustWork = FALSE))
already <- FALSE
if (file.exists(state_allow)) {
  rows <- readLines(state_allow, warn = FALSE, encoding = "UTF-8")
  already <- any(vapply(rows, function(r) {
    f <- strsplit(r, "\t", fixed = TRUE)[[1]]
    length(f) >= 2L && nzchar(f[2]) && norm(f[2]) == norm(path)
  }, logical(1)))
}
if (already) {
  cat("Already vouched\n")
  quit(status = 0)
}
append_bytes <- function(text, file) {
  con <- file(file, open = "ab")
  on.exit(close(con))
  writeBin(charToRaw(text), con)
}
row <- paste0(unname(tools::sha256sum(path)), "\t", normalizePath(path, mustWork = FALSE), "\t",
              format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"), "\n")
if (nzchar(Sys.getenv("RELAY_ALLOW"))) append_bytes(row, Sys.getenv("RELAY_ALLOW"))
if (!file.exists(state_allow)) append_bytes("sha256\tpath\tadded\n", state_allow)
append_bytes(row, state_allow)
cat("Vouched: 1 file\n")
quit(status = 0)
