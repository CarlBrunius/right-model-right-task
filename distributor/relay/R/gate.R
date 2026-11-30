# The send gate (spec 6.5): what may leave the machine for Claude. gate_class() checks the brief's class (only `a`
# passes in Stage 2); gate_workspace(), gate_review_tree() and gate_packet() run relay/node/gate_scan.mjs, which scans
# with the opencode data guard's own identifier shapes, and map its answer to pass / hit / error. Anything the relay
# cannot read as a clear pass or hit is an error: the gate fails closed. Each call appends one row to gate.tsv (shape
# names only) and one row per hit to logs/gate_hits.tsv (file paths, never matched text; briefings point to that file
# but never quote it).
#
# Ruling I1: shape names and error texts can come from files Qwen writes, so a returned `error` is always one of
# GATE_ERRORS and a logged shape name always matches GATE_SAFE_SHAPE. Details (the scanner's stderr, R condition
# messages, paths) go only to logs/gate_stderr.log, which nothing quotes.

GATE_TSV_COLUMNS <- c("time", "run_id", "step", "class", "result", "n_hits", "shapes")
GATE_HITS_COLUMNS <- c("time", "run_id", "step", "file", "shape")
GATE_EXIT <- c(pass = 0L, hit = 1L, error = 2L)
GATE_TIMEOUT_S <- 15 * 60
GATE_SAFE_SHAPE <- "^[A-Za-z0-9_.-]{1,40}$"

# The scanner's own fixed messages (gate_scan.mjs, ERR) and the relay's. Nothing else is ever returned as `error`.
GATE_SCANNER_ERRORS <- c("bad arguments", "policy failed to load", "shapes failed to load", "allow list failed to load",
                         "file unreadable", "manifest unreadable or malformed", "manifest could not be written",
                         "tree holds a link, an unlistable folder or a path with a line break",
                         "diff holds a section header other than diff --git", "internal error")
GATE_ERRORS <- c(paste("gate scanner:", GATE_SCANNER_ERRORS), "gate scanner: error (message withheld)",
                 "brief.md changed since the run started", "class refused: only class a may be sent",
                 "packet file not found", "gate setup failed", "gate scanner did not run", "gate scanner timed out",
                 "gate scanner output unusable")

# "pass" when the brief has exactly one `class` line and its value is exactly `a`; "refused" otherwise (b, c, d, `A`,
# `"a"`, `a # note`, a repeated or empty class line, no class line). `brief` is a read_brief() result.
gate_class <- function(brief) {
  f <- brief$fields
  cls <- f[names(f) == "class"]
  if (length(cls) == 1L && identical(cls[[1]], "a")) "pass" else "refused"
}

# The class as logged in gate.tsv: the value of the single class line, or "?".
class_label <- function(brief) {
  f <- brief$fields
  cls <- f[names(f) == "class"]
  if (length(cls) != 1L) return("?")
  substr(gsub("[[:cntrl:]]+", " ", cls[[1]]), 1L, 20L)
}

# --policy / --allow for gate_scan.mjs. Without them the scanner reads the real ones (~/.claude/llm-egress-policy.json
# and the guard's allow list). RELAY_POLICY / RELAY_ALLOW are test-time overrides only: outside test mode a stray one
# would point the gate at another policy, so it is an error. In test mode the real node runs only with both set, so a
# test never reads Carl's files.
gate_policy_args <- function() {
  vars <- c(policy = "RELAY_POLICY", allow = "RELAY_ALLOW")
  set <- vapply(vars, function(v) nzchar(Sys.getenv(v)), NA)
  if (!in_test_mode()) {
    if (any(set)) {
      stop(paste(vars[set], collapse = ", "), " is set outside test mode; the gate would read another policy or allow ",
           "list. Unset it.", call. = FALSE)
    }
    return(character())
  }
  if (!nzchar(Sys.getenv("RELAY_FAKE_NODE")) && !all(set)) {
    stop("in test mode the real gate scanner runs only with RELAY_POLICY and RELAY_ALLOW pointing at temp files",
         call. = FALSE)
  }
  c(if (set[["policy"]]) c("--policy", native_path(Sys.getenv("RELAY_POLICY"))),
    if (set[["allow"]]) c("--allow", native_path(Sys.getenv("RELAY_ALLOW"))))
}

# The source repo (from the run's brief) as --trusted-session-dir (its shape names may be printed) and the run's review
# folder as --session-dir (Qwen can write its doc/identifiers.tsv: its shape names print as `withheld`; final fix A7).
gate_session_args <- function(run_id) {
  p <- run_paths(run_id)
  repo <- read_brief(p$brief)$fields$repo
  if (!is.character(repo) || length(repo) != 1L || !nzchar(repo)) stop("the run's brief names no repo", call. = FALSE)
  c("--trusted-session-dir", native_path(repo), "--session-dir", p$review)
}

empty_hits <- function() data.frame(file = character(), shape = character(), sha = character(), lf_sha = character(),
                                    stringsAsFactors = FALSE)

# A gate error: `msg` must be one of GATE_ERRORS; `detail` is written to logs/gate_stderr.log by gate_log() and never
# returned.
gate_error <- function(msg, detail = "") {
  stopifnot(msg %in% GATE_ERRORS)
  list(result = "error", hits = empty_hits(), unscannable = NA_integer_, shas = stats::setNames(character(), character()),
       error = msg, detail = detail)
}

# Read gate_scan.mjs's answer: exactly one JSON line whose status agrees with the exit code (0 pass with no hits,
# 1 hit with hits, 2 error), with safe shape names. A hit may carry "sha" and "lf_sha" (option A: 64 lowercase hex
# of the bytes scanned; a diff-section hit carries only "sha", the preamble hit neither) - a present value that is
# not 64 lowercase hex makes the output unusable. Anything else is an error; the raw output is never echoed (it
# could hold anything).
parse_gate_output <- function(status, stdout) {
  if (is.na(status)) return(gate_error("gate scanner timed out"))
  lines <- strsplit(gsub("\r", "", stdout, fixed = TRUE), "\n", fixed = TRUE)[[1]]
  lines <- lines[nzchar(trimws(lines))]
  bad <- function(why) gate_error("gate scanner output unusable", paste0("exit status ", status, ": ", why))
  if (length(lines) != 1L) return(bad(paste(length(lines), "output lines instead of one")))
  x <- tryCatch(jsonlite::parse_json(lines, simplifyVector = FALSE), error = function(e) NULL)
  one_string <- function(v) is.character(v) && length(v) == 1L && !is.na(v)
  sha_ok <- function(v) is.null(v) || (one_string(v) && grepl("^[0-9a-f]{64}$", v))
  if (!is.list(x) || !one_string(x$status) || !x$status %in% names(GATE_EXIT) || !is.list(x$hits)) {
    return(bad("not the expected JSON"))
  }
  # [[ ]] not $: "$sha" would partially match "$shape" (R's partial matching)
  hit_ok <- vapply(x$hits, function(h) is.list(h) && one_string(h[["file"]]) && one_string(h[["shape"]]) &&
                     grepl(GATE_SAFE_SHAPE, h[["shape"]]) && sha_ok(h[["sha"]]) && sha_ok(h[["lf_sha"]]), NA)
  if (!all(hit_ok)) return(bad("a hit without a file, or with an unsafe shape name or a malformed sha"))
  if (!identical(GATE_EXIT[[x$status]], as.integer(status))) return(bad(paste("the status says", x$status)))
  if (identical(x$status, "error")) {
    known <- one_string(x$error) && x$error %in% GATE_SCANNER_ERRORS
    return(gate_error(if (known) paste("gate scanner:", x$error) else "gate scanner: error (message withheld)"))
  }
  if (identical(x$status, "hit") != (length(x$hits) > 0L)) return(bad("the hits do not match the status"))
  files <- if (is.list(x$files)) x$files else list()
  if (!all(vapply(files, function(f) is.list(f) && one_string(f$file) && one_string(f$sha), NA))) {
    return(bad("a scanned file without a sha"))
  }
  unscannable <- if (is.numeric(x$unscannable) && length(x$unscannable) == 1L) as.integer(x$unscannable) else NA_integer_
  sha_col <- function(h, k) if (is.null(h[[k]])) NA_character_ else h[[k]]   # absent (or null) becomes NA
  list(
    result = x$status,
    hits = data.frame(file = vapply(x$hits, `[[`, "", "file"), shape = vapply(x$hits, `[[`, "", "shape"),
                      sha = vapply(x$hits, sha_col, "", "sha"), lf_sha = vapply(x$hits, sha_col, "", "lf_sha"),
                      stringsAsFactors = FALSE),
    unscannable = unscannable,
    shas = stats::setNames(vapply(files, `[[`, "", "sha"), vapply(files, `[[`, "", "file")),
    error = "",
    detail = ""
  )
}

# The shas a gate's hits name (option A): the unique non-NA values of the hits' sha and lf_sha columns, in the
# order met; character(0) for a hit with no shas. The driver records them in the stop record and appends them to
# state$gate_shas_seen, so the run keeps them for its whole life (Task 3 reads them).
gate_hit_shas <- function(hits) {
  s <- c(hits$sha, hits$lf_sha)
  unique(s[!is.na(s)])
}

# Append `text` to logs/gate_stderr.log under a `== <time> <step>` line (local only; nothing quotes this file).
gate_stderr_log <- function(run_id, step, text) {
  text <- gsub("\\s+$", "", paste(text, collapse = "\n"))
  if (!nzchar(text)) return(invisible())
  p <- run_paths(run_id)
  dir.create(p$logs, showWarnings = FALSE)
  write_lf(c(paste("==", iso_now(), step), text), file.path(p$logs, "gate_stderr.log"), append = TRUE)
}

# Run gate_scan.mjs with `args` (after the script path). Its stderr (the detail behind an error, a crash's stack) is
# appended to logs/gate_stderr.log. Never errors: a failure to start is a gate error.
run_gate_scan <- function(run_id, step, args) {
  p <- run_paths(run_id)
  err_file <- tempfile("relay-gate-err-")
  on.exit(unlink(err_file), add = TRUE)
  script <- file.path(relay_root(), "relay", "node", "gate_scan.mjs", fsep = "\\")
  r <- tryCatch(run_prog("node", c(script, args), wd = p$run, timeout = GATE_TIMEOUT_S, stderr = err_file),
                error = function(e) e)
  if (inherits(r, "error")) return(gate_error("gate scanner did not run", conditionMessage(r)))
  if (file.exists(err_file) && file.size(err_file) > 0) {
    gate_stderr_log(run_id, step, raw_text(readBin(err_file, "raw", file.size(err_file))))
  }
  parse_gate_output(r$status, r$stdout)
}

# One row in gate.tsv (shape names, never paths) and one row per hit in logs/gate_hits.tsv (paths); an error's detail
# goes to logs/gate_stderr.log. Tabs and line breaks in a value become spaces.
gate_log <- function(run_id, step, cls, res) {
  p <- run_paths(run_id)
  cell <- function(x) gsub("[\t\r\n]+", " ", as.character(x))
  append_tsv <- function(path, columns, rows) {
    lines <- vapply(rows, function(r) paste(cell(r), collapse = "\t"), "")
    if (!file.exists(path)) lines <- c(paste(columns, collapse = "\t"), lines)
    write_lf(lines, path, append = TRUE)
  }
  now <- iso_now()
  shapes <- paste(unique(res$hits$shape), collapse = ",")
  append_tsv(p$gate_tsv, GATE_TSV_COLUMNS, list(c(now, run_id, step, cls, res$result, nrow(res$hits), shapes)))
  if (nrow(res$hits)) {
    dir.create(p$logs, showWarnings = FALSE)
    append_tsv(file.path(p$logs, "gate_hits.tsv"), GATE_HITS_COLUMNS,
               lapply(seq_len(nrow(res$hits)), function(i) c(now, run_id, step, res$hits$file[i], res$hits$shape[i])))
  }
  if (is.character(res$detail) && length(res$detail) == 1L && nzchar(res$detail)) gate_stderr_log(run_id, step, paste0(res$error, ": ", res$detail))
  invisible(res)
}

# Any R error inside a gate call: the fixed message, the condition message as detail.
gate_setup_error <- function(e) gate_error("gate setup failed", conditionMessage(e))

# The class label of the run's brief, or "?" when it cannot be read or when brief.md no longer has the sha recorded at the
# start (state$brief_sha): a rewritten brief's class line is not logged (Task 6 re-review; final fix A7).
run_class_label <- function(run_id) {
  tryCatch({
    p <- run_paths(run_id)
    if (!identical(file_sha256(p$brief), read_state(run_id)$brief_sha)) "?" else class_label(read_brief(p$brief))
  }, error = function(e) "?")
}

# The base gate (step gate_ws): scan the review folder as made at base (tree mode) and write base_manifest.tsv
# (path<TAB>sha256 of every file). A container is a hit; an unscannable file is counted, not a hit. A stale manifest
# is removed first, so a failed scan leaves none (and every later gate that needs it errors).
gate_workspace <- function(run_id) {
  p <- run_paths(run_id)
  res <- tryCatch({
    unlink(p$manifest)
    if (file.exists(p$manifest)) stop("cannot remove the old ", p$manifest, call. = FALSE)
    run_gate_scan(run_id, "gate_ws", c("tree", p$review, "--manifest-out", p$manifest, gate_session_args(run_id),
                                       gate_policy_args()))
  }, error = gate_setup_error)
  gate_log(run_id, "gate_ws", run_class_label(run_id), res)
  res[c("result", "hits", "unscannable", "error")]
}

# Before every review or plan review (ruling T6.1): scan each file of the review folder that is new or changed since
# base_manifest.tsv; a new or changed container or unscannable file is a hit. The reviewer can read the whole folder,
# not only what the diff shows (a stray file, an ignored file, a binary).
gate_review_tree <- function(run_id, step = "review_tree") {
  p <- run_paths(run_id)
  res <- tryCatch(
    run_gate_scan(run_id, step, c("tree", p$review, "--changed-only", "--manifest", p$manifest, "--unscannable-is-hit",
                                  gate_session_args(run_id), gate_policy_args())),
    error = gate_setup_error)
  gate_log(run_id, step, run_class_label(run_id), res)
  res[c("result", "hits", "unscannable", "error")]
}

# --- Carl's answers (follow-up 2026-11-02, Part 1: a trial) --------------------------------------------------------------

ANSWER_SCANS_COLUMNS <- c("time", "run_id", "answer", "result", "n_hits", "shapes")
ANSWER_FILE_PATTERN <- "^answer-[0-9]+\\.md$"

# An answer file's name as the record shows it: its basename when it has the relay's own form (answers\answer-NN.md),
# else "?" (a path in state.json can be Qwen's under D7).
answer_label <- function(file) {
  b <- basename(native_path(as.character(file)))
  if (length(b) == 1L && !is.na(b) && grepl(ANSWER_FILE_PATTERN, b)) b else "?"
}

# Scan one of Carl's answer files with the send gate before Qwen (OpenLLM) sees it: scan_for_qwen() with step `answer`
# (files mode, the run's session dirs and policy, and an empty allow list, so no vouched sha skips the answer; no
# brief-class check either: this is not gate_packet(), and packet_gated is not touched). The result is logged with
# gate_log() (gate.tsv: shape names; logs\gate_hits.tsv: path and shape) and one row in logs\answer_scans.tsv (time,
# run id, the answer's file name, result, hit count, shape names; never text, never a full path), the record Carl judges
# the trial by. Returns list(result = pass|hit|error, hits, sha (the sha256 of the bytes scanned, or NA), error).
scan_answer <- function(run_id, file) {
  p <- run_paths(run_id)
  file <- native_path(as.character(file))
  res <- scan_for_qwen(run_id, file, "answer")
  shapes <- paste(unique(res$hits$shape[grepl(GATE_SAFE_SHAPE, res$hits$shape)]), collapse = ",")
  tryCatch({
    dir.create(p$logs, showWarnings = FALSE)
    f <- native_file(p$logs, "answer_scans.tsv")
    row <- paste(gsub("[\t\r\n]+", " ", c(iso_now(), run_id, answer_label(file), res$result, nrow(res$hits), shapes)), collapse = "\t")
    write_lf(c(if (!file.exists(f)) paste(ANSWER_SCANS_COLUMNS, collapse = "\t"), row), f, append = TRUE)
  }, error = function(e) gate_stderr_log(run_id, "answer", paste("answer_scans.tsv could not be written:", conditionMessage(e))))
  res
}

# The scan behind scan_answer() and scan_review_for_qwen(): one file the relay is about to paste into a Qwen prompt,
# through gate_scan.mjs in files mode (run_gate_scan()) under `step`, with the run's session dirs and policy and an empty
# allow list (nothing vouched is skipped), logged with gate_log() (gate.tsv: shape names; logs\gate_hits.tsv: path and
# shape; never text). A missing file is a fixed gate error; a pass needs the scanner's sha for the file. Returns
# list(result = pass|hit|error, hits, sha (of the bytes scanned, or NA), error).
scan_for_qwen <- function(run_id, file, step) {
  file <- native_path(as.character(file))
  allow <- tempfile("relay-qwen-allow-", fileext = ".tsv")
  on.exit(unlink(allow), add = TRUE)
  res <- tryCatch({
    write_lf("sha256\tpath\tadded", allow)   # the header line vouched() skips: nothing is vouched
    policy <- gate_policy_args()
    at <- match("--allow", policy)
    if (!is.na(at)) policy <- policy[-c(at, at + 1L)]
    if (!file.exists(file) || dir.exists(file)) gate_error("packet file not found", file) else
      run_gate_scan(run_id, step, c("files", gate_session_args(run_id), policy, "--allow", native_path(allow), "--", file))
  }, error = gate_setup_error)
  gate_log(run_id, step, run_class_label(run_id), res)
  sha <- if (identical(res$result, "pass") && length(res$shas) == 1L) unname(res$shas[[1]]) else NA_character_
  if (identical(res$result, "pass") && is.na(sha)) res <- gate_error("gate scanner output unusable", "no sha for the scanned file")
  list(result = res$result, hits = res$hits, sha = sha, error = res$error)
}

# The last review, scanned before a fix or plan_revise prompt pastes it (follow-up fix round 2, PROBE-R: Qwen's shell can
# plant a review and point last_review at it, and its text would reach OpenLLM unscanned). Step `review_to_qwen`. Same
# result as scan_for_qwen().
scan_review_for_qwen <- function(run_id, file) scan_for_qwen(run_id, file, "review_to_qwen")

# A review file's name as a briefing shows it: its basename when it has a form the relay writes (logs\<kind>-<n>.review.md),
# else NA (the name is then left out: a file state.json points at can be named by Qwen's shell).
REVIEW_FILE_PATTERN <- "^(plan|code|rereview|answer)-[0-9]+\\.review\\.md$"
review_label_shown <- function(file) {
  b <- basename(native_path(as.character(file)))
  if (length(b) == 1L && !is.na(b) && grepl(REVIEW_FILE_PATTERN, b)) b else NA_character_
}

# One sentence on a scan that did not pass, for Carl: the hit count and shape names (as the scanner prints them: trusted
# names, else `withheld`), or the gate's fixed error message. Never the matched text.
answer_scan_said <- function(scan) {
  if (identical(scan$result, "hit")) {
    shapes <- unique(scan$hits$shape[grepl(GATE_SAFE_SHAPE, scan$hits$shape)])
    sprintf("the send gate matched %d identifier(s) of shape(s) %s", nrow(scan$hits),
            if (length(shapes)) paste(shapes, collapse = ", ") else "none named")
  } else {
    msg <- if (is.character(scan$error) && length(scan$error) == 1L && scan$error %in% GATE_ERRORS) scan$error else "gate scanner did not run"
    sprintf("the send gate could not scan it (%s)", msg)
  }
}

# The packet gate: the run's brief.md must still have the sha recorded at the start (state$brief_sha) and class `a`
# (ruling T6.3); then `files` are scanned whole (a vouched sha is skipped) and `diff_file` (DIFF.txt, never also in
# `files`) by unified-diff sections against base_manifest.tsv. A relative path is taken from the run folder (M2).
# Returns list(result, hits, shas, error): `shas` (file -> sha256 of the bytes scanned) lets the caller re-check the
# files just before sending (ruling T8.7). The class is logged only once the brief's sha has matched (M1).
gate_packet <- function(run_id, step, files, diff_file = NULL) {
  p <- run_paths(run_id)
  if (!is.character(step) || length(step) != 1L || is.na(step) || !nzchar(step)) stop("step must be one string", call. = FALSE)
  cls <- "?"
  res <- tryCatch({
    if (!identical(file_sha256(p$brief), read_state(run_id)$brief_sha)) {
      gate_error("brief.md changed since the run started")
    } else {
      cls <- run_class_label(run_id)
      if (!identical(gate_class(read_brief(p$brief)), "pass")) {
        gate_error("class refused: only class a may be sent", paste0("class '", cls, "'"))
      } else {
        files <- as.character(files)
        if (anyNA(files)) stop("files contains NA", call. = FALSE)
        if (!is.null(diff_file) && (!is.character(diff_file) || length(diff_file) != 1L || is.na(diff_file))) {
          stop("diff_file must be NULL or one path", call. = FALSE)
        }
        at_run <- function(x) native_path(ifelse(is_absolute_path(x), x, file.path(p$run, x)))
        files <- at_run(files)
        if (!is.null(diff_file)) diff_file <- at_run(diff_file)
        targets <- c(files, diff_file)
        missing <- targets[!file.exists(targets) | dir.exists(targets)]
        if (!length(targets)) {
          gate_error("gate setup failed", "nothing to scan: no files and no diff")
        } else if (length(missing)) {
          gate_error("packet file not found", missing[1])
        } else {
          run_gate_scan(run_id, step, c("files", gate_session_args(run_id), gate_policy_args(),
                                        if (!is.null(diff_file)) c("--diff", diff_file, "--manifest", p$manifest),
                                        "--", files))
        }
      }
    }
  }, error = gate_setup_error)
  gate_log(run_id, step, cls, res)
  res[c("result", "hits", "shas", "error")]
}
