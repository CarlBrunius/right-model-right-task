# Measurement (spec 6.13): the closing summary of a run (run_summary(), which the driver's conclude() writes at every end
# of a run: done, handed over, refused, takeover failed) and the pieces stage2/profile.R puts into one table over the trial
# runs (trial_profile(), format_trial_profile()).
#
# What counts as Claude cost (decision 12): every relay call (runs.tsv rows with role review or sonnet), plus the
# discussion sessions the relay caused (their briefing says `Cause: relay`), plus an ESTIMATE of the re-reading overhead
# of the discussions that would have happened anyway (reread_est). The interview and the `anyway` discussions are
# logged but not counted.
# Cause `unknown` (logged, not counted, its number reported): a session tied to no briefing, e.g. one that drives the trial.
#
# Session logs (Claude Code's ~/.claude/projects/**/*.jsonl) are read only by discussion_sessions(), only for files that
# mention the run id, subagent transcripts of a session that does, and the relay's own review logs for their line uuids
# alone (to recognise a fork's copied lines); only numbers, session ids, kinds, causes and model names leave it (ruling
# T13.2): no message text, tool input or file path from a session reaches summary.tsv or SUMMARY.md.

OPUS_WEIGHT <- 2.3                 # one Opus token = 2.3 Sonnet tokens (quota check, 2026-10-29)
SESSION_TOKEN_COLUMNS <- c("input", "cache_write", "cache_read", "output")
# The review the Stage 1 baseline imputes, in Sonnet-equivalent tokens. Stage 1 imputed ~0.65M raw tokens (the
# reviewer-test median between the two models, added unweighted: lms-tools\multiagent\stage1\RUN_SHEET.md:53,
# RESULTS.md:45). Stage 1's own reviews, like the relay's, are Opus reviews (stage1\RESULTS.md:3, 25-32), so the
# like-for-like baseline review is the Opus median of the reviewer test, ~0.67M tokens in
# (lms-tools\multiagent\reviewer_test\RESULTS.md:29), weighted as the relay weights Opus (follow-up 2026-11-02, Part 2).
IMPUTED_REVIEW_OPUS_TOKENS <- 0.67e6
IMPUTED_REVIEW_TOKENS <- IMPUTED_REVIEW_OPUS_TOKENS * OPUS_WEIGHT   # 1,541,000 Sonnet-equivalents
STAGE1_TASKS <- c("ebic_cap", "sidecar_v2", "bughunt")

# --- quota ----------------------------------------------------------------------------------------------------------

model_family <- function(model) {
  m <- tolower(as.character(model))
  ifelse(grepl("fable", m, fixed = TRUE), "fable",
         ifelse(grepl("opus", m, fixed = TRUE), "opus", ifelse(grepl("sonnet", m, fixed = TRUE), "sonnet", "other")))
}

# Per row: input + cache write + cache read + output (the quota check's definition, run_quota_check.sh:36). A missing
# count (a call that gave no usage) is 0 here; run_summary() reports how many calls had none.
row_token_totals <- function(rows) {
  if (!nrow(rows)) return(numeric())
  m <- vapply(SESSION_TOKEN_COLUMNS, function(col) as.numeric(rows[[col]]), numeric(nrow(rows)))
  m <- matrix(m, nrow = nrow(rows))
  m[is.na(m)] <- 0
  rowSums(m)
}

# Sonnet-equivalent tokens: the Sonnet total plus OPUS_WEIGHT times the Opus and Fable total (Fable is weighted as Opus,
# a LOWER BOUND: its real weight is unmeasured, build 1 spec section 3). `rows` has `model` and the SESSION_TOKEN_COLUMNS.
# Zero rows give 0. Rows of another model have no weight here: they are left out (see claude_other_models()).
claude_quota <- function(rows) {
  if (!nrow(rows)) return(0)
  total <- row_token_totals(rows); fam <- model_family(rows$model)
  sum(total[fam == "sonnet"]) + OPUS_WEIGHT * sum(total[fam %in% c("opus", "fable")])
}

# The unweighted Fable token total (already inside claude_quota() at the Opus weight; reported so it can be flagged).
claude_fable_tokens <- function(rows) {
  if (!nrow(rows)) return(0)
  sum(row_token_totals(rows)[model_family(rows$model) == "fable"])
}

# The unweighted token total per model name of the rows claude_quota() leaves out (a model that is none of Opus, Sonnet
# and Fable), as a named numeric vector sorted by name; numeric(0) when there are none. A missing model name is "unknown".
claude_other_models <- function(rows) {
  if (!nrow(rows)) return(numeric(0))
  keep <- model_family(rows$model) == "other"
  if (!any(keep)) return(numeric(0))
  name <- as.character(rows$model[keep]); name[is.na(name)] <- "unknown"
  tot <- tapply(row_token_totals(rows)[keep], name, sum)
  stats::setNames(as.numeric(tot), names(tot))
}

claude_other_tokens <- function(rows) sum(claude_other_models(rows))

# --- discussion sessions --------------------------------------------------------------------------------------------

SESSION_COLUMNS <- c("session", "kind", "cause", "model", SESSION_TOKEN_COLUMNS, "reread_est")
EMPTY_SESSIONS <- function() {
  data.frame(session = character(), kind = character(), cause = character(), model = character(),
             input = numeric(), cache_write = numeric(), cache_read = numeric(), output = numeric(),
             reread_est = numeric(), stringsAsFactors = FALSE)
}
# `Rscript .../relay.R start ...` in a shell command.
SESSION_START_PATTERN <- "relay\\.R['\"]?\\s+start(\\s|$)"
SESSION_ID_CHARS <- "[A-Za-z0-9_-]"
# A user line whose text starts with one of these records a slash command or its output, not a prompt: a session started
# with `/clear` (and `/model`) + a pasted prompt has such lines, not isMeta, before the prompt (dry-run check, point 5).
SESSION_COMMAND_PREFIXES <- c("<command-name>", "<command-message>", "<command-args>", "<local-command-")
# A subagent transcript is <project>/<parent session id>/subagents/agent-<id>.jsonl ("/" separators; dry-run check, point 6).
SUBAGENT_FILE_PATTERN <- "/([^/]+)/subagents/agent-[^/]*\\.jsonl$"

# A path as comparable text: lower case, "/" separators, a Git Bash drive prefix (/c/...) as c:/..., "." and ".."
# segments resolved.
resolve_path <- function(path) {
  x <- tolower(gsub("\\", "/", path, fixed = TRUE))
  x <- sub("^/([a-z])/", "\\1:/", x)
  out <- character()
  for (s in strsplit(x, "/", fixed = TRUE)[[1]]) {
    if (s %in% c("", ".")) next
    if (identical(s, "..")) { if (length(out)) out <- out[-length(out)] } else out <- c(out, s)
  }
  paste(out, collapse = "/")
}

inside_dir <- function(path, dir) {
  d <- resolve_path(dir)
  nzchar(d) && startsWith(resolve_path(path), paste0(d, "/"))
}

# Does `text` hold the run id as a whole id (fixed-string match, ruling T13.2)? An id is not a prefix of a longer one
# (`x-1200` in `x-1200-2`).
mentions_run <- function(text, run_id) {
  pos <- gregexpr(run_id, text, fixed = TRUE)[[1]]
  if (pos[1] == -1L) return(FALSE)
  n <- nchar(run_id)
  before <- substring(text, pos - 1L, pos - 1L); after <- substring(text, pos + n, pos + n)
  any(!grepl(SESSION_ID_CHARS, before) & !grepl(SESSION_ID_CHARS, after))
}

# The text of a message's content: a string, or the `text` of its text blocks (for a tool result, `content` is the same).
content_text <- function(content) {
  if (is.character(content)) return(paste(content, collapse = "\n"))
  if (!is.list(content)) return("")
  parts <- vapply(content, function(b) if (is.list(b) && identical(b$type, "text") && is.character(b$text)) b$text[[1]] else "", "")
  paste(parts[nzchar(parts)], collapse = "\n")
}

count_or_zero <- function(x) if (is.numeric(x) && length(x) == 1L && !is.na(x)) x else 0

# The model name is the one string copied from a session log into the outputs (T13.2): it is kept only when it has the
# shape of a model id (Claude Code also writes "<synthetic>"), else it is `other`; a missing name is NA.
SAFE_MODEL <- "^[A-Za-z0-9._:@<>-]{1,64}$"
safe_model <- function(model) {
  if (!is.character(model) || length(model) != 1L || is.na(model)) return(NA_character_)
  if (grepl(SAFE_MODEL, model)) model else "other"
}

# The bytes of a session log (a function of its own so that a test can see which files are opened).
read_session_bytes <- function(path) readBin(path, "raw", file.size(path))

# What one session log holds, from its lines. Per message id, usage is taken from the line with the largest output count
# (one API response spans several lines; LT\multiagent\subagent_usage.mjs:8-24). `first_text` is the first user line
# that is not isMeta, not a command line (SESSION_COMMAND_PREFIXES) and has text. `copied`: per relay review session
# (named list of the uuids of its lines). A line whose uuid is in one is a copy that `claude --resume <S> --fork-session`
# wrote (same uuid, message id and usage as the review, which runs.tsv already counts): it is skipped entirely (no usage,
# first_text, Read, tool result or start). Returns list(usage = data frame (model, tokens), first_text, ran_start,
# reread_chars, skipped, fork_of = the review session with the most copied lines (the first in `copied` on a tie; NULL
# when no line is copied), first_own_time = the earliest `timestamp` among the lines not copied (POSIXct UTC, NA when
# none)). Nothing but numbers, flags, times and session ids leaves this function except `first_text`, which
# discussion_sessions() reduces to a briefing's cause.
scan_session <- function(lines, run_id, run_dir, copied = list()) {
  by_id <- list(); read_path <- list(); start_ids <- character(); result <- list()
  first_text <- NULL; skipped <- 0L
  all_copied <- unique(unlist(copied, use.names = FALSE)); copied_hit <- character(); first_own <- NA_real_
  for (i in seq_along(lines)) {
    if (!nzchar(trimws(lines[i]))) next
    o <- tryCatch(jsonlite::fromJSON(lines[i], simplifyVector = FALSE), error = function(e) NULL)
    if (!is.list(o)) { skipped <- skipped + 1L; next }
    if (is.character(o$uuid) && length(o$uuid) == 1L && o$uuid %in% all_copied) { copied_hit <- c(copied_hit, o$uuid); next }
    if (is.character(o$timestamp) && length(o$timestamp) == 1L) {
      t <- as.numeric(as.POSIXct(o$timestamp, format = "%Y-%m-%dT%H:%M:%OSZ", tz = "UTC"))
      if (!is.na(t) && (is.na(first_own) || t < first_own)) first_own <- t
    }
    msg <- o$message
    if (!is.list(msg)) next
    blocks <- if (is.list(msg$content)) msg$content else list()
    if (identical(o$type, "assistant")) {
      u <- msg$usage
      if (is.list(u)) {
        id <- if (is.character(msg$id) && length(msg$id) == 1L) msg$id else if (is.character(o$uuid)) o$uuid else paste0("line", i)
        out <- count_or_zero(u$output_tokens)
        if (is.null(by_id[[id]]) || out > by_id[[id]]$output) {
          by_id[[id]] <- list(model = safe_model(msg$model),
                              input = count_or_zero(u$input_tokens), cache_write = count_or_zero(u$cache_creation_input_tokens),
                              cache_read = count_or_zero(u$cache_read_input_tokens), output = out)
        }
      }
      for (b in blocks) {
        if (!is.list(b) || !identical(b$type, "tool_use") || !is.character(b$id)) next
        input <- b$input
        if (identical(b$name, "Read") && is.list(input) && is.character(input$file_path)) read_path[[b$id]] <- input$file_path[[1]]
        if (is.character(b$name) && b$name %in% c("Bash", "PowerShell") && is.list(input) && is.character(input$command) &&
            grepl(SESSION_START_PATTERN, input$command[[1]])) start_ids <- c(start_ids, b$id)
      }
    } else if (identical(o$type, "user")) {
      if (is.null(first_text) && !isTRUE(o$isMeta)) {
        txt <- if (is.character(msg$content)) content_text(msg$content) else
          content_text(Filter(function(b) is.list(b) && identical(b$type, "text"), blocks))
        if (nzchar(trimws(txt)) && !any(startsWith(trimws(txt), SESSION_COMMAND_PREFIXES))) first_text <- txt
      }
      for (b in blocks) {
        if (!is.list(b) || !identical(b$type, "tool_result") || !is.character(b$tool_use_id)) next
        txt <- content_text(b$content)
        result[[b$tool_use_id]] <- list(chars = nchar(txt), has_run = mentions_run(txt, run_id))
      }
    }
  }
  usage <- if (length(by_id)) {
    data.frame(model = vapply(by_id, function(m) as.character(m$model), ""),
               input = vapply(by_id, `[[`, 0, "input"), cache_write = vapply(by_id, `[[`, 0, "cache_write"),
               cache_read = vapply(by_id, `[[`, 0, "cache_read"), output = vapply(by_id, `[[`, 0, "output"),
               stringsAsFactors = FALSE)
  } else data.frame(model = character(), input = numeric(), cache_write = numeric(), cache_read = numeric(), output = numeric())
  reread <- sum(vapply(names(read_path), function(id) {
    if (inside_dir(read_path[[id]], run_dir) && !is.null(result[[id]])) result[[id]]$chars else 0
  }, 0))
  ran_start <- any(vapply(start_ids, function(id) isTRUE(result[[id]]$has_run), NA))
  fork_of <- if (length(copied_hit)) names(copied)[which.max(vapply(copied, function(set) sum(copied_hit %in% set), 0))]
  list(usage = usage, first_text = first_text, ran_start = ran_start, reread_chars = reread, skipped = skipped,
       fork_of = fork_of, first_own_time = as.POSIXct(first_own, origin = "1970-01-01", tz = "UTC"))
}

# `Cause: anyway|relay` from the header of a briefing file (its first lines; the body below can quote a reviewer's own
# Cause line). "unknown" when the file or the line is missing.
briefing_file_cause <- function(file) {
  head <- utils::head(read_lines_lenient(file), 4L)
  hit <- grep("^Cause: (anyway|relay)\\s*$", head)
  if (length(hit)) sub("^Cause: ([a-z]+)\\s*$", "\\1", head[hit[1]]) else "unknown"
}

# The cause of the briefing that a session's first message names (a path <run folder>/briefings/NN-<kind>.md, written
# with "/" or "\"), or "unknown". For a fork of a relay review that names none, discussion_sessions() asks fork_cause().
session_cause <- function(run_id, first_text) {
  if (is.null(first_text)) return("unknown")
  x <- gsub("\\", "/", first_text, fixed = TRUE)
  needle <- paste0("/", run_id, "/briefings/")      # fixed string; the leading "/" is the left boundary of the id (M4)
  starts <- gregexpr(needle, x, fixed = TRUE)[[1]]
  if (starts[1] == -1L) return("unknown")
  for (s in starts) {
    rest <- substring(x, s + nchar(needle))
    name <- regmatches(rest, regexpr("^[0-9]+-[a-z_]+\\.md", rest))
    if (length(name)) {
      file <- native_file(run_paths(run_id)$briefings, name)
      return(if (file.exists(file)) briefing_file_cause(file) else "unknown")
    }
  }
  "unknown"
}

# The cause of a fork of the relay's review session `review_session` whose first own message names no briefing (dry-run
# finding, toy run 2). A `carl` briefing offers the fork as `claude --resume <S> --fork-session` (backup_lines()), inline
# or, for a governed source, in logs/backup_resume-NN.ps1 for briefing NN; several briefings can offer the same <S>.
# Candidates: the briefings whose text, or whose backup script, holds the fixed string `--resume <S>`. Of those written
# (file modification time) at or before `first_own_time` (the fork's first line that is not a copy), the one with the
# largest number gives its header cause: the briefing Carl was answering when he forked. "unknown" without a candidate
# early enough. Only the fixed-string test reads a briefing or script body; nothing from a body leaves this function.
fork_cause <- function(run_id, review_session, first_own_time) {
  if (length(first_own_time) != 1L || is.na(first_own_time)) return("unknown")
  p <- run_paths(run_id)
  needle <- paste0("--resume ", review_session)
  offers <- function(file) grepl(needle, paste(read_lines_lenient(file), collapse = "\n"), fixed = TRUE)
  files <- if (dir.exists(p$briefings)) sort(list.files(p$briefings, pattern = "^[0-9]+-[a-z_]+\\.md$")) else character()
  full <- native_file(p$briefings, files)
  number <- as.integer(sub("-.*$", "", files))
  scripts <- if (dir.exists(p$logs)) list.files(p$logs, pattern = "^backup_resume-[0-9]+\\.ps1$") else character()
  scripts <- scripts[vapply(native_file(p$logs, scripts), offers, NA)]
  candidate <- vapply(full, offers, NA, USE.NAMES = FALSE) |
    number %in% as.integer(sub("^backup_resume-([0-9]+)\\.ps1$", "\\1", scripts))
  early <- candidate & file.mtime(full) <= first_own_time
  if (!any(early, na.rm = TRUE)) return("unknown")
  early[is.na(early)] <- FALSE
  briefing_file_cause(full[early][which.max(number[early])])
}

# The line uuids of the relay's own review logs, per review session (a list named by `sessions`): what a fork of one
# copies (scan_session(), `copied`). Read for the uuids alone; list(sets, unreadable = files that errored).
review_line_uuids <- function(files, sessions) {
  sets <- list(); unreadable <- 0L
  for (i in seq_along(files)) {
    got <- tryCatch({
      n <- file.size(files[i])
      lines <- if (is.na(n) || n == 0) character() else strsplit(raw_text(read_session_bytes(files[i])), "\n", fixed = TRUE)[[1]]
      ids <- vapply(lines, function(l) {
        o <- tryCatch(jsonlite::fromJSON(l, simplifyVector = FALSE), error = function(e) NULL)
        if (is.list(o) && is.character(o$uuid) && length(o$uuid) == 1L) o$uuid else NA_character_
      }, "", USE.NAMES = FALSE)
      ids[!is.na(ids)]
    }, error = function(e) NULL)
    if (is.null(got)) { unreadable <- unreadable + 1L; next }
    sets[[sessions[i]]] <- unique(c(sets[[sessions[i]]], got))
  }
  list(sets = sets, unreadable = unreadable)
}

# Claude Code session logs (*.jsonl under `projects_dir`) that mention the run id, one row per session and model.
# A session is a top-level log <project>/<P>.jsonl together with its subagent transcripts <project>/<P>/subagents/
# agent-<x>.jsonl (SUBAGENT_FILE_PATTERN), which carry no usage in the parent's file: one group, read when the parent
# mentions the run (its subagents then all count) or when a subagent itself does. Columns: session (<P> when it matches
# CLAUDE_SESSION_PATTERN, else `other`), kind (`interview` when the parent or a subagent ran `relay.R start` and the
# start printed this run's id, else `discussion`), cause (`none` for an interview; else from the parent's scan: the
# briefing its first message names (session_cause()), or for a fork of a relay review that names none, fork_cause();
# `unknown` when neither ties it to a briefing or the parent's file was not read), model, input, cache_write,
# cache_read, output (pooled over the group, deduplicated by message id per file) and reread_est (the group's characters
# of Read results for paths inside the run folder / 4: an ESTIMATE of tokens, decision 12's re-reading overhead; on the
# group's row of largest token total, 0 on its other rows). The relay's own sessions (runs.tsv) and their subagents are
# left out; their logs are read for their line uuids only, so that a fork's copies of them are not counted again. A
# malformed line is skipped: the count of skipped lines is attr(, "skipped"), the number of unreadable files
# attr(, "unreadable"). The default is the folder the relay's outside-world checks use for ~/.claude (RELAY_CLAUDE_DIR in
# tests).
discussion_sessions <- function(run_id, projects_dir = file.path(claude_dir(), "projects", fsep = "\\")) {
  run_dir <- run_paths(run_id)$run
  # Minimum read (I6): a log can mention the run id only if it was written after the run was made, so only files modified
  # since the run's creation (minus a minute of slack) are opened; the rest of the folder is never read.
  created <- as.POSIXct(read_state(run_id)$created, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  files <- if (dir.exists(projects_dir)) sort(list.files(projects_dir, pattern = "\\.jsonl$", recursive = TRUE, full.names = TRUE)) else character()
  recent <- file.mtime(files) >= created - 60
  files <- files[!is.na(recent) & recent]
  fwd <- gsub("\\", "/", files, fixed = TRUE)
  is_sub <- grepl(SUBAGENT_FILE_PATTERN, fwd)
  name <- ifelse(is_sub, sub(paste0("^.*", SUBAGENT_FILE_PATTERN), "\\1", fwd), sub("\\.jsonl$", "", basename(fwd)))
  # The group key is the parent's own path (<project>/<P>.jsonl), whether that file exists or not.
  key <- ifelse(is_sub, file.path(dirname(dirname(dirname(fwd))), paste0(name, ".jsonl")), fwd)
  # The relay's own Claude calls (reviews, takeover) leave session logs too: their usage is already in runs.tsv (I3).
  calls <- read_tsv_rows(run_paths(run_id)$runs_tsv, RUNS_COLUMNS)
  own <- unique(calls$session[calls$role %in% c("review", "sonnet") & !is.na(calls$session)])
  review_logs <- review_line_uuids(files[!is_sub & name %in% own], name[!is_sub & name %in% own])
  copied <- review_logs$sets[intersect(own, names(review_logs$sets))]     # runs.tsv order: the earlier wins a tie
  keep <- !name %in% own
  needle <- charToRaw(run_id)
  # One file's scan; NULL when empty, or when `whole` is FALSE and it does not mention the run; "unreadable" on an error.
  scan_file <- function(f, whole) {
    tryCatch({
      n <- file.size(f)
      if (is.na(n) || n == 0) NULL else {
        bytes <- read_session_bytes(f)
        if (!whole && !length(grepRaw(needle, bytes, fixed = TRUE))) NULL else {
          text <- raw_text(bytes)
          if (!whole && !mentions_run(text, run_id)) NULL else scan_session(strsplit(text, "\n", fixed = TRUE)[[1]], run_id, run_dir, copied)
        }
      }
    }, error = function(e) "unreadable")
  }
  scans <- vector("list", length(files))
  for (i in which(keep & !is_sub)) scans[i] <- list(scan_file(files[i], FALSE))
  parent_read <- key[vapply(scans, is.list, NA) & !is_sub]
  for (i in which(keep & is_sub)) scans[i] <- list(scan_file(files[i], key[i] %in% parent_read))
  read_ok <- vapply(scans, is.list, NA)
  unreadable <- sum(vapply(scans, identical, NA, "unreadable")) + review_logs$unreadable
  rows <- list(); skipped <- 0L
  for (k in unique(key[read_ok])) {
    members <- which(read_ok & key == k)
    got <- scans[members]
    parent <- scans[members[!is_sub[members]]]                               # the parent's own scan, when it was read
    skipped <- skipped + sum(vapply(got, function(g) g$skipped, 0L))
    # The parent folder or file name is the one string from ~/.claude/projects that reaches the outputs: kept only when it
    # has the shape of a session id, else `other` (a file Qwen's shell planted could be named anything; final review, Fable F7).
    session <- if (grepl(CLAUDE_SESSION_PATTERN, name[members[1]])) name[members[1]] else "other"
    kind <- if (any(vapply(got, function(g) isTRUE(g$ran_start), NA))) "interview" else "discussion"
    cause <- if (identical(kind, "interview")) "none" else if (!length(parent)) "unknown" else session_cause(run_id, parent[[1]]$first_text)
    if (identical(cause, "unknown") && length(parent) && !is.null(parent[[1]]$fork_of)) {
      cause <- fork_cause(run_id, parent[[1]]$fork_of, parent[[1]]$first_own_time)
    }
    u <- do.call(rbind, lapply(got, function(g) g$usage))
    if (!nrow(u)) u <- data.frame(model = NA_character_, input = 0, cache_write = 0, cache_read = 0, output = 0)
    u$model[is.na(u$model)] <- "unknown"
    per_model <- stats::aggregate(u[SESSION_TOKEN_COLUMNS], by = list(model = u$model), FUN = sum)
    per_model$reread_est <- 0
    per_model$reread_est[which.max(row_token_totals(per_model))] <- sum(vapply(got, function(g) g$reread_chars, 0)) / 4
    rows[[length(rows) + 1L]] <- data.frame(session = session, kind = kind, cause = cause, per_model, stringsAsFactors = FALSE)
  }
  out <- if (length(rows)) do.call(rbind, rows)[SESSION_COLUMNS] else EMPTY_SESSIONS()
  rownames(out) <- NULL
  attr(out, "skipped") <- skipped
  attr(out, "unreadable") <- unreadable
  out
}

# --- the run summary --------------------------------------------------------------------------------------------------

num <- function(x) suppressWarnings(as.numeric(x))

read_tsv_rows <- function(path, columns) {
  if (!file.exists(path)) return(stats::setNames(data.frame(matrix(character(), 0, length(columns)), stringsAsFactors = FALSE), columns))
  utils::read.delim(path, quote = "", comment.char = "", colClasses = "character", na.strings = "NA", stringsAsFactors = FALSE)
}

# Lines added plus deleted between the review repo's root commit (the base) and its HEAD, by `git diff --numstat`
# (binary files count 0). NA when it cannot be read: not 0.
changed_lines <- function(run_id) {
  tryCatch({
    p <- run_paths(run_id)
    root <- git_one(p$review, c("rev-list", "--max-parents=0", "HEAD"))
    stat <- git_lines(p$review, c("diff", "--numstat", "--no-color", "--no-ext-diff", "--no-renames", root, "HEAD", "--"))
    f <- strsplit(stat, "\t", fixed = TRUE)
    sum(vapply(f, function(x) if (length(x) >= 2L) sum(num(x[1:2]), na.rm = TRUE) else 0, 0))
  }, error = function(e) NA_real_)
}

# The briefings of a run: file name, kind and cause of each file briefings\NN-<kind>.md (cause from its header).
run_briefings <- function(run_id) {
  p <- run_paths(run_id)
  files <- if (dir.exists(p$briefings)) sort(list.files(p$briefings, pattern = "^[0-9]+-[a-z_]+\\.md$")) else character()
  data.frame(file = files, kind = sub("^[0-9]+-([a-z_]+)\\.md$", "\\1", files),
             cause = vapply(files, function(f) briefing_file_cause(native_file(p$briefings, f)), ""),
             stringsAsFactors = FALSE, row.names = NULL)
}

# The driver log's lines as list(time (POSIXct, UTC), text); lines without a leading time are dropped.
driver_log_lines <- function(run_id) {
  x <- read_lines_lenient(run_paths(run_id)$driver_log)
  x <- x[grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z ", x)]
  list(time = as.POSIXct(substr(x, 1L, 20L), format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"), text = substring(x, 22L))
}

# Fix rounds: the driver's transitions into a fix round (`step review: needs_fixes -> fix`). A fix round resumed after a
# harness stop is the same round, so the Qwen fix calls in runs.tsv would count it twice (Task 13 re-review, N2).
fix_rounds_from_log <- function(log) sum(grepl("^step review: needs_fixes -> fix$", log$text))

# Plan revisions that followed the review of Carl's answer (trial fix 7): state$plan_revisions leaves them out (they do not
# count against the ceiling); the driver log marks each with DRIVER_ANSWER_REVISION_NOTE (drive_loop()).
answer_revisions_from_log <- function(log) {
  sum(grepl("^step plan_review: [a-z_]+ -> plan_revise ", log$text) & endsWith(log$text, DRIVER_ANSWER_REVISION_NOTE))
}

# Carl's time from a ping to his `continue` (spec 6.13, final review Fable M4): for each `continue: resumed ... (after a
# <kind> stop)` line, the seconds since the latest boundary before it, counted only when that boundary is a stop the relay
# pinged (a drive_loop stop line, the active-time ceiling, a driver that died outside a step, or a cut round's outside stop
# found by `continue`; the ping follows each at once). Carl's own `stop` is a boundary that is not counted, and a
# continue of a run whose driver died (`status was ...`) is not one either (final fix 2, M-3). list(continues, seconds).
ping_to_continue <- function(log) {
  pinged <- grepl("^step [a-z_?]+: [a-z_?]+ -> stopped |: the active-time ceiling is reached$|^driver: an R error outside a step|^continue: the round at step .* outside stop", log$text)
  carl_stop <- grepl("^stop: stopped by Carl", log$text)
  resumed <- which(grepl("^continue: resumed at step .* \\(after a [a-z_?]+ stop\\)$", log$text))
  waits <- vapply(resumed, function(i) {
    before <- which((pinged | carl_stop) & seq_along(pinged) < i)
    if (!length(before) || carl_stop[max(before)]) return(NA_real_)
    as.numeric(difftime(log$time[i], log$time[max(before)], units = "secs"))
  }, 0)
  list(continues = sum(!is.na(waits)), seconds = sum(waits, na.rm = TRUE))
}

# The values of summary.tsv, in order (one row), as a named list; the session table is its attribute "sessions". Pure: it
# reads and writes nothing. Counts come from runs.tsv, gate.tsv, state.json, the briefings' `Cause:` lines and
# discussion_sessions(). Briefing bodies are read only by fork_cause() (through discussion_sessions()), which, with
# logs/backup_resume-NN.ps1, tests them for the fixed string `--resume <S>`; nothing from a body leaves that function.
# `status` is the run's end as the caller
# knows it (conclude() passes it; a stop that is the takeover_failed kind is labelled so); by default the state's own.
# `closing`: the kind of the briefing conclude() writes right after this summary (refused, takeover_failed); it is counted
# as a stop briefing of cause relay, so the run's own summary includes it (Task 13 re-review, N3).
# `fix_rounds` counts the driver log's transitions into a fix round (fix_rounds_from_log()): state$fix_round restarts at
# each plan approval (decision 11) and would undercount, and the Qwen fix calls count a resumed round twice.
# `plan_revisions` is every plan revision: state$plan_revisions plus those after Carl's answers (answer_revisions_from_log()).
# Re-reading of `anyway` discussions on a model that is neither Opus nor Sonnet (or unknown) is weighted at the Opus rate,
# the cautious side (final review, Fable M3). `claude_calls_partial_or_missing_usage`: relay calls with no usage, or whose
# usage was summed from the stream of a call cut before its result line (note `usage_partial`; Fable M1).
run_profile <- function(run_id, projects_dir = file.path(claude_dir(), "projects", fsep = "\\"), status = NULL, closing = NULL) {
  p <- run_paths(run_id)
  st <- read_state(run_id)
  if (is.null(status)) status <- if (identical(st$stop$kind, "takeover_failed")) "takeover_failed" else st$status
  runs <- read_tsv_rows(p$runs_tsv, RUNS_COLUMNS)
  gate <- read_tsv_rows(p$gate_tsv, GATE_TSV_COLUMNS)
  sess <- discussion_sessions(run_id, projects_dir)
  bf <- run_briefings(run_id)
  if (is.character(closing) && length(closing) == 1L && closing %in% STOP_KINDS) {
    bf <- rbind(bf, data.frame(file = "(closing)", kind = closing, cause = "relay", stringsAsFactors = FALSE))
  }
  dlog <- driver_log_lines(run_id)
  waits <- ping_to_continue(dlog)

  calls <- runs[runs$role %in% c("review", "sonnet"), , drop = FALSE]
  qwen <- runs[runs$role %in% "qwen", , drop = FALSE]
  tok <- function(r, col) sum(num(r[[col]]), na.rm = TRUE)
  family_tokens <- function(fam) sum(row_token_totals(calls)[model_family(calls$model) == fam])
  no_usage <- sum(is.na(num(calls$input)) & is.na(num(calls$output)))
  partial_usage <- sum(grepl("(^| )usage_partial( |$)", calls$note))

  is_disc <- sess$kind == "discussion"
  relay_disc <- sess[is_disc & sess$cause == "relay", , drop = FALSE]
  anyway_disc <- sess[is_disc & sess$cause == "anyway", , drop = FALSE]
  unknown_disc <- sess[is_disc & sess$cause == "unknown", , drop = FALSE]
  interview <- sess[sess$kind == "interview", , drop = FALSE]
  # The re-reading estimate is a count of input tokens, weighted at the model of the session it comes from; an unknown
  # or other model at the Opus rate (Fable M3).
  zeros <- numeric(nrow(anyway_disc))
  reread_model <- ifelse(model_family(anyway_disc$model) == "other", "opus (assumed)", anyway_disc$model)
  reread <- data.frame(model = reread_model, input = anyway_disc$reread_est, cache_write = zeros, cache_read = zeros,
                       output = zeros, stringsAsFactors = FALSE)
  relay_quota <- claude_quota(calls)
  counted <- relay_quota + claude_quota(relay_disc) + claude_quota(reread)

  verdict <- tryCatch({
    f <- last_review_file(run_id, st)
    v <- if (is.null(f)) NA_character_ else parse_review(read_lines_lenient(f))$verdict
    if (is.na(v)) "none" else v
  }, error = function(e) "none")
  tz <- function(x) as.POSIXct(x, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  total_s <- as.numeric(difftime(tz(st$updated), tz(st$created), units = "secs"))

  by_kind <- vapply(STOP_KINDS, function(k) sum(bf$kind == k), 0)
  stop_bf <- bf[bf$kind %in% STOP_KINDS, , drop = FALSE]
  kind_counts <- as.list(stats::setNames(by_kind, paste0("briefings_", names(by_kind))))
  v <- c(list(
    run_id = run_id, status = status, started = st$created, finished = st$updated,
    active_seconds = as.numeric(st$active_seconds), total_seconds = total_s, queue_wait_s = tok(runs, "queue_wait_s"),
    final_verdict = verdict, fix_rounds = fix_rounds_from_log(dlog),
    plan_revisions = as.integer(st$plan_revisions) + answer_revisions_from_log(dlog),   # every revision (trial fix 7)
    changed_lines = changed_lines(run_id),
    claude_counted_quota = counted,
    claude_relay_calls = nrow(calls), claude_relay_opus_tokens = family_tokens("opus"),
    claude_relay_sonnet_tokens = family_tokens("sonnet"), claude_relay_quota = relay_quota,
    claude_discussion_relay_quota = claude_quota(relay_disc), claude_reread_anyway_quota = claude_quota(reread),
    claude_logged_interview_quota = claude_quota(interview), claude_logged_anyway_quota = claude_quota(anyway_disc),
    claude_logged_unknown_quota = claude_quota(unknown_disc),
    sessions_interview = length(unique(interview$session)), sessions_relay = length(unique(relay_disc$session)),
    sessions_anyway = length(unique(anyway_disc$session)), sessions_unknown = length(unique(unknown_disc$session)),
    claude_other_model_tokens = claude_other_tokens(calls) + claude_other_tokens(sess),
    fable_tokens = claude_fable_tokens(calls) + claude_fable_tokens(sess),
    other_models = other_models_text(c(claude_other_models(calls), claude_other_models(sess))),
    claude_calls_without_usage = no_usage,
    claude_calls_partial_or_missing_usage = no_usage + partial_usage,
    session_lines_skipped = attr(sess, "skipped"), session_files_unreadable = attr(sess, "unreadable"),
    qwen_calls = sum(qwen$attempt %in% "1"), qwen_attempts = nrow(qwen), qwen_input = tok(qwen, "input"),
    qwen_cache_read = tok(qwen, "cache_read"), qwen_output = tok(qwen, "output"), qwen_reasoning = tok(qwen, "reasoning"),
    qwen_turns = tok(qwen, "turns"),
    briefings_stops = nrow(stop_bf)), kind_counts, list(
    briefings_anyway = sum(stop_bf$cause == "anyway"), briefings_relay = sum(stop_bf$cause == "relay"),
    briefings_cause_unknown = sum(stop_bf$cause == "unknown"),
    gate_runs = nrow(gate), gate_refused = sum(gate$result == "refused"), gate_hit = sum(gate$result == "hit"),
    gate_error = sum(gate$result == "error"), gate_hits_total = tok(gate, "n_hits"),
    outside_stops = sum(bf$kind == "outside"), outside_warnings = length(st$outside_warnings),
    continues = waits$continues, ping_to_continue_s = waits$seconds))
  attr(v, "sessions") <- sess
  attr(v, "briefings") <- bf
  v
}

# Per-model totals as `model=tokens` pairs joined with ";" (a model named in both calls and sessions is summed), or "-"
# when there are none: the `other_models` cell of summary.tsv.
other_models_text <- function(x) {
  if (!length(x)) return("-")
  tot <- tapply(as.numeric(x), names(x), sum)
  paste0(names(tot), "=", format(as.numeric(tot), scientific = FALSE, trim = TRUE), collapse = ";")
}

tsv_cell <- function(v) {
  if (length(v) != 1L || is.na(v)) return("NA")
  gsub("[\t\r\n]+", " ", if (is.numeric(v)) format(round(v, 3), digits = 15, scientific = FALSE, trim = TRUE) else as.character(v))
}

summary_tsv_path <- function(run_id) native_file(run_paths(run_id)$run, "summary.tsv")

# The line above which run_summary() rewrites SUMMARY.md and from which it keeps what is there: Carl's hand-filled lines
# (four for a new summary) sit below it.
SUMMARY_MARKER <- "## Carl fills in by hand"

# Write summary.tsv (one row) and SUMMARY.md for a run (spec 6.13); returns the SUMMARY.md path. Both hold numbers, ids,
# kinds, causes, model names and briefing file names only (ruling T13.2). conclude() writes it for every end of a run (done,
# handed over, refused, takeover failed) before the briefing, passing that briefing's kind as `closing` (run_profile());
# it can be run again later (sessions held after the end then count). Right above the marker it lists each briefing's
# kind and cause, so Carl sees which discussions count and which are only logged (final review, Fable M6). Only what is
# above SUMMARY_MARKER is rewritten: when SUMMARY.md exists, the marker and everything below it are kept (Carl's lines);
# otherwise they are written empty.
run_summary <- function(run_id, status = NULL, projects_dir = file.path(claude_dir(), "projects", fsep = "\\"), closing = NULL) {
  v <- run_profile(run_id, projects_dir, status, closing)
  sess <- attr(v, "sessions")
  bf <- attr(v, "briefings")
  split_word <- function(cause) ifelse(cause == "relay", "counted", ifelse(cause == "anyway", "logged; re-reading estimate counted", "logged, cause unknown"))
  briefing_list <- if (nrow(bf)) {
    ifelse(bf$file == "(closing)",
           sprintf("- the closing %s briefing, written after this summary: cause %s (%s)", bf$kind, bf$cause, split_word(bf$cause)),
           sprintf("- %s: %s, cause %s (%s)", bf$file, bf$kind, bf$cause, split_word(bf$cause)))
  } else "- none"
  write_lf(c(paste(names(v), collapse = "\t"), paste(vapply(v, tsv_cell, ""), collapse = "\t")), summary_tsv_path(run_id))

  n <- function(name) tsv_cell(v[[name]])
  hours <- function(s) sprintf("%.2f h", s / 3600)
  md <- c(
    paste0("# Summary of run ", run_id), "",
    paste0("Status ", v$status, ". Written from runs.tsv, gate.tsv, state.json, the briefing headers and the Claude Code session logs; ",
           "numbers, ids, kinds, causes and model names only."), "",
    "## Quality",
    paste0("- Final review verdict: ", v$final_verdict, "; fix rounds (Qwen fix calls): ", n("fix_rounds"), "; plan revisions: ",
           n("plan_revisions"), "; changed lines (review repo, base to HEAD): ", n("changed_lines")),
    "",
    "## Claude quota (Sonnet-equivalent tokens; one Opus token = 2.3)",
    paste0("- Counted: ", n("claude_counted_quota"), " = relay calls ", n("claude_relay_quota"), " (", n("claude_relay_calls"),
           " calls; Opus ", n("claude_relay_opus_tokens"), " and Sonnet ", n("claude_relay_sonnet_tokens"),
           " tokens) + discussions caused by the relay ", n("claude_discussion_relay_quota"),
           " + ESTIMATED re-reading of `anyway` discussions ", n("claude_reread_anyway_quota"),
           " (characters of Read results inside the run folder / 4)"),
    paste0("- Logged, not counted: interview ", n("claude_logged_interview_quota"), "; `anyway` discussions ",
           n("claude_logged_anyway_quota"), "; discussions of unknown cause ", n("claude_logged_unknown_quota"), " (",
           n("sessions_unknown"), " session(s) tied to no briefing: the first message names none and it is no fork of a ",
           "relay review; for example a session that drives the trial)"),
    paste0("- Fable tokens (counted above at the Opus rate, a lower bound): ", n("fable_tokens"),
           ". Tokens of models other than Opus, Sonnet and Fable (not weighted, not counted): ", n("claude_other_model_tokens"),
           " (", v$other_models, "); relay calls without usage: ", n("claude_calls_without_usage"), "; relay calls with partial or missing usage: ",
           n("claude_calls_partial_or_missing_usage"), "; session log lines skipped: ", n("session_lines_skipped"),
           "; session files unreadable: ", n("session_files_unreadable")),
    "- Re-reading on a model that is neither Opus nor Sonnet (or unknown) is weighted at the Opus rate.",
    "",
    "## Qwen (OpenLLM; free)",
    paste0("- ", n("qwen_calls"), " call(s), ", n("qwen_attempts"), " attempt(s), ", n("qwen_turns"), " turns; input ", n("qwen_input"),
           " (cache read ", n("qwen_cache_read"), "), output ", n("qwen_output"), ", reasoning ", n("qwen_reasoning")),
    "",
    "## Speed",
    paste0("- Active ", hours(v$active_seconds), "; total ", hours(v$total_seconds), " (", v$started, " to ", v$finished,
           "); queue wait for the Claude lock ", hours(v$queue_wait_s)),
    "",
    "## Carl's effort and governance",
    paste0("- Stop briefings: ", n("briefings_stops"), " (carl ", n("briefings_carl"), ", gate ", n("briefings_gate"), ", refused ",
           n("briefings_refused"), ", outside ", n("briefings_outside"), ", ceiling ", n("briefings_ceiling"), ", harness ",
           n("briefings_harness"), ", takeover_failed ", n("briefings_takeover_failed"), "); caused by the relay ",
           n("briefings_relay"), ", would have happened anyway ", n("briefings_anyway"), ", cause unknown ",
           n("briefings_cause_unknown")),
    paste0("- Gate: ", n("gate_runs"), " run(s), ", n("gate_refused"), " refused, ", n("gate_hit"), " with hits (", n("gate_hits_total"),
           " hit(s) in all), ", n("gate_error"), " error(s)"),
    paste0("- Outside-world: ", n("outside_stops"), " stop(s), ", n("outside_warnings"), " warning(s)"),
    paste0("- Continues: ", n("continues"), "; time from the ping to continue, all together: ", hours(v$ping_to_continue_s)),
    "",
    "## Briefings (kind and cause; a discussion one leads to is counted when the cause is relay, logged when anyway)",
    briefing_list,
    "",
    "## Claude Code sessions that mention this run",
    if (nrow(sess)) c("", "| session | kind | cause | model | input | cache write | cache read | output | reread_est |",
                      "|---|---|---|---|---|---|---|---|---|",
                      vapply(seq_len(nrow(sess)), function(i) paste0("| ", paste(c(sess$session[i], sess$kind[i], sess$cause[i], sess$model[i],
                        vapply(sess[i, c(SESSION_TOKEN_COLUMNS, "reread_est")], tsv_cell, "")), collapse = " | "), " |"), ""))
    else "- none",
    ""
  )
  hand <- c(SUMMARY_MARKER,
            "- Keep or discard: ",
            "- Pre-mortem (would I have pulled it into Claude, and when): ",
            "- Findings routed [defect] that I judge should have been [carl] (a number; Opus as the only detector of surprises, spec 11): ",
            "- Briefings I had to ask to have unpacked (a number, spec 6.13): ")
  if (file.exists(run_paths(run_id)$summary)) {
    old <- read_lines_lenient(run_paths(run_id)$summary)
    at <- match(SUMMARY_MARKER, old)
    if (!is.na(at)) hand <- old[at:length(old)]
  }
  write_lf(c(md, hand), run_paths(run_id)$summary)
  invisible(run_paths(run_id)$summary)
}

# --- the trial profile (stage2/profile.R) -------------------------------------------------------------------------------

PROFILE_FAILED_NOTE <- "profile could not be built"

# The Stage 1 Sonnet-xhigh IMPLEMENTATION tokens per task: the mean of the two pilot values of the "Sonnet xhigh impl"
# column of RUN_SHEET.md's baseline table (millions, e.g. `| ebic_cap | 0.43-0.80M | 1.68M / 1.75M | ...`). RESULTS.md's
# "baseline" figures are these plus a 0.65M unweighted imputed review; the estimate adds its own imputed review once
# (IMPUTED_REVIEW_TOKENS: the Opus median weighted, follow-up 2026-11-02) (I1).
stage1_impl_tokens <- function(run_sheet) {
  lines <- read_lines_lenient(run_sheet)
  vapply(STAGE1_TASKS, function(task) {
    pattern <- paste0("^\\|\\s*", task, "\\s*\\|[^|]*\\|\\s*([0-9.]+)M\\s*/\\s*([0-9.]+)M\\s*\\|")
    m <- regmatches(lines, regexec(pattern, lines))
    m <- m[lengths(m) == 3L]
    if (length(m) != 1L) stop("RUN_SHEET.md: no unique implementation-token row for ", task, call. = FALSE)
    mean(as.numeric(m[[1]][2:3])) * 1e6
  }, 0)
}

# The median over the tasks of Sonnet-xhigh implementation tokens per changed line; `bughunt_lines` replaces bughunt's size.
rate_median <- function(per_task, bughunt_lines = NULL) {
  lines <- per_task$changed_lines
  if (!is.null(bughunt_lines)) lines[per_task$task == "bughunt"] <- bughunt_lines
  stats::median(per_task$baseline_tokens / lines)
}

# The Stage 1 analogy (spec 6.13): per task, the implementation tokens (stage1_impl_tokens()) and the task's size in changed
# lines, from `sizes` (data frame task, changed_lines, provenance: recorded as constants in stage2/profile.R, never parsed
# from diffs here). Returns list(per_task = data frame, tokens_per_line = the median over the tasks).
stage1_baseline <- function(run_sheet, sizes) {
  if (!all(c("task", "changed_lines", "provenance") %in% names(sizes)) || !setequal(sizes$task, STAGE1_TASKS)) {
    stop("sizes must give task, changed_lines and provenance for ", paste(STAGE1_TASKS, collapse = ", "), call. = FALSE)
  }
  tokens <- stage1_impl_tokens(run_sheet)
  per_task <- data.frame(task = STAGE1_TASKS, baseline_tokens = unname(tokens),
                         changed_lines = sizes$changed_lines[match(STAGE1_TASKS, sizes$task)],
                         provenance = sizes$provenance[match(STAGE1_TASKS, sizes$task)], stringsAsFactors = FALSE)
  per_task$tokens_per_line <- per_task$baseline_tokens / per_task$changed_lines
  list(per_task = per_task, tokens_per_line = rate_median(per_task))
}

# One table over the trial runs (a column per run), the speed of the runs together (first start to last end), and the
# Stage 1 analogy estimate per run: rate x the run's changed lines + the imputed review. Every run is profiled afresh with
# run_profile() (later sessions count; a run that did not reach done shows its status); a run whose profile errors gets a
# column saying "profile failed" with a fixed reason and does not fail the table. The estimate is given at each of the
# three Stage 1 rates (`rates`: min, median, max; the median is the point estimate of an n = 3 analogy, and the spread
# between the tasks dominates the uncertainty: final review, Fable M2) in `estimate_tokens`; bughunt's size is a second
# axis (`bughunt_rates`, `bughunt_estimate`: the median rate with bughunt at its recorded size, `recorded`, and at each of
# the named `bughunt_alternatives`).
trial_profile <- function(run_ids, run_sheet, sizes, bughunt_alternatives = numeric(),
                          projects_dir = file.path(claude_dir(), "projects", fsep = "\\")) {
  profiles <- lapply(run_ids, function(id) tryCatch(run_profile(id, projects_dir), error = function(e) NULL))
  failed <- vapply(profiles, is.null, NA)
  profiles[failed] <- lapply(run_ids[failed], function(id) list(run_id = id, status = "profile failed", profile_note = PROFILE_FAILED_NOTE))
  base <- stage1_baseline(run_sheet, sizes)
  per <- base$per_task$tokens_per_line
  rates <- c(min = min(per), median = stats::median(per), max = max(per))
  bughunt_rates <- c(recorded = base$tokens_per_line,
                     vapply(bughunt_alternatives, function(b) rate_median(base$per_task, b), 0))
  lines <- vapply(profiles, function(p) if (is.numeric(p[["changed_lines"]])) p[["changed_lines"]] else NA_real_, 0)
  estimate <- outer(lines, rates) + IMPUTED_REVIEW_TOKENS
  dimnames(estimate) <- list(run_ids, names(rates))
  bughunt_estimate <- outer(lines, bughunt_rates) + IMPUTED_REVIEW_TOKENS
  dimnames(bughunt_estimate) <- list(run_ids, names(bughunt_rates))
  tz <- function(x) as.numeric(as.POSIXct(x, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))
  ok <- profiles[!failed]
  start <- if (length(ok)) min(vapply(ok, function(p) tz(p$started), 0)) else NA_real_
  end <- if (length(ok)) max(vapply(ok, function(p) tz(p$finished), 0)) else NA_real_
  fields <- unique(unlist(lapply(profiles, names)))
  table <- data.frame(measure = fields, stringsAsFactors = FALSE)
  for (i in seq_along(profiles)) {
    table[[run_ids[i]]] <- vapply(fields, function(f) { x <- profiles[[i]][[f]]; tsv_cell(if (is.null(x)) NA else x) }, "")
  }
  at <- function(x) if (is.na(x)) NA_character_ else iso_now(as.POSIXct(x, origin = "1970-01-01", tz = "UTC"))
  list(table = table, wall_seconds_together = end - start, started = at(start), finished = at(end),
       status = stats::setNames(vapply(profiles, function(p) as.character(p[["status"]]), ""), run_ids),
       stage1 = base, rates = rates, estimate_tokens = estimate, bughunt_rates = bughunt_rates, bughunt_estimate = bughunt_estimate,
       counted_quota = stats::setNames(vapply(profiles, function(p) if (is.numeric(p[["claude_counted_quota"]])) p[["claude_counted_quota"]] else NA_real_, 0), run_ids),
       partial_usage = stats::setNames(vapply(profiles, function(p) if (is.numeric(p[["claude_calls_partial_or_missing_usage"]])) p[["claude_calls_partial_or_missing_usage"]] else NA_real_, 0), run_ids))
}

format_trial_profile <- function(x) {
  fmt <- function(v) vapply(v, function(e) if (is.na(e)) "NA" else format(round(e), big.mark = ","), "")
  est <- x$estimate_tokens
  bug <- x$bughunt_estimate
  per_run <- vapply(seq_len(nrow(est)), function(i) {
    paste0(rownames(est)[i], ": point estimate ", fmt(est[i, "median"]), " (at the lowest and highest Stage 1 rate ",
           fmt(est[i, "min"]), " and ", fmt(est[i, "max"]), ") vs counted relay quota ", fmt(x$counted_quota[[i]]), "; ",
           fmt(x$partial_usage[[i]]), " call(s) with partial or missing usage")
  }, "")
  per_run_bug <- vapply(seq_len(nrow(bug)), function(i) {
    paste0(rownames(bug)[i], ": ", paste0(colnames(bug), " ", fmt(bug[i, , drop = FALSE][1, ]), collapse = "; "))
  }, "")
  task_rate <- x$stage1$per_task
  rate_of <- function(v) task_rate$task[which.min(abs(task_rate$tokens_per_line - v))]
  bughunt_lines <- task_rate$changed_lines[task_rate$task == "bughunt"]
  not_done <- names(x$status)[x$status != "done"]
  old <- options(width = 250); on.exit(options(old), add = TRUE)       # one block of columns, not wrapped
  c(utils::capture.output(print(x$table, row.names = FALSE, right = FALSE)), "",
    sprintf("Speed, the runs together (first start to last end): %.2f h (%s to %s)", x$wall_seconds_together / 3600, x$started, x$finished),
    if (length(not_done)) paste0("  not done, so their end is where they stand: ", paste0(not_done, " (", x$status[not_done], ")", collapse = ", ")),
    "",
    "Stage 1 analogy ESTIMATE of the Claude-only baseline (tokens), not a measurement:",
    sprintf("  Sonnet-xhigh IMPLEMENTATION tokens per changed line, per Stage 1 task: %s; x the run's changed lines + the imputed review (added once)",
            paste0(task_rate$task, " ", fmt(task_rate$tokens_per_line), collapse = ", ")),
    sprintf("  the imputed review: %.2fM Opus tokens (reviewer-test median) x %g = %.2fM Sonnet-equivalents",
            IMPUTED_REVIEW_OPUS_TOKENS / 1e6, OPUS_WEIGHT, IMPUTED_REVIEW_TOKENS / 1e6),
    sprintf("  rates used: lowest %s (%s), median %s (%s) = the point estimate of an n = 3 analogy, highest %s (%s)",
            fmt(x$rates[["min"]]), rate_of(x$rates[["min"]]), fmt(x$rates[["median"]]), rate_of(x$rates[["median"]]),
            fmt(x$rates[["max"]]), rate_of(x$rates[["max"]])),
    paste0("  task size (changed lines): ", paste0(task_rate$task, " ", task_rate$changed_lines, collapse = ", ")),
    paste0("  ", per_run),
    paste0("Second axis, bughunt's size (median rate; recorded = ", bughunt_lines, " lines): ",
           paste0(names(x$bughunt_rates), " ", fmt(x$bughunt_rates), collapse = "; ")),
    paste0("  ", per_run_bug),
    "  Caveats: the Stage 1 baseline counts implementer input tokens (fresh and cache reads) only, while the relay's counted quota also counts",
    "  output and cache writes, so the two are not counted alike (against the relay); re-reading on an unknown or other model is weighted at the Opus rate;",
    "  a run's changed lines include any scratch files that reached the review repo, while the Stage 1 sizes exclude dev/ (in the relay's favour).",
    "Stop rule (Claude tokens at or above the baseline): not assessable in this trial (no Claude-only run of these tasks).")
}
