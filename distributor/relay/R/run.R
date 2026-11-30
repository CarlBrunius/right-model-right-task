# The run folder: new_run(), state.json (read_state / write_state / update_state), runs.tsv (log_row), the driver
# log (log_event) and spec versions (newest_spec). Every file written for a model or a parser is UTF-8 with LF
# line endings through write_lf() (ruling A3).

RUNS_COLUMNS <- c("run_id", "step", "label", "attempt", "role", "model", "session", "rc", "seconds", "queue_wait_s",
                  "input", "cache_write", "cache_read", "output", "reasoning", "turns", "outcome", "counted", "note")

# Every field of state.json (plan "Shared names" plus ruling T3.2; driver_created: the driver process's create time,
# ruling T11.9; base_unscannable: the base gate's count of files it could not scan, for the done briefing, T11.12;
# outside_chain: the chain record of the outside world's stop tier, checks.R chain_of(), final review F1;
# review_void: TRUE from a run_control detection until the relay writes a new review, checks.R void_run_evidence();
# answer_shas: the sha256 each answer file had when the send gate passed it, named by the file's path, gate.R
# scan_answer(); follow-up 2026-11-02, Part 1; carl_answers: the sha256 of each answer file as Carl's `continue` passed
# it, named by the file's path, written only by commands.R answer_continue_check(): what a fresh review may be given as
# Carl's, review.R carl_answers_recorded(); dry-run fix 6, round 1; approved_plan_review: the review file whose approval
# started the current implementation, set by next_step() at plan_review -> implement: its Minor points go into the code
# review's packet and the done briefing, second final review C2; gate_shas_seen: the shas every gate hit of this run
# named, unique and never cleared (option A, Task 2; the driver appends at every gate stop, character(0) here)).
# A state without exactly these is refused.
STATE_FIELDS <- c("run_id", "brief", "brief_sha", "plan_stage", "step", "status", "plan_version", "fix_round",
                  "plan_revisions", "bonus", "has_code", "qwen_plan_session", "qwen_session", "review_session",
                  "last_review_commit", "last_review", "base_counts", "fingerprints", "active_seconds",
                  "briefing_count", "stop", "pending_answer", "answers_for_qwen", "driver_pid", "created", "updated",
                  "push_dirs", "outside_warnings", "plan_files", "base_sha", "tree_gated_head", "packet_gated",
                  "driver_created", "base_unscannable", "outside_chain", "review_void", "answer_shas", "carl_answers",
                  "approved_plan_review", "gate_shas_seen")

# Character-vector fields: an empty JSON array reads back as list(), which must be character(0).
STATE_CHARACTER_FIELDS <- c("answers_for_qwen", "push_dirs", "outside_warnings", "gate_shas_seen")

iso_now <- function(now = Sys.time()) format(now, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

native_file <- function(dir, name) file.path(dir, name, fsep = "\\")

# --- writing text ---------------------------------------------------------------------------------------------

# Write `text` (elements joined by newlines) as UTF-8 with LF endings and one final newline. CR and CRLF in the
# text become LF. append = TRUE adds to the file. bom = TRUE starts a new file with the UTF-8 byte-order mark (for a
# script Windows PowerShell 5.1 runs: without it, it reads the file as ANSI). Writes bytes, never through a text-mode
# connection.
write_lf <- function(text, path, append = FALSE, bom = FALSE) {
  text <- as.character(text)
  if (anyNA(text)) stop("write_lf: text contains NA", call. = FALSE)
  text <- gsub("\r\n?", "\n", paste(enc2utf8(text), collapse = "\n"))
  if (nzchar(text) && !endsWith(text, "\n")) text <- paste0(text, "\n")
  con <- file(path, if (append) "ab" else "wb")
  on.exit(close(con), add = TRUE)
  writeBin(c(if (isTRUE(bom) && !append) as.raw(c(0xEF, 0xBB, 0xBF)), charToRaw(text)), con)
  invisible(path)
}

# Replace `path` by `text` all at once: write a temporary file next to it, then rename it over the target. A
# reader (or antivirus) holding the target open makes the rename fail on Windows, so it is retried `tries` times,
# `wait_s` apart. The temporary file is always removed; after the last failure the old file is still intact.
# `rename` is a parameter only so that a test can make it fail.
write_atomic <- function(text, path, rename = file.rename, tries = 5L, wait_s = 0.2) {
  tmp <- tempfile(paste0(basename(path), ".tmp-"), tmpdir = dirname(path))
  on.exit(unlink(tmp), add = TRUE)   # registered first: a failure while writing the temporary file leaves none behind
  write_lf(text, tmp)
  reason <- "rename returned FALSE"
  for (attempt in seq_len(tries)) {
    done <- withCallingHandlers(isTRUE(rename(tmp, path)), warning = function(w) {
      reason <<- conditionMessage(w)
      invokeRestart("muffleWarning")
    })
    if (done) return(invisible(path))
    if (attempt < tries) Sys.sleep(wait_s)
  }
  stop("could not replace ", path, " after ", tries, " attempts (is another program holding it open?): ", reason,
       call. = FALSE)
}

# The SHA-256 of a file's bytes, as 64 lower-case hex characters (R's own tools::sha256sum, so no program is started).
file_sha256 <- function(path) {
  if (!file.exists(path) || dir.exists(path)) stop("file not found: ", path, call. = FALSE)
  sha <- unname(tools::sha256sum(path))
  if (is.na(sha) || !grepl("^[0-9a-f]{64}$", sha)) stop("could not hash ", path, call. = FALSE)
  sha
}

# --- state.json ------------------------------------------------------------------------------------------------

read_state <- function(run_id, tries = 5L, wait_s = 0.2) {
  path <- run_paths(run_id)$state
  if (!file.exists(path)) stop("no state.json for run ", run_id, " (", path, ")", call. = FALSE)
  st <- NULL
  for (attempt in seq_len(tries)) {   # a writer renaming the file at this moment can make a read fail briefly
    # Windows refuses the open during that rename with a "Permission denied" warning before the error; the retry
    # handles it, so that warning is muffled (Task 13 review, M9). Any other warning passes.
    st <- tryCatch(
      withCallingHandlers(
        jsonlite::fromJSON(paste(read_text_lines(path), collapse = "\n"), simplifyVector = TRUE,
                           simplifyDataFrame = FALSE, simplifyMatrix = FALSE),
        warning = function(w) if (grepl("Permission denied", conditionMessage(w), fixed = TRUE)) invokeRestart("muffleWarning")),
      error = function(e) e)
    if (!inherits(st, "error")) break
    if (attempt < tries) Sys.sleep(wait_s)
  }
  if (inherits(st, "error")) stop("cannot read ", path, ": ", conditionMessage(st), call. = FALSE)
  for (field in STATE_CHARACTER_FIELDS) {
    if (is.list(st[[field]]) && !length(st[[field]])) st[[field]] <- character(0)
  }
  st
}

# Write a complete state (atomically, `updated` set). Only new_run() writes a whole state; every later change goes
# through update_state(), so that no step writes back a copy it read earlier.
write_state <- function(run_id, st) {
  p <- run_paths(run_id)
  if (!identical(st$run_id, run_id)) stop("write_state: state$run_id (", format(st$run_id), ") is not ", run_id, call. = FALSE)
  extra <- setdiff(names(st), STATE_FIELDS)
  missing <- setdiff(STATE_FIELDS, names(st))
  if (length(extra) || length(missing)) {
    stop("write_state: state fields differ from the shared list; unknown: ", paste(extra, collapse = ", "),
         "; missing: ", paste(missing, collapse = ", "), call. = FALSE)
  }
  st$updated <- iso_now()
  json <- jsonlite::toJSON(st[STATE_FIELDS], auto_unbox = TRUE, null = "null", na = "null", pretty = TRUE,
                           digits = NA)
  write_atomic(as.character(json), p$state)
  invisible(st)
}

# Read-modify-write of named fields; returns the state as stored. `run_id` and `updated` cannot be set. Not safe
# against two processes updating at the same instant (the driver is the only writer while it runs; commands that
# write while it is stopped use this too).
update_state <- function(run_id, ...) {
  new <- list(...)
  if (!length(new)) stop("update_state: nothing to update", call. = FALSE)
  if (is.null(names(new)) || any(!nzchar(names(new)))) stop("update_state: every field must be named", call. = FALSE)
  bad <- setdiff(names(new), setdiff(STATE_FIELDS, c("run_id", "updated")))
  if (length(bad)) stop("update_state: unknown or read-only field(s): ", paste(bad, collapse = ", "), call. = FALSE)
  if (anyDuplicated(names(new))) stop("update_state: a field is given twice", call. = FALSE)
  st <- read_state(run_id)
  for (field in names(new)) st[field] <- list(new[[field]])   # `<- list(NULL)` keeps the field, with value NULL
  write_state(run_id, st)
  read_state(run_id)
}

# --- runs.tsv and the driver log --------------------------------------------------------------------------------

# Append one row to runs.tsv (header written first time). `row` is a named list; its names must be RUNS_COLUMNS,
# each value one scalar (or NULL/NA); missing columns are NA; tabs and newlines in a value become spaces.
log_row <- function(run_id, row) {
  p <- run_paths(run_id)
  if (!is.list(row) || is.null(names(row)) || any(!nzchar(names(row)))) stop("log_row: row must be a named list", call. = FALSE)
  bad <- setdiff(names(row), RUNS_COLUMNS)
  if (length(bad)) stop("log_row: not a RUNS_COLUMNS name: ", paste(bad, collapse = ", "), call. = FALSE)
  if (anyDuplicated(names(row))) stop("log_row: a column is given twice", call. = FALSE)
  cell <- function(col) {
    v <- row[[col]]
    if (is.null(v)) return("NA")
    if (length(v) != 1L) stop("log_row: column ", col, " must have exactly one value", call. = FALSE)
    if (is.na(v)) return("NA")
    v <- if (is.numeric(v)) format(v, digits = 15, scientific = FALSE, trim = TRUE) else as.character(v)
    gsub("[\t\r\n]+", " ", v)
  }
  line <- paste(vapply(RUNS_COLUMNS, cell, ""), collapse = "\t")
  if (!file.exists(p$runs_tsv)) line <- c(paste(RUNS_COLUMNS, collapse = "\t"), line)
  write_lf(line, p$runs_tsv, append = TRUE)
}

# Append a timestamped line (`<UTC time> <msg>`) to the run's driver log.
log_event <- function(run_id, msg) {
  p <- run_paths(run_id)
  if (!is.character(msg) || length(msg) != 1L || is.na(msg)) stop("log_event: msg must be one string", call. = FALSE)
  write_lf(paste(iso_now(), gsub("[\r\n]+", " ", msg)), p$driver_log, append = TRUE)
}

# --- spec versions ------------------------------------------------------------------------------------------------

# The newest numbered file `<prefix>-v<k>.md` in `dir` (numerically: v10 is newer than v9), or NULL. The one helper for
# spec and plan versions.
newest_numbered <- function(dir, prefix) {
  files <- list.files(dir, pattern = paste0("^", prefix, "-v[0-9]+\\.md$"))
  if (!length(files)) return(NULL)
  k <- as.numeric(sub(paste0("^", prefix, "-v([0-9]+)\\.md$"), "\\1", files))
  native_file(dir, files[which.max(k)])
}

# The path of the highest-numbered spec\spec-v<k>.md; an error when there is none.
newest_spec <- function(run_id) {
  p <- run_paths(run_id)
  f <- newest_numbered(p$spec, "spec")
  if (is.null(f)) stop("no spec-v<k>.md in ", p$spec, call. = FALSE)
  f
}

# --- new_run --------------------------------------------------------------------------------------------------------

# `<brief id>-<yyyymmdd>T<HHMM>`. The `T` keeps the id out of the Swedish personnummer shape (digits, optional
# dash, four digits) that the opencode data guard blocks in tool output: a dash form of one run's date and time
# passed its Luhn check and blocked every output naming the run folder (dry-run fix 5). Vectorised over `now`.
run_id_base <- function(brief_id, now) paste0(brief_id, "-", format(now, "%Y%m%dT%H%M"))

# Create a run from a brief: validate it (any problem is an error and nothing is created), claim a folder
# `WORK\<id>-<yyyymmdd>T<HHMM>` (`-2`, `-3` ... appended when the name is taken: creating the folder is the claim),
# lay out the run folder, copy the brief to brief.md, write spec\spec-v1.md, and write the first state
# (step gate_ws). Returns the run id. `now` is a parameter so a test can pin the minute.
new_run <- function(brief_path, now = Sys.time()) {
  b <- read_brief(brief_path)
  problems <- validate_brief(b)
  if (length(problems)) {
    stop("the brief is not valid:\n", paste0("  - ", problems, collapse = "\n"), call. = FALSE)
  }
  f <- b$fields
  spec_lines <- if (identical(f$spec, "below")) {
    b$body
  } else {
    read_text_lines(if (is_absolute_path(f$spec)) f$spec else file.path(f$repo, f$spec))
  }

  dir.create(work_root(), recursive = TRUE, showWarnings = FALSE)
  base_id <- run_id_base(f$id, now)
  claimed <- NULL
  for (n in seq_len(999L)) {
    id <- if (n == 1L) base_id else paste0(base_id, "-", n)
    p <- run_paths(id)
    if (dir.create(p$run, showWarnings = FALSE)) { claimed <- id; break }
    if (!dir.exists(p$run)) stop("cannot create the run folder ", p$run, call. = FALSE)
  }
  if (is.null(claimed)) stop("no free run id for ", base_id, " after 999 attempts", call. = FALSE)
  id <- claimed
  ok <- FALSE
  on.exit(if (!ok) unlink(p$run, recursive = TRUE), add = TRUE)   # no half-made run folder is left behind

  for (d in c("ws", "review", "rlib", "tmp", "spec", "logs", "briefings", "answers", "plan")) {
    if (!dir.create(p[[d]], showWarnings = FALSE)) stop("cannot create ", p[[d]], call. = FALSE)
  }
  write_lf(b$lines, p$brief)
  write_lf(spec_lines, native_file(p$spec, "spec-v1.md"))

  now_iso <- iso_now(now)
  write_state(id, list(
    run_id = id, brief = p$brief, brief_sha = file_sha256(p$brief), plan_stage = identical(f$plan_stage, "yes"),
    step = "gate_ws", status = "running", plan_version = 0L, fix_round = 0L, plan_revisions = 0L,
    bonus = list(revise = 0L, hours = 0L), has_code = FALSE, qwen_plan_session = NULL, qwen_session = NULL,
    review_session = NULL, last_review_commit = NULL, last_review = NULL, base_counts = NULL, fingerprints = NULL,
    active_seconds = 0, briefing_count = 0L, stop = NULL, pending_answer = NULL, answers_for_qwen = character(0),
    driver_pid = NULL, created = now_iso, updated = now_iso, push_dirs = NULL, outside_warnings = character(0),
    plan_files = 0L, base_sha = NULL, tree_gated_head = NULL, packet_gated = NULL, driver_created = NULL,
    base_unscannable = NULL, outside_chain = NULL, review_void = NULL, answer_shas = NULL, carl_answers = NULL,
    approved_plan_review = NULL, gate_shas_seen = character(0)
  ))
  ok <- TRUE
  id
}
