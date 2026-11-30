# The dialog program (spec 6.6): ask_carl() shows Carl a Windows Yes/No box (relay/dialog/ask_carl.ps1, the `dialog`
# program, through run_prog()) and reads his answer as "yes", "no" or "error". The box is the only place the
# question's text is shown: it can hold anything the run's files say, so nothing here logs it (fails closed:
# anything but a clear Yes or No is "error"; Task 3 decides what an error does).

# The dialog's time cap in seconds: RELAY_DIALOG_TIMEOUT_S when it is set to a positive number, else 1800 (a half
# hour; a run's dialog must not wait on a box no one sees).
dialog_timeout_s <- function() {
  v <- suppressWarnings(as.numeric(Sys.getenv("RELAY_DIALOG_TIMEOUT_S")))
  if (length(v) == 1L && !is.na(v) && v > 0) v else 1800
}

# Ask Carl in a Windows Yes/No dialog and return "yes", "no" or "error". The title and the text go to the dialog as
# the RELAY_DIALOG_TITLE and RELAY_DIALOG_TEXT environment variables; the dialog's exit code is the answer (0 Yes, 1
# anything else: No, a cancel or an error of its own). An exit code other than 0 or 1, a timeout (no answer within
# timeout_s) or a failure to start the dialog is "error". A title or text that is not one non-NA, non-empty string
# is "error" before anything is started (fails closed: an empty text must never yield an answerable box, and a
# dropped environment variable must not silently become the script's "(no text)"). Never logs the title or the text.
ask_carl <- function(run_id, title, text, timeout_s = dialog_timeout_s()) {
  one_string <- function(x) is.character(x) && length(x) == 1L && !is.na(x) && nzchar(x)
  if (!one_string(title) || !one_string(text)) return("error")
  p <- run_paths(run_id)
  r <- tryCatch(run_prog("dialog", character(), wd = p$run,
                         env = child_env(run_id, extra = c(RELAY_DIALOG_TITLE = title, RELAY_DIALOG_TEXT = text)),
                         timeout = timeout_s),
                error = function(e) e)
  if (inherits(r, "error")) {
    driver_error_log(run_id, "ask_carl", r)   # the relay's own message: it names no file and holds no text
    return("error")
  }
  if (is.na(r$status)) return("error")   # a timeout: Carl did not answer in time
  if (identical(as.integer(r$status), 0L)) "yes" else if (identical(as.integer(r$status), 1L)) "no" else "error"
}
