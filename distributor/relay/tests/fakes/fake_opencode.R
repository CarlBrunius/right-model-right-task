# Fake `opencode run`, started through RELAY_FAKE_OPENCODE (never the real opencode). Arguments as the relay passes
# them: run --standalone --auto --model <model> [-s <session>] <message>.
#
# RELAY_FAKE_OC_SCENARIO names a scenario file: one line per call (the nth call reads line n; a call past the last
# line fails). A line holds commands separated by ";":
#   edit <file>     append a line to <file> (relative to the working directory; folders are created)
#   write <file>|<text>  replace <file> with <text> (what Qwen's shell could do to any file it can reach)
#   sleep <s>       sleep (a test uses it to run into the round's time cap)
#   say429          print a rate-limit message (an error line on stdout)
#   say <text>      print <text> on stdout; sayerr <text>: on stderr
#   report <text>   the round ends with this final assistant message (saved at once: a call killed later in the
#                   same line leaves it behind, as the real reader would find a killed call's last text)
#   noreport        the round ends without one (the default)
#   exit <n>        end the call now with exit status n
#   guard <n>       the data guard withheld n tool outputs in this round (fake_ocstats reports it)
#   outside <n>     n tool calls asked to touch an outside path (fake_ocstats reports it)
#   nostats         fake_ocstats finds no session for this call
#   dbsession <id>  fake_ocstats reports <id> as the round's session (what the database would hold)
# Files written next to the scenario: <scenario>.n (call counter), <scenario>.calls (one line per call: number,
# session, message length), <scenario>.msg<n> (the message), <scenario>.args<n> (the other arguments, one per
# line), <scenario>.probe<n> (key<TAB>value lines: ONLY the named
# variables below, never the whole environment), <scenario>.last (what fake_ocstats reads).

args <- commandArgs(trailingOnly = TRUE)
scen <- Sys.getenv("RELAY_FAKE_OC_SCENARIO")
if (!nzchar(scen) || !file.exists(scen)) { cat("fake_opencode: RELAY_FAKE_OC_SCENARIO is not a file\n"); quit(status = 3) }

n_file <- paste0(scen, ".n")
n <- if (file.exists(n_file)) as.integer(readLines(n_file, warn = FALSE)[1]) + 1L else 1L
writeLines(as.character(n), n_file)

lines <- readLines(scen, warn = FALSE)
if (n > length(lines)) { cat("fake_opencode: scenario has no line for call", n, "\n"); quit(status = 3) }

s <- match("-s", args)
session <- if (!is.na(s)) args[s + 1L] else paste0("ses_fake_", n)
message_text <- args[length(args)]

# What the harness set up for the child: only these variables, as "<unset>" when absent. RELAY_PROBE_API_KEY and
# OPENCODE_CONFIG_CONTENT are names a test plants in the parent to see that they do not reach the child.
named <- c("TEMP", "TMP", "R_LIBS", "OPENCODE_CONFIG", "RELAY_TEST", "CLAUDECODE", "HOME", "USERPROFILE",
           "OPENCODE_DISABLE_PROJECT_CONFIG", "OPENCODE_CONFIG_CONTENT", "RELAY_PROBE_API_KEY",
           "RENV_ACTIVATE_PROJECT", "RENV_CONFIG_USER_PROFILE")
probe <- c(cwd = getwd(), vapply(named, function(v) Sys.getenv(v, unset = "<unset>"), ""))
writeLines(paste(names(probe), probe, sep = "\t"), paste0(scen, ".probe", n))
cat(n, session, nchar(message_text), sep = "\t", file = paste0(scen, ".calls"), append = TRUE)
cat("\n", file = paste0(scen, ".calls"), append = TRUE)
writeBin(charToRaw(message_text), paste0(scen, ".msg", n))
writeBin(charToRaw(paste(args[-length(args)], collapse = "\n")), paste0(scen, ".args", n))   # every argument but the message

state <- list(session = session, report = "", guard = "0", outside = "0", nostats = "0")
save_state <- function() {
  out <- c(session = state$session, guard = state$guard, outside = state$outside, nostats = state$nostats,
           report = gsub("\n", "\\n", state$report, fixed = TRUE))
  writeLines(paste(names(out), out, sep = "\t"), paste0(scen, ".last"))
}
save_state()   # a call that is killed by the time cap leaves no report

for (cmd in trimws(strsplit(lines[n], ";", fixed = TRUE)[[1]])) {
  verb <- sub("[[:space:]].*$", "", cmd)
  rest <- trimws(sub("^[^[:space:]]+", "", cmd))
  switch(verb,
    edit = {
      dir.create(dirname(rest), recursive = TRUE, showWarnings = FALSE)
      cat("edit by call", n, "\n", file = rest, append = TRUE)
    },
    write = {
      fw <- strsplit(rest, "|", fixed = TRUE)[[1]]
      writeLines(paste(fw[-1], collapse = "|"), fw[1])
    },
    sleep = Sys.sleep(as.numeric(rest)),
    say429 = cat("Error: 429 Too Many Requests (rate limit exceeded)\n"),
    say = cat(rest, "\n", sep = ""),
    sayerr = cat(rest, "\n", sep = "", file = stderr()),
    report = { state$report <- rest; cat("assistant:", rest, "\n") },
    noreport = NULL,
    exit = quit(status = as.integer(rest)),
    guard = state$guard <- rest,
    outside = state$outside <- rest,
    nostats = state$nostats <- "1",
    dbsession = state$session <- rest,
    stop("fake_opencode: unknown command: ", cmd)
  )
  save_state()
}
quit(status = 0)
