# Fake `toast.ps1`, started through RELAY_FAKE_TOAST (never the real toast: it would show a toast and push to the
# phone through ntfy.sh). Base R only: the fake runs with the child environment, which has no relay library.
#
# RELAY_FAKE_TOAST_SCENARIO names a file whose first line says what the fake does (a missing file means `ok`):
#   ok          prints what the real script prints on success ("phone push sent", "toast shown"), exit status 0
#   phone_fail  prints "phone push failed (<detail>)" and "toast shown", exit status 0 (the real script exits 0 even
#               when the phone push fails; the detail is a marker a test checks never reaches the driver log)
#   exit1       prints nothing useful and ends with exit status 1
# Every call writes its arguments, one per line, to <scenario>.args (overwritten), so a test can see exactly what the
# relay passed (-Phone -Title <title> -Text <text>).

args <- commandArgs(trailingOnly = TRUE)
scen <- Sys.getenv("RELAY_FAKE_TOAST_SCENARIO")
if (nzchar(scen)) writeBin(charToRaw(paste0(paste(args, collapse = "\n"), "\n")), paste0(scen, ".args"))
mode <- if (nzchar(scen) && file.exists(scen)) trimws(readLines(scen, n = 1L, warn = FALSE)) else "ok"
if (identical(mode, "phone_fail")) {
  cat("phone push failed (fake detail: SECRET-TOPIC-MARKER)\ntoast shown\n")
} else if (identical(mode, "exit1")) {
  cat("fake toast: exiting with status 1\n")
  quit(status = 1)
} else {
  cat("phone push sent\ntoast shown\n")
}
