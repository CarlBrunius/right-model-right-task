# One Qwen round: `opencode run` in the run's workspace with the relay's own opencode config and a contained
# environment (TEMP/TMP/R_LIBS in the run folder, HOME = USERPROFILE, no Claude or credential variables: child_env()),
# the prompt preamble, the machine-wide start stagger, the caps, continuations and 429 back-off (spec 6.8), and the
# per-round stats read by oc_stats.mjs. Checks and the one free retry are the driver's (Task 11), not done here.
# Every process start goes through run_prog().

QWEN_MODEL <- "scilifelab/Qwen/Qwen3.8-27B"

# Round caps in minutes (plan, "Values the builder fixes"); each continuation or back-off retry gets 60.
QWEN_CAPS_MIN <- c(plan = 60, implement = 120, fix = 60, revise = 60, retry = 45)
QWEN_CONTINUE_CAP_MIN <- 60
QWEN_MAX_CONTINUATIONS <- 2L
QWEN_BACKOFF_S <- c(60, 120, 240)
# A rate limit: the pattern on any stderr line, or on a stdout line that also looks like an error or HTTP status
# (Qwen's own stdout holds line numbers and test output; "line 429 of x.R" is not a rate limit).
QWEN_RATE_LIMIT_PATTERN <- "\\b429\\b|rate.?limit|too many requests"
QWEN_RATE_LIMIT_STDOUT_CONTEXT <- "error|status|http"
QWEN_STAGGER_S <- 20
# An opencode session id as it may be passed to `-s` (the caller's, and one read from opencode's db).
OC_SESSION_PATTERN <- "^[A-Za-z0-9][A-Za-z0-9_]*$"

# A prompt goes inline up to this many characters AND while its escaped command line (plus the other arguments and
# the program path, QWEN_CMDLINE_OVERHEAD) stays under Windows' 32,767-character limit with room to spare.
QWEN_INLINE_LIMIT <- 24000L
QWEN_CMDLINE_LIMIT <- 30000L
QWEN_CMDLINE_OVERHEAD <- 1000L

# --- test overrides -------------------------------------------------------------------------------------------------

# A numeric override of a harness constant (RELAY_STAGGER_S, RELAY_STAGGER_STALE_S, RELAY_BACKOFF_SCALE,
# RELAY_QWEN_CAP_S). Honoured in test mode only: set outside it, it is an error (a stray variable must not silently
# weaken the rate-limit protection or the caps).
test_override <- function(var, default) {
  v <- Sys.getenv(var)
  if (!nzchar(v)) return(default)
  if (!in_test_mode()) stop(var, " is set outside test mode (neither RELAY_TEST=1 nor TESTTHAT=true); unset it", call. = FALSE)
  x <- suppressWarnings(as.numeric(v))
  if (is.na(x) || x < 0) stop(var, " must be a non-negative number, got: ", v, call. = FALSE)
  x
}

# The time cap of one opencode call in seconds: the kind's cap for the round's first call, 60 minutes for a
# continuation or back-off retry. RELAY_QWEN_CAP_S replaces both (tests).
qwen_cap_seconds <- function(kind, continuation) {
  test_override("RELAY_QWEN_CAP_S", (if (continuation) QWEN_CONTINUE_CAP_MIN else QWEN_CAPS_MIN[[kind]]) * 60)
}

# --- prompts ----------------------------------------------------------------------------------------------------------

# relay/prompts/<name>.md with each {KEY} replaced by values[[KEY]] (lines joined by "\n").
qwen_template <- function(name, values = list()) {
  x <- paste(read_text_lines(file.path(relay_root(), "relay", "prompts", paste0(name, ".md"), fsep = "\\")), collapse = "\n")
  for (k in names(values)) x <- gsub(paste0("{", k, "}"), values[[k]], x, fixed = TRUE)
  x
}

# The preamble (rules for Qwen, spec 6.10) with {WS} and {TMP} filled in, followed by `body`.
qwen_prompt <- function(run_id, body) {
  p <- run_paths(run_id)
  paste0(qwen_template("preamble", list(WS = p$ws, TMP = p$tmp)), "\n", paste(body, collapse = "\n"))
}

# Windows command-line quoting of one argument (CommandLineToArgvW rules): backslashes before a quote are doubled,
# the quote is escaped, trailing backslashes are doubled, the whole is wrapped in quotes.
win_quote_arg <- function(x) {
  x <- gsub('(\\\\*)"', '\\1\\1\\\\"', x)
  x <- sub("(\\\\+)$", "\\1\\1", x)
  paste0('"', x, '"')
}

# Length in UTF-16 code units (what the command-line limit counts).
utf16_units <- function(x) { cp <- utf8ToInt(enc2utf8(x)); length(cp) + sum(cp > 0xFFFF) }

# The one inline-or-file rule (ruling T7.4), reused by every call that passes a long prompt as an argument.
# Returns list(arg, file): `arg` is the prompt itself when it is at most 24,000 characters, its escaped command line
# stays under 30,000, and it does not start with "-" (it would read as an option); otherwise the prompt is written to
# <dir>\<file_name> (PROMPT.md unless the caller names another plain file name) and `arg` is a message that names
# that file (label says which round or call it belongs to).
prompt_or_file <- function(prompt, dir, label, file_name = "PROMPT.md") {
  if (!is.character(prompt) || length(prompt) != 1L || is.na(prompt) || !nzchar(prompt)) stop("prompt must be one non-empty string", call. = FALSE)
  if (!is.character(file_name) || length(file_name) != 1L || !grepl("^[A-Za-z0-9][A-Za-z0-9_.-]*$", file_name)) {
    stop("file_name must be a plain file name", call. = FALSE)
  }
  inline <- nchar(prompt, type = "chars") <= QWEN_INLINE_LIMIT &&
    utf16_units(win_quote_arg(prompt)) + QWEN_CMDLINE_OVERHEAD < QWEN_CMDLINE_LIMIT &&
    !startsWith(prompt, "-")
  if (inline) return(list(arg = prompt, file = NULL))
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  file <- file.path(dir, file_name, fsep = "\\")
  write_lf(prompt, file)
  list(arg = paste0("Your complete instructions for this round (", label, ") are in the file ", file,
                    ". Read that whole file first, then follow it exactly."),
       file = file)
}

# The pattern oc_stats counts as "outside": the source repo's path (any mix of / and \ between its parts, as it
# appears in opencode's JSON), not followed by a character that could continue the folder name (so ...\proj is not
# ...\proj2, while `cd ...\proj && x` and `setwd('.../proj')` still count), and the guard folder.
qwen_outside_regex <- function(repo) {
  parts <- strsplit(repo, "[\\\\/]+")[[1]]
  parts <- parts[nzchar(parts)]
  esc <- gsub("([\\]\\[{}()+*^$|\\\\?.-])", "\\\\\\1", parts, perl = TRUE)
  paste(c(paste0(paste(esc, collapse = "[\\\\/]+"), "(?![A-Za-z0-9_.-])"), "llm-relay[\\\\/]+guard"), collapse = "|")
}

# --- the start stagger -------------------------------------------------------------------------------------------------

# Block until QWEN_STAGGER_S (20 s) have passed since the last Qwen start on this machine (OpenLLM allows 60 requests
# a minute per user; several runs share the key), then record this start. STATE\qwen_last_start holds the last start
# (epoch seconds); STATE\qwen_stagger.lock (a directory: creating it is the claim) is held while waiting and writing,
# so concurrent drivers start one gap apart. A lock older than RELAY_STAGGER_STALE_S (default: the gap + 60 s; a
# holder only ever waits out one gap) belongs to a dead process: it is renamed away, then removed. The holder's
# token is in the lock; a holder removes the lock only while its own token is still there (a stalled holder whose
# lock was taken over must not remove the new holder's). The wait is at most one gap, also when the recorded last
# start lies in the future (clock stepped back, file edited). Returns the seconds waited, invisibly.
qwen_stagger <- function() {
  gap <- test_override("RELAY_STAGGER_S", QWEN_STAGGER_S)
  stale_after <- test_override("RELAY_STAGGER_STALE_S", gap + 60)
  root <- state_root()
  dir.create(root, recursive = TRUE, showWarnings = FALSE)
  lock <- file.path(root, "qwen_stagger.lock", fsep = "\\")
  last <- file.path(root, "qwen_last_start", fsep = "\\")
  t0 <- proc.time()[["elapsed"]]
  token <- NULL
  repeat {
    token <- take_stagger_lock(lock)
    if (!is.null(token)) break
    if (!dir.exists(lock)) stop("cannot create the stagger lock ", lock, call. = FALSE)
    age <- as.numeric(difftime(Sys.time(), file.mtime(lock), units = "secs"))
    if (!is.na(age) && age > stale_after) {
      # Rename first (only one process can win), then look again: if what was renamed is a lock another process
      # created in the meantime, put it back.
      gone <- paste0(lock, ".stale-", Sys.getpid())
      if (isTRUE(file.rename(lock, gone))) {
        age2 <- as.numeric(difftime(Sys.time(), file.mtime(gone), units = "secs"))
        if (!is.na(age2) && age2 <= stale_after && isTRUE(file.rename(gone, lock))) next
        unlink(gone, recursive = TRUE)
      }
      next
    }
    Sys.sleep(0.2)
  }
  on.exit(release_stagger_lock(lock, token), add = TRUE)
  prev <- if (file.exists(last)) suppressWarnings(as.numeric(read_text_lines(last)[1])) else NA_real_
  if (!is.na(prev)) {
    wait <- min(gap - (as.numeric(Sys.time()) - prev), gap)
    if (wait > 0) Sys.sleep(wait)
  }
  write_lf(format(as.numeric(Sys.time()), nsmall = 3, digits = 15), last)
  invisible(proc.time()[["elapsed"]] - t0)
}

# Claim the stagger lock: create the directory (only one process can) and write this holder's token into it.
# Returns the token, or NULL when the lock is held. The token (process id, time, a tempfile name) does not use R's
# random number generator.
take_stagger_lock <- function(lock) {
  if (!dir.create(lock, showWarnings = FALSE)) return(NULL)
  token <- paste(Sys.getpid(), format(as.numeric(Sys.time()), nsmall = 6, digits = 17), basename(tempfile("")), sep = "-")
  write_lf(token, file.path(lock, "owner", fsep = "\\"))
  token
}

# Remove the stagger lock only when it still holds `token`.
release_stagger_lock <- function(lock, token) {
  held <- tryCatch(read_text_lines(file.path(lock, "owner", fsep = "\\"))[1], error = function(e) NA_character_)
  if (identical(held, token)) unlink(lock, recursive = TRUE)
  invisible(NULL)
}

# --- stats ------------------------------------------------------------------------------------------------------------

STATS_COLUMNS <- c("session", "turns", "input", "output", "reasoning", "cache_read", "finish", "outside", "guard_blocks")

# The nine tab-separated columns oc_stats prints, as a list; "?" is NA and `ok` is FALSE (the round's usage is
# unknown). A row that is not nine columns is not ok either, nor is a session id that does not match
# OC_SESSION_PATTERN (it would become a `-s` argument): its session is NA.
parse_stats_row <- function(text) {
  lines <- sub("\r+$", "", strsplit(paste(text, collapse = "\n"), "\n", fixed = TRUE)[[1]])
  lines <- lines[nzchar(trimws(lines))]
  unknown <- stats::setNames(c(list(NA_character_), rep(list(NA_real_), 5L), list("no_stats"), rep(list(NA_real_), 2L), list(FALSE)),
                             c(STATS_COLUMNS, "ok"))
  if (!length(lines)) return(unknown)
  f <- strsplit(lines[length(lines)], "\t", fixed = TRUE)[[1]]
  if (length(f) != length(STATS_COLUMNS)) return(unknown)
  num <- function(x) if (identical(x, "?")) NA_real_ else suppressWarnings(as.numeric(x))
  s <- list(session = if (grepl(OC_SESSION_PATTERN, f[1])) f[1] else NA_character_, turns = num(f[2]), input = num(f[3]),
            output = num(f[4]), reasoning = num(f[5]), cache_read = num(f[6]), finish = f[7], outside = num(f[8]),
            guard_blocks = num(f[9]))
  s$ok <- !is.na(s$session) && !anyNA(unlist(s[c("turns", "input", "output", "reasoning", "cache_read", "outside", "guard_blocks")]))
  s
}

# Read one attempt's usage: node oc_stats.mjs <ws> <t0_ms> <report_out> <outside_regex> [session]. A reader that
# fails or prints something else gives an unknown (not ok) row, logged, never zeros. `outside_regex` is built once
# per round (qwen_round), so a brief rewritten mid-round cannot change it.
read_round_stats <- function(run_id, attempt_label, t0_ms, report_file, session, outside_regex) {
  p <- run_paths(run_id)
  r <- run_prog("ocstats", c(p$ws, format(t0_ms, scientific = FALSE), report_file, outside_regex, if (!is.null(session)) session),
                wd = p$logs, env = child_env(), timeout = 120)
  s <- if (identical(r$status, 0L) && !r$timed_out) parse_stats_row(r$stdout) else parse_stats_row("")
  if (!s$ok) {
    log_event(run_id, paste0("oc_stats gave no usable row for ", attempt_label, " (status ", format(r$status),
                             if (r$timed_out) ", timed out", ")"))
  }
  s
}

# --- what changed in the round ---------------------------------------------------------------------------------------

# A fingerprint of what the round could change. Code rounds (implement, fix): the workspace's diff against
# base plus the content of its untracked, not-ignored files. Plan rounds (plan, revise): .relay\PLAN.md, the plan's
# draft (the plan stage writes no code). A retry serves either stage (ruling I-2): both, so it counts as changed when
# either changed. An unchanged fingerprint is an "empty diff" (ruling T7.5).
round_fingerprint <- function(run_id, kind) {
  p <- run_paths(run_id)
  plan_fp <- file_fp(file.path(p$ws, ".relay", "PLAN.md"))
  if (kind %in% c("plan", "revise")) return(plan_fp)
  d <- git_raw(p$ws, c("diff", "--binary", "--no-ext-diff", "--no-renames", "--ignore-submodules=dirty", base_sha(run_id), "--"), ws = TRUE)
  st <- git_z(p$ws, c("status", "--porcelain", "-z", "--untracked-files=all", "--no-renames", "--ignore-submodules=dirty"), ws = TRUE)
  untracked <- sort(substring(st[startsWith(st, "?? ")], 4L), method = "radix")
  sums <- if (length(untracked)) unname(tools::md5sum(file.path(p$ws, untracked))) else character()
  code_fp <- md5_of_text(paste(c(md5_of_raw(d), untracked, ifelse(is.na(sums), "dir", sums)), collapse = "\n"))
  if (identical(kind, "retry")) paste(code_fp, plan_fp) else code_fp
}

# --- the round --------------------------------------------------------------------------------------------------------

# Does the final message in `report_file` hold a `## Questions for review` heading (Qwen's way to stop and ask, preamble.md
# and fix.md)? FALSE for a missing file.
report_asks <- function(report_file) {
  any(grepl("^\\s*##\\s+Questions for review\\s*:?\\s*$", read_lines_lenient(report_file), ignore.case = TRUE))
}

# Did opencode report a rate limit? QWEN_RATE_LIMIT_PATTERN on any stderr line, or on a stdout line that also
# matches QWEN_RATE_LIMIT_STDOUT_CONTEXT (case-insensitive both; M-9).
rate_limit_seen <- function(out_file, err_file) {
  hit <- function(x, pattern) grepl(pattern, x, ignore.case = TRUE, perl = TRUE)
  out <- read_lines_lenient(out_file); err <- read_lines_lenient(err_file)
  any(hit(err, QWEN_RATE_LIMIT_PATTERN)) || any(hit(out, QWEN_RATE_LIMIT_PATTERN) & hit(out, QWEN_RATE_LIMIT_STDOUT_CONTEXT))
}

# Run one Qwen round and return list(session, rc, timed_out, seconds, report_file, stats, continuations,
# rate_limited, no_report, empty_diff, incomplete):
#   session        the opencode session id (NA when the stats reader could not find it)
#   rc, timed_out  of the last opencode call
#   seconds        wall time of the whole round (stagger, back-off waits and every call)
#   report_file    the last call's final assistant message (logs\<label>[.<n>].report.md; empty when none)
#   stats          usage summed over the calls of the round (session, turns, input, output, reasoning, cache_read,
#                  finish of the last call, outside, guard_blocks, ok); NA in a column whose reader failed (ok FALSE)
#   continuations  continuations used (0-2); a 429 back-off retry is not one
#   rate_limited   the 429 back-off (60, 120, 240 s) is used up
#   no_report      the round ended without a final message; empty_diff: without a change (see round_fingerprint)
#   incomplete     the round did not end complete (timed out, no report, a non-zero exit, empty diff, or
#                  rate-limited): the driver makes it a harness stop (spec 6.4 step 5, ruling T7.5)
# Rules: a call that matches 429/rate limit (rate_limit_seen) and brought no report is retried after 60/120/240 s in
# the same session (the original prompt when no session exists yet). A call is complete only when it exited 0 within
# its cap with a final message and the round changed something, or (`questions_complete`, by default the code rounds
# implement and fix) its final message holds a `## Questions for review` heading: Qwen stopped to ask, as its rules say,
# and the question goes to review unchanged (runs.tsv outcome `questions`; final review, Opus I5). Otherwise it is
# continued in the same session with
# continue.md, at most twice (a non-zero exit counts as no report, M-3); with no session id it cannot be continued.
# Every call runs with the relay's opencode config and OPENCODE_DISABLE_PROJECT_CONFIG=1, so no opencode.json(c)
# or .opencode\ in ws (from the source repo, or written by Qwen) changes what opencode runs with (ruling I-1).
# One runs.tsv row per call (role qwen, counted no), written also when the stats read or the change check errors
# (outcome "error"; the error then stops the round). `kind` is plan, implement, fix, revise or retry.
qwen_round <- function(run_id, label, kind, prompt, session = NULL, questions_complete = kind %in% c("implement", "fix")) {
  if (!is.character(kind) || length(kind) != 1L || !kind %in% names(QWEN_CAPS_MIN)) {
    stop("kind must be one of ", paste(names(QWEN_CAPS_MIN), collapse = ", "), call. = FALSE)
  }
  if (!is.character(label) || length(label) != 1L || !grepl("^[A-Za-z0-9][A-Za-z0-9_-]*$", label)) {
    stop("label must be a plain name (letters, digits, '_' and '-'); got: ", paste(format(label), collapse = " "), call. = FALSE)
  }
  if (!is.null(session) && (!is.character(session) || length(session) != 1L || !grepl(OC_SESSION_PATTERN, session))) {
    stop("session must be an opencode session id or NULL", call. = FALSE)
  }
  p <- run_paths(run_id)
  if (!dir.exists(p$ws)) stop("no workspace for run ", run_id, ": ", p$ws, call. = FALSE)
  dir.create(p$logs, showWarnings = FALSE)
  # RENV_ACTIVATE_PROJECT / RENV_CONFIG_USER_PROFILE (pre-hackathon fix, 2026-11-30): an Rscript Qwen runs in ws must not
  # start renv from the project's .Rprofile, which installs renv's own library into ws\renv\library (75 stray files in
  # run oa-t5b); Qwen's R uses the run's R_LIBS, as the relay's test commands do.
  env <- child_env(run_id, c(OPENCODE_CONFIG = file.path(relay_root(), "relay", "config", "oc_relay.json", fsep = "\\"),
                             OPENCODE_DISABLE_PROJECT_CONFIG = "1",
                             RENV_ACTIVATE_PROJECT = "FALSE", RENV_CONFIG_USER_PROFILE = "FALSE"))
  continue_text <- qwen_template("continue")
  scale <- test_override("RELAY_BACKOFF_SCALE", 1)
  # Built once from the brief as the round starts (M-4): Qwen's shell could rewrite brief.md during the round.
  outside_regex <- qwen_outside_regex(read_brief(p$brief)$fields$repo)

  t_round <- proc.time()[["elapsed"]]
  fp0 <- round_fingerprint(run_id, kind)
  session_now <- session
  to_send <- prompt
  attempts <- list(); n <- 0L; continuations <- 0L; backoffs <- 0L
  rate_limited <- FALSE; no_report <- FALSE; empty_diff <- FALSE; complete <- FALSE
  last <- NULL

  repeat {
    n <- n + 1L
    alabel <- if (n == 1L) label else paste0(label, ".", n)
    sent <- prompt_or_file(to_send, file.path(p$ws, ".relay"), alabel)
    # A round whose prompt goes inline removes an earlier round's PROMPT.md (stale instructions, M-10); the round's
    # own continuations (inline continue.md) keep the file their round pointed at.
    if (n == 1L && is.null(sent$file)) unlink(file.path(p$ws, ".relay", "PROMPT.md"))
    write_lf(to_send, file.path(p$logs, paste0(alabel, ".prompt.md")))
    report_file <- file.path(p$logs, paste0(alabel, ".report.md"), fsep = "\\")
    out_file <- file.path(p$logs, paste0(alabel, ".out"), fsep = "\\")
    err_file <- file.path(p$logs, paste0(alabel, ".err"), fsep = "\\")

    waited <- qwen_stagger()
    t0_ms <- floor(as.numeric(Sys.time()) * 1000)
    # --standalone: opencode 2 attached to its background service ignores OPENCODE_CONFIG (the relay's config).
    r <- run_prog("opencode", c("run", "--standalone", "--auto", "--model", QWEN_MODEL, if (!is.null(session_now)) c("-s", session_now), sent$arg),
                  wd = p$ws, env = env, timeout = qwen_cap_seconds(kind, n > 1L), stdout = out_file, stderr = err_file)
    s <- tryCatch(read_round_stats(run_id, alabel, t0_ms, report_file, session_now, outside_regex), error = function(e) e)
    failure <- if (inherits(s, "error")) s else NULL
    if (!is.null(failure)) s <- parse_stats_row("")
    if (!is.na(s$session)) session_now <- s$session

    has_report <- file.exists(report_file) && nzchar(trimws(paste(read_lines_lenient(report_file), collapse = "")))
    exit_failed <- !r$timed_out && !identical(r$status, 0L)      # rc != 0: treated like no report (M-3)
    reported <- has_report && !exit_failed
    limited <- is.null(failure) && !reported && rate_limit_seen(out_file, err_file)
    fp <- if (limited || !is.null(failure)) NULL else tryCatch(round_fingerprint(run_id, kind), error = function(e) e)
    if (inherits(fp, "error")) failure <- fp
    changed <- is.null(failure) && !is.null(fp) && !identical(fp, fp0)
    asked <- isTRUE(questions_complete) && has_report && report_asks(report_file)
    outcome <- if (!is.null(failure)) "error" else if (limited) "rate_limit" else if (r$timed_out) "timeout" else
      if (exit_failed) "failed" else if (!has_report) "no_report" else if (!changed && asked) "questions" else
      if (!changed) "empty_diff" else "ok"

    log_row(run_id, list(
      run_id = run_id, step = kind, label = alabel, attempt = n, role = "qwen", model = QWEN_MODEL, session = s$session, rc = r$status,
      seconds = round(r$seconds, 1), queue_wait_s = round(waited, 1), input = s$input, cache_read = s$cache_read,
      output = s$output, reasoning = s$reasoning, turns = s$turns, outcome = outcome, counted = "no",
      note = paste0("finish=", s$finish, " outside=", format(s$outside), " guard_blocks=", format(s$guard_blocks))))
    attempts[[n]] <- list(rc = r$status, timed_out = r$timed_out, stats = s, report_file = report_file)
    if (!is.null(failure)) stop(failure)

    if (limited) {
      if (backoffs >= length(QWEN_BACKOFF_S)) { rate_limited <- TRUE; no_report <- TRUE; break }
      backoffs <- backoffs + 1L
      Sys.sleep(QWEN_BACKOFF_S[backoffs] * scale)
      to_send <- if (is.null(session_now)) prompt else continue_text
      next
    }
    no_report <- !reported || r$timed_out
    empty_diff <- !changed
    if (!r$timed_out && reported && (changed || asked)) { complete <- TRUE; break }
    if (continuations >= QWEN_MAX_CONTINUATIONS || is.null(session_now)) break
    continuations <- continuations + 1L
    to_send <- continue_text
  }

  last <- attempts[[n]]
  num <- function(col) { v <- vapply(attempts, function(a) a$stats[[col]], numeric(1)); if (anyNA(v)) NA_real_ else sum(v) }
  stats <- list(session = session_now, turns = num("turns"), input = num("input"), output = num("output"),
                reasoning = num("reasoning"), cache_read = num("cache_read"), finish = last$stats$finish,
                outside = num("outside"), guard_blocks = num("guard_blocks"),
                ok = all(vapply(attempts, function(a) a$stats$ok, logical(1))))
  list(session = if (is.null(session_now)) NA_character_ else session_now, rc = last$rc, timed_out = last$timed_out,
       seconds = proc.time()[["elapsed"]] - t_round, report_file = last$report_file, stats = stats,
       continuations = continuations, rate_limited = rate_limited, no_report = no_report, empty_diff = empty_diff,
       incomplete = !complete)
}
