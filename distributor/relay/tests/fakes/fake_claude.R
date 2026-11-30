# Fake `claude -p`, started through RELAY_FAKE_CLAUDE (never the real claude). It writes stream-json lines shaped like
# the real CLI's (system/init, assistant, user tool_result, result) on stdout. Base R only: the fake runs with the
# child environment, which has no relay library.
#
# RELAY_FAKE_CLAUDE_SCENARIO names a scenario file: one line per call (the nth call reads line n; a call past the last
# line fails). A line holds commands separated by ";":
#   ok <text-file>   the call ends with a success result whose text is the content of <text-file>
#   error            the call ends with an error result (is_error true, subtype error_during_execution)
#   noresult         the call ends without a result line
#   sleep <s>        sleep (a test uses it to hold a call open)
#   hook             a tool_result with a broken hook's refusal (`hook error`, not the egress guard)
#   guard            a tool_result with the egress guard's own refusal
#   exit <n>         end the call now with exit status n
#   edit <file>      append a line to <file>, relative to the working folder (what a takeover's Edit tool does)
# Files written next to the scenario: <scenario>.n (call counter), <scenario>.args<n> (every argument, one per line,
# with backslash, CR and LF escaped as \\, \r, \n), <scenario>.probe<n> (key<TAB>value lines: the working folder and
# ONLY the named variables below, never the whole environment), <scenario>.t<n> (start and end time, epoch seconds).

args <- commandArgs(trailingOnly = TRUE)
scen <- Sys.getenv("RELAY_FAKE_CLAUDE_SCENARIO")
if (!nzchar(scen) || !file.exists(scen)) { cat("fake_claude: RELAY_FAKE_CLAUDE_SCENARIO is not a file\n", file = stderr()); quit(status = 3) }

t_start <- as.numeric(Sys.time())
n_file <- paste0(scen, ".n")
n <- if (file.exists(n_file)) as.integer(readLines(n_file, warn = FALSE)[1]) + 1L else 1L
writeLines(as.character(n), n_file)
lines <- readLines(scen, warn = FALSE)
if (n > length(lines)) { cat("fake_claude: scenario has no line for call", n, "\n", file = stderr()); quit(status = 3) }

esc_arg <- function(x) gsub("\n", "\\n", gsub("\r", "\\r", gsub("\\", "\\\\", x, fixed = TRUE), fixed = TRUE), fixed = TRUE)
writeBin(charToRaw(paste(esc_arg(args), collapse = "\n")), paste0(scen, ".args", n))

named <- c("CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_GIT_BASH_PATH", "TEMP", "TMP", "R_LIBS", "HOME",
           "RELAY_TEST")
probe <- c(cwd = getwd(), vapply(named, function(v) Sys.getenv(v, unset = "<unset>"), ""))
writeLines(paste(names(probe), probe, sep = "\t"), paste0(scen, ".probe", n))

# JSON string escaping (base R).
js <- function(x) {
  x <- gsub("\\", "\\\\", x, fixed = TRUE)
  x <- gsub("\"", "\\\"", x, fixed = TRUE)
  x <- gsub("\n", "\\n", x, fixed = TRUE)
  x <- gsub("\r", "\\r", x, fixed = TRUE)
  x <- gsub("\t", "\\t", x, fixed = TRUE)
  paste0("\"", x, "\"")
}
r <- match("--resume", args)
session <- if (!is.na(r)) args[r + 1L] else paste0("fake-session-", n)
m <- match("--model", args)
model <- if (!is.na(m)) paste0("claude-", args[m + 1L], "-fake") else "claude-fake"
emit <- function(...) { cat(paste0(...), "\n", sep = ""); flush(stdout()) }   # a call killed later keeps what it wrote
usage <- "{\"input_tokens\":12,\"cache_creation_input_tokens\":34102,\"cache_read_input_tokens\":500,\"output_tokens\":40}"

emit("{\"type\":\"system\",\"subtype\":\"hook_started\",\"session_id\":", js(session), "}")
emit("{\"type\":\"system\",\"subtype\":\"init\",\"cwd\":", js(getwd()), ",\"session_id\":", js(session),
     ",\"model\":", js(model), ",\"tools\":[\"Read\",\"Grep\",\"Glob\"]}")
tool_result <- function(text) {
  emit("{\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":[{\"type\":\"tool_result\",\"content\":", js(text),
       ",\"is_error\":true,\"tool_use_id\":\"toolu_fake\"}]},\"session_id\":", js(session), "}")
}
finish <- function() writeLines(format(c(t_start, as.numeric(Sys.time())), digits = 17), paste0(scen, ".t", n))

for (cmd in trimws(strsplit(lines[n], ";", fixed = TRUE)[[1]])) {
  verb <- sub("[[:space:]].*$", "", cmd)
  rest <- trimws(sub("^[^[:space:]]+", "", cmd))
  switch(verb,
    ok = {
      text <- paste(readLines(rest, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
      emit("{\"type\":\"assistant\",\"message\":{\"role\":\"assistant\",\"content\":[{\"type\":\"text\",\"text\":", js(text),
           "}]},\"session_id\":", js(session), "}")
      emit("{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"num_turns\":3,\"result\":", js(text),
           ",\"session_id\":", js(session), ",\"usage\":", usage, ",\"permission_denials\":[]}")
    },
    error = emit("{\"type\":\"result\",\"subtype\":\"error_during_execution\",\"is_error\":true,\"num_turns\":1,",
                 "\"session_id\":", js(session), ",\"usage\":", usage, "}"),
    noresult = NULL,
    sleep = Sys.sleep(as.numeric(rest)),
    hook = tool_result(paste0("PreToolUse:Read hook error: [\"node\" \"llm-egress-guard.js\"]: failed; blocking because ",
                              "Git Bash wasn't found, so only exit code 0 or 2 counts as this hook's verdict.")),
    guard = tool_result(paste0("PreToolUse:Read hook error: [node llm-egress-guard.js]: BLOCKED by llm-egress-guard ",
                               "[R4/outside-push-dirs]\nC:/x/review/devel/a.R\n\"devel/\" is not in push_dirs (src doc).")),
    exit = { finish(); quit(status = as.integer(rest)) },
    edit = {
      dir.create(dirname(rest), recursive = TRUE, showWarnings = FALSE)
      cat("edit by claude call", n, "\n", file = rest, append = TRUE)
    },
    { cat("fake_claude: unknown command: ", cmd, "\n", sep = "", file = stderr()); quit(status = 4) }
  )
}
finish()
quit(status = 0)
