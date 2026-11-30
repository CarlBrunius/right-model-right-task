# The Claude calls (the relay's network boundary to Anthropic): review calls (Opus, read-only, in the packet folder
# with the review tree added and deny rules for the tree's entries outside push_dirs) and takeover calls (Sonnet,
# the verified allow and deny lists), the machine-wide lock that keeps every claude call on this machine serial, the
# re-check of the gated packet inside that lock, and the parser of claude's stream-json output.
# Facts behind the flags: stage2/FACTS.md (fact 3: path form, hook behaviour, no --allowedTools on reviews; fact 7:
# the takeover lists). Every process start goes through run_prog().

CLAUDE_REVIEW_CAP_S <- 30 * 60
CLAUDE_SONNET_CAP_S <- 90 * 60
CLAUDE_LOCK_POLL_S <- 10
# Longest wait for the lock before it is a harness error (the longest cap is a 90 min takeover).
CLAUDE_LOCK_MAX_WAIT_S <- 4 * 3600
# A lock folder without a readable owner file is being created; after this long it is a crashed creation.
CLAUDE_LOCK_UNOWNED_STALE_S <- 60
CLAUDE_REVIEW_TOOLS <- "Read,Grep,Glob"
CLAUDE_SONNET_TOOLS <- "Read,Grep,Glob,Edit,Write,Bash"
# Top-level names the egress guard reads in a governed tree whatever push_dirs says (llm-egress-guard.js R4).
GUARD_EXCEPTIONS <- c(".gitignore", ".gitattributes", "sync.conf", "readme.md", ".claude")
# What the egress guard's own refusals contain (FACTS fact 3); a hook error without it is a broken hook.
GUARD_BLOCK_MARK <- "BLOCKED by llm-egress-guard ["
CLAUDE_SESSION_PATTERN <- "^[A-Za-z0-9][A-Za-z0-9_-]*$"
# Characters a permission rule could read as pattern syntax or as a rule or list boundary; a path holding one is
# refused rather than written into a rule that might not match it literally.
PERM_UNSAFE_CHARS <- "[][{}()*?,\\\\[:cntrl:]]"
# JavaScript's whitespace (String.prototype.trim and \s), so sync.conf reads here as in the guard.
JS_SPACE <- "[\\t\\n\\x{0B}\\f\\r \\x{A0}\\x{1680}\\x{2000}-\\x{200A}\\x{2028}\\x{2029}\\x{202F}\\x{205F}\\x{3000}\\x{FEFF}]"

# --- permission paths and deny rules ----------------------------------------------------------------------------------

# The //c/... form of an absolute Windows path, the form claude's permission rules accept (FACTS fact 3). Separators
# become "/", repeated ones collapse, a trailing one is dropped, the drive letter is lower case. A relative or UNC
# path, a "." or ".." part, or a character from PERM_UNSAFE_CHARS is an error.
perm_path <- function(p) {
  if (!is.character(p) || length(p) != 1L || is.na(p)) stop("perm_path: one path expected", call. = FALSE)
  x <- gsub("/+", "/", gsub("\\", "/", p, fixed = TRUE))
  if (!grepl("^[A-Za-z]:(/|$)", x)) stop("perm_path: not an absolute drive path: ", p, call. = FALSE)
  x <- sub("/+$", "", x)
  if (any(strsplit(x, "/", fixed = TRUE)[[1]] %in% c(".", ".."))) stop("perm_path: a '.' or '..' part in ", p, call. = FALSE)
  rest <- substring(x, 3L)
  if (grepl(PERM_UNSAFE_CHARS, rest)) {
    stop("perm_path: a permission rule cannot hold this path literally (one of [ ] { } ( ) * ? , \\ or a control ",
         "character): ", p, call. = FALSE)
  }
  paste0("//", tolower(substr(x, 1L, 1L)), rest)
}

# push_dirs from sync.conf text, read exactly as llm-egress-guard.js readSyncConf() does: the text split into lines
# on \r?\n only (a lone CR is not a line break), each line trimmed of JavaScript whitespace, '#' only at line start,
# `key = value` split at the first '=', the last push_dirs line wins, the list split on JavaScript whitespace. NULL
# when no line has the key push_dirs (case-sensitive); character(0) when it is empty. `text` is the file's text (one
# string, e.g. `git show <base>:sync.conf` output); a character vector is joined with "\n" first.
parse_push_dirs <- function(text) {
  if (!is.character(text) || anyNA(text)) stop("parse_push_dirs: text must be character", call. = FALSE)
  trim <- function(x) gsub(paste0("(*UTF)^", JS_SPACE, "+|", JS_SPACE, "+$"), "", x, perl = TRUE)
  lines <- strsplit(enc2utf8(paste(text, collapse = "\n")), "\r?\n")[[1]]
  value <- NULL
  for (raw in lines) {
    line <- trim(raw)
    if (!nzchar(line) || startsWith(line, "#")) next
    eq <- regexpr("=", line, fixed = TRUE)
    if (eq < 0) next
    if (identical(trim(substr(line, 1L, eq - 1L)), "push_dirs")) value <- trim(substring(line, eq + 1L))
  }
  if (is.null(value)) return(NULL)
  parts <- strsplit(value, paste0("(*UTF)", JS_SPACE, "+"), perl = TRUE)[[1]]
  parts[nzchar(parts)]
}

# The text of a sync.conf file as the guard reads it (UTF-8, nothing removed: parse_push_dirs() trims a BOM as JS
# trim() does). A NUL byte or invalid UTF-8 is an error (the guard would read something else than R can check).
read_sync_conf <- function(path) {
  n <- file.size(path)
  bytes <- if (is.na(n) || n == 0) raw() else readBin(path, "raw", n)
  if (as.raw(0) %in% bytes) stop("sync.conf contains a NUL byte", call. = FALSE)
  text <- rawToChar(bytes)
  Encoding(text) <- "UTF-8"
  if (!validUTF8(text)) stop("sync.conf is not valid UTF-8", call. = FALSE)
  text
}

# The --disallowedTools rules for a review of `review_dir` (ruling T8.1, FACTS fact 3); a takeover gets the same for
# ws (ruling I4, round 1). `push_dirs` is the state's (read from the
# source repo's sync.conf at base by the driver), never the tree's: NULL means base had no sync.conf, and then the
# tree must have none either and there are no rules. Otherwise the tree's sync.conf must declare the same push_dirs
# (a deleted, widened or otherwise changed one is an error: a harness stop), and every top-level entry of the tree
# that is neither in push_dirs nor in the guard's exception list (both compared case-insensitively, as the guard
# does) gets Read(<tree>/<entry>/**) (a folder) or Read(<tree>/<entry>) (a file), plus Read(<tree>/.git/**) always.
# A top-level link or junction (it resolves outside its own place) is an error, as is an entry name a rule cannot
# hold literally (perm_path).
review_deny_rules <- function(review_dir, push_dirs) {
  if (!is.character(review_dir) || length(review_dir) != 1L || !dir.exists(review_dir)) {
    stop("review_deny_rules: no review folder ", format(review_dir), call. = FALSE)
  }
  conf <- file.path(review_dir, "sync.conf", fsep = "\\")
  if (is.null(push_dirs)) {
    if (file.exists(conf)) stop("the review tree holds a sync.conf but the source had none at base", call. = FALSE)
    return(character())
  }
  if (!is.character(push_dirs) || anyNA(push_dirs)) stop("review_deny_rules: push_dirs must be character", call. = FALSE)
  if (!length(push_dirs)) stop("the source's sync.conf at base declares no push_dirs", call. = FALSE)
  if (!file.exists(conf) || dir.exists(conf)) stop("the review tree's sync.conf is gone (the source had one at base)", call. = FALSE)
  tree_dirs <- parse_push_dirs(read_sync_conf(conf))
  if (is.null(tree_dirs) || !identical(sort(unique(tree_dirs), method = "radix"), sort(unique(push_dirs), method = "radix"))) {
    stop("the review tree's sync.conf declares other push_dirs than the source's at base", call. = FALSE)
  }

  base <- perm_path(review_dir)
  entries <- list.files(review_dir, all.files = TRUE, no.. = TRUE)
  real_root <- tolower(normalizePath(review_dir, winslash = "/"))
  for (e in entries) {
    real <- tolower(normalizePath(file.path(review_dir, e), winslash = "/", mustWork = FALSE))
    # Entry names are Qwen's to choose: no message here names one.
    if (!identical(real, paste0(real_root, "/", tolower(e)))) {
      stop("the review tree holds a link or junction at its top level", call. = FALSE)
    }
  }
  deny <- entries[!tolower(entries) %in% c(tolower(push_dirs), GUARD_EXCEPTIONS) & tolower(entries) != ".git"]
  rules <- vapply(deny, function(e) {
    p <- tryCatch(perm_path(file.path(review_dir, e, fsep = "\\")), error = function(err) {
      stop("a top-level entry of the review tree has a name a permission rule cannot hold literally", call. = FALSE)
    })
    if (dir.exists(file.path(review_dir, e))) paste0("Read(", p, "/**)") else paste0("Read(", p, ")")
  }, "", USE.NAMES = FALSE)
  git_file <- file.path(review_dir, ".git")
  c(rules, paste0("Read(", base, "/.git/**)"),
    if (file.exists(git_file) && !dir.exists(git_file)) paste0("Read(", base, "/.git)"))
}

# --- the takeover lists (FACTS fact 7, ruling T8.4) -------------------------------------------------------------------

# SONNET_ALLOWED with <ws> filled in. No bare Read, Grep or Glob: reads in the working folder need no rule, and a bare
# rule would open the whole disk.
sonnet_allowed <- function(ws) {
  w <- perm_path(ws)
  c(paste0("Edit(", w, "/**)"), paste0("Write(", w, "/**)"), "Bash(Rscript:*)", "Bash(git:*)")
}

# SONNET_DISALLOWED: every shell rule (Bash or PowerShell, bare or with a pattern) in permissions.allow of the user
# settings (<RELAY_CLAUDE_DIR>/settings.json, default USERPROFILE\.claude), read now. A missing file has none; a file
# that cannot be read as JSON is an error (its allow rules are unknown).
sonnet_disallowed <- function() {
  allow <- user_allow_rules()
  allow[grepl("^(Bash|PowerShell)(\\(.*\\))?$", allow)]
}

# The user settings (<claude_dir()>/settings.json) as a parsed list, or NULL when the file does not exist. A file that
# cannot be read as JSON is an error (its rules are unknown). Error messages never quote the file's content.
user_settings <- function() {
  f <- file.path(claude_dir(), "settings.json", fsep = "\\")
  if (!file.exists(f)) return(NULL)
  s <- tryCatch(jsonlite::fromJSON(paste(read_text_lines(f), collapse = "\n"), simplifyVector = FALSE), error = function(e) NULL)
  if (!is.list(s)) stop("cannot read the user settings.json (", f, ") as a JSON object", call. = FALSE)
  if (!is.null(s$permissions) && !is.list(s$permissions)) stop("permissions in ", f, " is not an object", call. = FALSE)
  s
}

# permissions.allow of the user settings as a character vector (character(0) when absent).
user_allow_rules <- function() {
  allow <- user_settings()$permissions$allow
  if (is.null(allow)) return(character())
  if (!is.list(allow) || !all(vapply(allow, function(x) is.character(x) && length(x) == 1L && !is.na(x), NA))) {
    stop("permissions.allow in the user settings.json is not a list of strings", call. = FALSE)
  }
  unlist(allow)
}

# Refuse a call (ruling M3, round 1) when the user settings could open reads or writes outside the working folders:
# a Read, Grep, Glob, Edit or Write allow rule that is bare (the whole disk) or whose pattern is anchored elsewhere
# (`//`, `~/`, a leading `/` or `\`, a drive letter) or holds `..`, or a non-empty permissions.additionalDirectories.
# Whether Claude Code trims a rule or reads its tool name in any case is not known here, so the check takes the cautious
# reading of both (Task 8 round 1, N2): rules and patterns are trimmed and tool names compared case-insensitively.
# Messages name only the tool, never the rule's pattern.
check_user_settings <- function() {
  s <- user_settings()
  extra <- s$permissions$additionalDirectories
  if (length(extra)) stop("the user settings.json lists permissions.additionalDirectories; refusing the claude call", call. = FALSE)
  allow <- trimws(user_allow_rules())
  tool <- trimws(sub("\\(.*$", "", allow))
  file_tool <- tolower(tool) %in% c("read", "grep", "glob", "edit", "write")
  pattern <- ifelse(grepl("^[A-Za-z]+\\s*\\(.*\\)$", allow), trimws(sub("^[A-Za-z]+\\s*\\((.*)\\)$", "\\1", allow)), NA_character_)
  wide <- file_tool & (is.na(pattern) | grepl("^(//|~/|/|\\\\|[A-Za-z]:)", pattern) | grepl("..", pattern, fixed = TRUE))
  if (any(wide)) {
    stop("the user settings.json allows ", paste(unique(tool[wide]), collapse = ", "),
         " outside the working folders (a bare rule, an absolute or home path, or '..'); refusing the claude call",
         call. = FALSE)
  }
  invisible(TRUE)
}

# --- the lock ---------------------------------------------------------------------------------------------------------

claude_lock_dir <- function() file.path(state_root(), "claude.lock", fsep = "\\")

# The create time (epoch seconds) of process `pid`; an error when ps cannot read it. (A function of its own so a test
# can stand in for ps.)
process_create_time <- function(pid) as.numeric(ps::ps_create_time(ps::ps_handle(pid)))

# The machine's boot time (epoch seconds), from ps.
machine_boot_time <- function() as.numeric(ps::ps_boot_time())

# Is process `pid` running, and (when `created` is given, epoch seconds) is it the process that started then? A pid
# reused by a later process has another create time: dead. A process whose create time ps cannot read (services,
# other sessions: about 230 of 370 processes here) is not a relay driver, which is always Carl's own process: dead
# too (ruling I2, round 1), so a reused pid cannot keep a stale lock alive.
pid_alive <- function(pid, created = NULL) {
  pid <- suppressWarnings(as.integer(pid))
  if (length(pid) != 1L || is.na(pid) || pid <= 0L) return(FALSE)
  if (!pid %in% ps::ps_pids()) return(FALSE)
  if (is.null(created)) return(TRUE)
  created <- suppressWarnings(as.numeric(created))
  if (length(created) != 1L || is.na(created)) return(FALSE)
  ct <- tryCatch(process_create_time(pid), error = function(e) NA_real_)
  if (length(ct) != 1L || is.na(ct)) return(FALSE)
  abs(ct - created) < 0.01
}

# The holder's record inside the lock folder: pid, create time, run id and a token (written atomically).
write_lock_owner <- function(lock, pid, created, run_id, token) {
  write_atomic(c(paste0("pid\t", pid), paste0("created\t", sprintf("%.6f", created)), paste0("run_id\t", run_id),
                 paste0("token\t", token)), file.path(lock, "owner", fsep = "\\"))
}

# list(pid, created, run_id, token), or NULL when the owner file is missing or incomplete. A read that meets the owner
# file mid-rename (write_atomic) gets Windows' "Permission denied": that warning is muffled (as read_state() does, M9);
# the read then counts as missing, as before.
read_lock_owner <- function(lock) {
  f <- file.path(lock, "owner", fsep = "\\")
  x <- tryCatch(withCallingHandlers(read_lines_lenient(f), warning = function(w) {
    if (grepl("Permission denied", conditionMessage(w), fixed = TRUE)) invokeRestart("muffleWarning")
  }), error = function(e) character())
  kv <- strsplit(x, "\t", fixed = TRUE)
  kv <- kv[lengths(kv) == 2L]
  v <- stats::setNames(vapply(kv, `[`, "", 2L), vapply(kv, `[`, "", 1L))
  if (!all(c("pid", "created", "run_id", "token") %in% names(v))) return(NULL)
  list(pid = suppressWarnings(as.integer(v[["pid"]])), created = suppressWarnings(as.numeric(v[["created"]])),
       run_id = v[["run_id"]], token = v[["token"]])
}

self_created <- function() as.numeric(ps::ps_create_time(ps::ps_handle()))

# Is the lock at `lock` stale? Its owner was recorded before the machine last booted, or is dead (pid not running,
# another process's create time, or a create time ps cannot read), or it has no readable owner and is older than
# CLAUDE_LOCK_UNOWNED_STALE_S. Returns the owner's token ("" when none) when stale, NULL when it is held.
lock_stale_token <- function(lock) {
  o <- read_lock_owner(lock)
  if (is.null(o)) {
    age <- as.numeric(difftime(Sys.time(), file.mtime(lock), units = "secs"))
    return(if (!is.na(age) && age > CLAUDE_LOCK_UNOWNED_STALE_S) "" else NULL)
  }
  if (!is.na(o$created) && o$created < machine_boot_time()) return(o$token)
  if (pid_alive(o$pid, o$created)) NULL else o$token
}

# Take a stale lock away (ruling T8.6): rename it to a unique name first (only one process can), then read what was
# renamed. If it still holds `stale_token` (the owner judged dead; "" = a lock without owner), it is removed. If not,
# another process claimed the lock between the judgement and the rename: its lock is put back. Returns TRUE when the
# rename succeeded (the caller then tries to claim again at once), FALSE when it did not (the caller waits a poll).
take_stale_lock <- function(lock, stale_token) {
  gone <- paste0(lock, ".stale-", Sys.getpid(), "-", basename(tempfile("")))
  if (!isTRUE(suppressWarnings(file.rename(lock, gone)))) return(FALSE)
  o <- read_lock_owner(gone)
  still_stale <- if (is.null(o)) identical(stale_token, "") else identical(o$token, stale_token)
  if (!still_stale) suppressWarnings(file.rename(gone, lock))   # a live holder's lock: put it back
  unlink(gone, recursive = TRUE)   # the stale record, or (put-back failed: a third process claimed) a dead copy
  TRUE
}

# A run id from a lock owner file, safe to put in a message (the file is the relay's, but STATE is reachable).
safe_run_id <- function(x) if (is.character(x) && length(x) == 1L && !is.na(x) && grepl(RUN_ID_PATTERN, x)) x else "?"

# Run `code` while holding the machine-wide claude lock (the folder STATE\claude.lock: creating it is the claim; its
# owner file names pid, create time, run id and a token). Waits, polling every RELAY_LOCK_POLL_S seconds (default 10;
# test mode only), while a live process holds it, at most RELAY_LOCK_MAX_WAIT_S (default 4 h; test mode only): then
# it is an error naming the holder's run (a harness stop, so Carl hears of it). A stale lock (lock_stale_token) is
# taken over with take_stale_lock(); one that cannot be renamed away counts toward the same cap. The lock is not re-entrant: taking it while this process holds it is an error.
# Returns list(value, wait_s); the lock is released (only while it is still this holder's) when `code` ends, also on
# error.
with_claude_lock <- function(run_id, code) {
  if (!is.character(run_id) || length(run_id) != 1L || !grepl(RUN_ID_PATTERN, run_id)) stop("with_claude_lock: bad run id", call. = FALSE)
  poll <- test_override("RELAY_LOCK_POLL_S", CLAUDE_LOCK_POLL_S)
  max_wait <- test_override("RELAY_LOCK_MAX_WAIT_S", CLAUDE_LOCK_MAX_WAIT_S)
  dir.create(state_root(), recursive = TRUE, showWarnings = FALSE)
  lock <- claude_lock_dir()
  me <- Sys.getpid(); my_created <- self_created()
  token <- paste(me, format(as.numeric(Sys.time()), nsmall = 6, digits = 17), basename(tempfile("")), sep = "-")
  t0 <- proc.time()[["elapsed"]]
  claim <- function() {
    if (!dir.create(lock, showWarnings = FALSE)) return(FALSE)
    claimed <- tryCatch(write_lock_owner(lock, me, my_created, run_id, token), error = function(e) e)
    if (inherits(claimed, "error")) { unlink(lock, recursive = TRUE); stop(claimed) }
    TRUE
  }
  repeat {
    if (claim()) break
    # the holder may have let go between the two calls: one more try before calling the folder uncreatable (M6)
    if (!dir.exists(lock) && claim()) break
    if (!dir.exists(lock)) stop("cannot create the claude lock ", lock, call. = FALSE)
    o <- read_lock_owner(lock)
    if (!is.null(o) && identical(o$pid, me) && isTRUE(abs(o$created - my_created) < 0.01)) {
      stop("the claude lock is not re-entrant: this process already holds it (run ", safe_run_id(o$run_id), ")", call. = FALSE)
    }
    stale <- lock_stale_token(lock)
    if (!is.null(stale) && take_stale_lock(lock, stale)) next
    # The cap holds also for a stale lock that cannot be renamed away (a program holding it open; Task 8 round 1, N1).
    if (proc.time()[["elapsed"]] - t0 > max_wait) {
      if (!is.null(stale)) {
        stop("waited more than ", round(max_wait), " s for the claude lock, which is stale but could not be taken over (",
             lock, "); is a program holding it open?", call. = FALSE)
      }
      stop("waited more than ", round(max_wait), " s for the claude lock, held by run ", safe_run_id(o$run_id),
           " (", lock, "); is that run's driver stuck?", call. = FALSE)
    }
    Sys.sleep(poll)
  }
  wait_s <- proc.time()[["elapsed"]] - t0
  on.exit({
    o <- read_lock_owner(lock)
    if (!is.null(o) && identical(o$token, token)) unlink(lock, recursive = TRUE)
  }, add = TRUE)
  list(value = force(code), wait_s = wait_s)
}

# --- the stream -------------------------------------------------------------------------------------------------------

# Every string inside a parsed JSON value (a tool_result's content is a string or a list of parts).
json_strings <- function(x) {
  if (is.character(x)) return(x[!is.na(x)])
  if (is.list(x)) return(unlist(lapply(x, json_strings), use.names = FALSE))
  character()
}

# Read claude's stream-json output (one JSON object per line; CR removed; a line that is not JSON is skipped).
# Returns list(session, model, text, is_error, usage = c(input, cache_write, cache_read, output), turns, hook_error,
# guard_blocks, ok):
#   session      the last result line's session_id, else system/init's (NA when neither is a plain session id)
#   model        system/init's model; text, is_error, usage, turns from the last `result` line (NA/"" without one)
#   usage_partial  TRUE when there is no `result` line and `usage` is instead the sum of the assistant lines' usage, one
#                message id counted once (a call cut short; NA usage when there is none either)
#   hook_error   some tool_result holds "hook error" (any case) without the egress guard's own refusal mark: a hook
#                that could not run refuses every read and the model may still write a verdict (FACTS fact 3)
#   guard_blocks the number of tool_results holding the guard's refusal mark (counted, not an error; ruling T8.3)
#   ok           a result line with subtype "success" and is_error false, a non-blank text, and no hook_error
parse_stream <- function(path) {
  objs <- lapply(read_lines_lenient(path), function(l) {
    if (!nzchar(trimws(l))) return(NULL)
    x <- tryCatch(jsonlite::parse_json(l, simplifyVector = FALSE), error = function(e) NULL)
    if (is.list(x) && !is.null(names(x))) x else NULL
  })
  objs <- objs[!vapply(objs, is.null, NA)]
  one <- function(v) if (is.character(v) && length(v) == 1L && !is.na(v)) v else NA_character_
  num <- function(v) if (is.numeric(v) && length(v) == 1L) as.numeric(v) else NA_real_
  type_is <- function(o, t) identical(o$type, t)

  init <- Filter(function(o) type_is(o, "system") && identical(o$subtype, "init"), objs)
  init <- if (length(init)) init[[1]] else list()
  results <- Filter(function(o) type_is(o, "result"), objs)
  res <- if (length(results)) results[[length(results)]] else NULL

  hook_error <- FALSE; guard_blocks <- 0L
  for (o in Filter(function(o) type_is(o, "user"), objs)) {
    content <- o$message$content
    if (!is.list(content)) next
    for (part in content) {
      if (!is.list(part) || !identical(part$type, "tool_result")) next
      text <- paste(json_strings(part$content), collapse = "\n")
      guarded <- grepl(GUARD_BLOCK_MARK, text, fixed = TRUE)
      if (guarded) guard_blocks <- guard_blocks + 1L
      if (grepl("hook error", text, ignore.case = TRUE) && !guarded) hook_error <- TRUE
    }
  }

  plain_session <- function(s) if (!is.na(s) && grepl(CLAUDE_SESSION_PATTERN, s)) s else NA_character_
  session <- plain_session(one(res$session_id))
  if (is.na(session)) session <- plain_session(one(init$session_id))
  text <- if (is.null(res)) "" else { t <- one(res$result); if (is.na(t)) "" else t }
  is_error <- if (is.null(res)) NA else if (identical(res$is_error, FALSE)) FALSE else TRUE
  u <- if (is.null(res)) list() else res$usage
  usage <- c(input = num(u$input_tokens), cache_write = num(u$cache_creation_input_tokens),
             cache_read = num(u$cache_read_input_tokens), output = num(u$output_tokens))
  usage_partial <- FALSE
  if (is.null(res)) {
    # A call cut before its result line (a timeout, a kill) still used quota: the assistant lines' usage, one message
    # counted once (the line with the largest output, as scan_session() does), marked partial (final review, Fable M1).
    by_id <- list()
    for (o in Filter(function(o) type_is(o, "assistant") && is.list(o$message) && is.list(o$message$usage), objs)) {
      m <- o$message; mu <- m$usage
      id <- if (is.character(m$id) && length(m$id) == 1L) m$id else paste0("line", length(by_id) + 1L)
      row <- c(input = num(mu$input_tokens), cache_write = num(mu$cache_creation_input_tokens),
               cache_read = num(mu$cache_read_input_tokens), output = num(mu$output_tokens))
      row[is.na(row)] <- 0
      if (is.null(by_id[[id]]) || row[["output"]] > by_id[[id]][["output"]]) by_id[[id]] <- row
    }
    if (length(by_id)) { usage <- Reduce(`+`, by_id); usage_partial <- TRUE }
  }
  ok <- !is.null(res) && identical(res$subtype, "success") && identical(is_error, FALSE) && nzchar(trimws(text)) && !hook_error
  list(session = session, model = one(init$model), text = text, is_error = is_error, usage = usage,
       usage_partial = usage_partial, turns = if (is.null(res)) NA_real_ else num(res$num_turns), hook_error = hook_error,
       guard_blocks = guard_blocks, ok = ok)
}

# --- the call ---------------------------------------------------------------------------------------------------------

# Re-check the gated packet just before sending (ruling T8.7): every file in `packet_sha` (named by the native paths
# the gate was given) still has its sha, and nothing in the packet folder was left out of the gate (a file there is
# readable to the reviewer without any rule), except `own_files` (this call's prompt file). Errors, so nothing is sent.
check_packet_sha <- function(packet, packet_sha, own_files = character()) {
  if (!is.character(packet_sha) || is.null(names(packet_sha)) || !length(packet_sha) || anyNA(names(packet_sha))) {
    stop("packet_sha must be the gate's named shas", call. = FALSE)
  }
  for (f in names(packet_sha)) {
    now <- tryCatch(file_sha256(f), error = function(e) NA_character_)
    if (!identical(now, unname(packet_sha[[f]]))) {
      stop("a packet file changed (or is gone) since the gate; nothing was sent", call. = FALSE)
    }
  }
  here <- file.path(packet, list.files(packet, all.files = TRUE, no.. = TRUE), fsep = "\\")
  key <- function(x) tolower(native_path(x))
  extra <- here[!key(here) %in% c(key(names(packet_sha)), key(own_files))]
  if (length(extra)) stop("the packet holds ", length(extra), " file(s) that were not gated; nothing was sent", call. = FALSE)
  invisible(TRUE)
}

# The paths in which the clone (ws, as sync_review() copies it into review\: the files a snapshot would commit) differs
# from the review repo's commit `head`. It syncs and stages review\ (no commit), as snapshot() does before committing.
clone_changes <- function(run_id, head) {
  sync_review(run_id)
  git_z(run_paths(run_id)$review, c("diff", "--cached", "--name-only", "-z", "--no-renames", head, "--"))
}

# A call is ok when its stream is (parse_stream) and the process exited 0 within its cap. run_prog() reports a timed
# out call with status NA, so the two process conditions overlap; both are kept so neither depends on the other.
call_ok <- function(s, r) isTRUE(s$ok) && !isTRUE(r$timed_out) && identical(r$status, 0L)

same_dir <- function(a, b) identical(tolower(normalizePath(a, winslash = "/", mustWork = FALSE)),
                                     tolower(normalizePath(b, winslash = "/", mustWork = FALSE)))

# One `claude -p` call. role "review": Opus, read-only, `wd` must be the run's packet folder, the review tree added
# with --add-dir and denied outside push_dirs (review_deny_rules with state$push_dirs); no --allowedTools (FACTS fact
# 3). role "sonnet" (the takeover): `wd` must be the run's ws; the verified allow list; as deny list the user
# settings' shell allow rules plus review_deny_rules(ws, state$push_dirs); the packet added (its prompt file lives
# there, never in ws), TEMP/TMP/R_LIBS of the run. Refused before anything is sent: CLAUDE_CONFIG_DIR set, or user
# settings that open file tools outside the working folders (check_user_settings).
# Both: --setting-sources user --strict-mcp-config, stream-json to logs/<label>.jsonl, stderr to logs/<label>.err,
# the prompt inline or through packet/PROMPT-<label>.md (prompt_or_file). `resume` continues a session. The whole
# call (packet re-check, prompt file, deny rules, the run) happens inside the machine-wide lock, which this function
# takes itself (callers never do: the lock is not re-entrant). `packet_sha` (the gate's shas): re-checked inside the
# lock; a change is an error and nothing is sent. Also inside the lock, the outside world's stop tier is compared with
# the chain record (checks.R chain_changes(), final review F1): on a difference (or no record) nothing is sent, no
# runs.tsv row is written, a fixed line naming the labels goes to the driver log, and the result is
# list(ok = FALSE, outside = <the changed labels>, session = NA, text = "", guard_blocks = 0), which the callers map to
# the event `outside_before`. `clone_head` (role sonnet; the review commit the takeover's gates scanned): also inside the
# lock, after that comparison, the clone is compared with it (clone_changes()); a difference means an edit made after
# the gates (e.g. while this call waited for the lock) that Sonnet would read unscanned: nothing is sent, no runs.tsv
# row, a fixed line with the count goes to the driver log, and the result is list(ok = FALSE, clone_changed = <number
# of files>, session = NA, text = "", guard_blocks = 0) (dry-run fix 4, round 3). Otherwise writes one runs.tsv row
# (counted yes). Returns parse_stream()'s list plus rc, timed_out, seconds, wait_s; `ok` also needs exit status 0 within
# the cap.
claude_call <- function(run_id, label, role, prompt, wd, resume = NULL, packet_sha = NULL, clone_head = NULL) {
  if (!is.character(role) || length(role) != 1L || !role %in% c("review", "sonnet")) stop("role must be review or sonnet", call. = FALSE)
  if (!is.character(label) || length(label) != 1L || !grepl("^[A-Za-z0-9][A-Za-z0-9_-]*$", label)) {
    stop("label must be a plain name (letters, digits, '_' and '-')", call. = FALSE)
  }
  if (!is.null(resume) && (!is.character(resume) || length(resume) != 1L || is.na(resume) || !grepl(CLAUDE_SESSION_PATTERN, resume))) {
    stop("resume must be a plain claude session id or NULL", call. = FALSE)
  }
  p <- run_paths(run_id)
  if (identical(role, "review") && !same_dir(wd, p$packet)) stop("a review runs in the run's packet folder, not ", wd, call. = FALSE)
  if (identical(role, "sonnet") && !same_dir(wd, p$ws)) stop("a takeover runs in the run's ws folder, not ", wd, call. = FALSE)
  if (!is.null(clone_head) && (!identical(role, "sonnet") || !is.character(clone_head) || length(clone_head) != 1L ||
                               is.na(clone_head) || !grepl("^[0-9a-f]{40}$", clone_head))) {
    stop("clone_head must be a commit sha, for a takeover call only", call. = FALSE)
  }
  if (!dir.exists(wd)) stop("no folder ", wd, call. = FALSE)
  dir.create(p$logs, showWarnings = FALSE)
  dir.create(p$packet, showWarnings = FALSE)
  out_file <- file.path(p$logs, paste0(label, ".jsonl"), fsep = "\\")
  err_file <- file.path(p$logs, paste0(label, ".err"), fsep = "\\")
  prompt_name <- paste0("PROMPT-", label, ".md")
  step <- read_state(run_id)$step
  # The child would load its settings and hooks from there, while the relay reads claude_dir() (M8, round 1).
  if (nzchar(Sys.getenv("CLAUDE_CONFIG_DIR"))) stop("CLAUDE_CONFIG_DIR is set; refusing the claude call", call. = FALSE)

  locked <- with_claude_lock(run_id, {
    if (!is.null(packet_sha)) check_packet_sha(p$packet, packet_sha, file.path(p$packet, prompt_name, fsep = "\\"))
    check_user_settings()
    # Final review F1: the outside world's stop tier against the chain record, in the same lock as the call, so nothing
    # Qwen's shell, or a process it left behind, changed since the relay last compared cleanly is loaded by this call.
    moved <- chain_changes(run_id, outside_stop_tier(run_id))
    # option A, Task 4: a change whose only label is the allow list never stops a sonnet call in the lock: its packet
    # was gated and is sha-checked above, so the call goes ahead on a silent or an askable verdict, with nothing written
    # and no dialog (the round's bracket judges the change afterwards, where = "round"). A review call is never
    # accepted here (the check in run_review() just before the call has judged everything older). A stop verdict or a
    # missing chain record refuses the call, as any other change does.
    if (identical(role, "sonnet") && identical(moved, "allow_list")) {
      chain <- read_state(run_id)$outside_chain
      verdict <- allow_list_verdict(run_id, if (is.list(chain)) chain[["allow_list"]] else NULL)
      if (verdict$kind %in% c("silent", "askable")) moved <- character(0)
    }
    # Round 3 (dry-run fix 4): the clone Sonnet will read, against the commit the takeover's gates scanned.
    clone <- if (!length(moved) && !is.null(clone_head)) clone_changes(run_id, clone_head) else character()
    if (length(moved)) list(outside = moved) else if (length(clone)) list(clone_changed = length(clone)) else
      claude_run(run_id, label, role, prompt, wd, resume, p, prompt_name, out_file, err_file)
  })
  if (!is.null(locked$value$outside)) {
    log_event(run_id, paste0("claude call ", label, ": not made; changed outside the workspace since the last check: ",
                             paste(locked$value$outside, collapse = ", ")))
    return(list(ok = FALSE, outside = locked$value$outside, session = NA_character_, text = "", guard_blocks = 0L))
  }
  if (!is.null(locked$value$clone_changed)) {
    log_event(run_id, sprintf("claude call %s: not made; %d file(s) in the clone changed after the takeover's gates",
                              label, as.integer(locked$value$clone_changed)))
    return(list(ok = FALSE, clone_changed = as.integer(locked$value$clone_changed), session = NA_character_, text = "",
                guard_blocks = 0L))
  }
  r <- locked$value
  s <- parse_stream(out_file)
  s$ok <- call_ok(s, r)
  outcome <- if (r$timed_out) "timeout" else if (s$hook_error) "hook_error" else if (s$ok) "ok" else
    if (is.na(s$is_error)) "no_result" else if (!identical(r$status, 0L) && identical(s$is_error, FALSE)) "failed" else "error"
  log_row(run_id, list(
    run_id = run_id, step = step, label = label, attempt = 1L,
    role = role, model = if (is.na(s$model)) (if (identical(role, "review")) "opus" else "sonnet") else s$model,
    session = s$session, rc = r$status, seconds = round(r$seconds, 1), queue_wait_s = round(locked$wait_s, 1),
    input = s$usage[["input"]], cache_write = s$usage[["cache_write"]], cache_read = s$usage[["cache_read"]],
    output = s$usage[["output"]], turns = s$turns, outcome = outcome, counted = "yes",
    note = paste0("guard_blocks=", s$guard_blocks, if (s$hook_error) " hook_error", if (isTRUE(s$usage_partial)) " usage_partial")))
  c(s, list(rc = r$status, timed_out = r$timed_out, seconds = r$seconds, wait_s = locked$wait_s))
}

# The run itself, inside claude_call()'s lock (after its checks): the prompt inline or as packet\PROMPT-<label>.md, the
# role's flags and deny rules, and run_prog("claude", ...). Returns run_prog()'s result.
claude_run <- function(run_id, label, role, prompt, wd, resume, p, prompt_name, out_file, err_file) {
  sent <- prompt_or_file(prompt, p$packet, label, prompt_name)
  common <- c("--output-format", "stream-json", "--verbose", "--setting-sources", "user", "--strict-mcp-config",
              if (!is.null(resume)) c("--resume", resume))
  if (identical(role, "review")) {
    deny <- review_deny_rules(p$review, read_state(run_id)$push_dirs)
    args <- c("-p", sent$arg, "--add-dir", p$review, "--model", "opus", "--effort", "high",
              "--tools", CLAUDE_REVIEW_TOOLS, "--permission-mode", "dontAsk", "--max-turns", "60",
              if (length(deny)) c("--disallowedTools", deny), common)
    env <- child_env(); cap <- CLAUDE_REVIEW_CAP_S
  } else {
    # Ruling I4 (round 1, amends T8.4): the user's shell allow rules plus the same deny rules a review of ws would
    # get, since a whole-tree Grep or Glob in a governed ws is not stopped by the guard (FACTS fact 3).
    deny <- c(sonnet_disallowed(), review_deny_rules(p$ws, read_state(run_id)$push_dirs))
    args <- c("-p", sent$arg, "--add-dir", p$packet, "--model", "sonnet", "--effort", "high",
              "--tools", CLAUDE_SONNET_TOOLS, "--allowedTools", sonnet_allowed(p$ws),
              if (length(deny)) c("--disallowedTools", deny), "--permission-mode", "dontAsk", "--max-turns", "200",
              common)
    env <- child_env(run_id); cap <- CLAUDE_SONNET_CAP_S
  }
  run_prog("claude", args, wd = wd, env = env, timeout = test_override("RELAY_CLAUDE_CAP_S", cap),
           stdout = out_file, stderr = err_file)
}
