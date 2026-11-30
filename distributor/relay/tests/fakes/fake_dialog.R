# Fake `ask_carl.ps1`, started through RELAY_FAKE_DIALOG (never the real dialog: a test must not show a box and
# wait for Carl). Base R only: the fake runs with the child environment, which has no relay library.
#
# RELAY_FAKE_DIALOG_SCENARIO names a file whose first line says what the fake does (a missing file means `yes`):
#   yes   exit status 0 (the relay reads it as "yes")
#   no    exit status 1 (the relay reads it as "no")
#   exit2 exit status 2 (the relay reads it as "error")
#   hang  sleeps 60 s, so a run_prog() timeout (a test sets RELAY_DIALOG_TIMEOUT_S) turns it into "error"
# Every call appends the title and the text it was given (RELAY_DIALOG_TITLE, RELAY_DIALOG_TEXT) to
# <scenario>.text, one call per two lines, and counts calls in <scenario>.n (the first line, rewritten each time).
# The title and the text are never printed: they can hold anything the run's files say.

scen <- Sys.getenv("RELAY_FAKE_DIALOG_SCENARIO")
if (nzchar(scen)) {
  n_file <- paste0(scen, ".n")
  n <- if (file.exists(n_file)) as.integer(readLines(n_file, n = 1L, warn = FALSE)[1]) + 1L else 1L
  writeLines(as.character(n), n_file)
  con <- file(paste0(scen, ".text"), open = "a")
  writeLines(c(Sys.getenv("RELAY_DIALOG_TITLE"), Sys.getenv("RELAY_DIALOG_TEXT")), con)
  close(con)
}
mode <- if (nzchar(scen) && file.exists(scen)) trimws(readLines(scen, n = 1L, warn = FALSE)) else "yes"
if (identical(mode, "no")) quit(status = 1)
if (identical(mode, "exit2")) quit(status = 2)
if (identical(mode, "hang")) Sys.sleep(60)
quit(status = 0)
