# The review step: what Claude (Opus) is given and how its answer is read. write_packet() builds the packet folder
# (the files the reviewer reads from its working folder), run_review() gates it, calls claude and turns the review into
# an event, parse_review() reads the review text.
#
# What may reach Claude (spec 6.5, rulings T9.1, T9.7, T9.8): the prompt is a relay template filled only with paths the
# relay made. Everything Qwen wrote (its report, PLAN.md, file contents, the diff) reaches Claude only as a file of
# the packet, and every file of the packet is gated (gate_review_tree(), then gate_packet() over what is on disk) before
# the call, with the gate's shas re-checked inside the machine-wide lock (claude_call(packet_sha = )).
# Error text and scanner stderr never go into a return value, a state field or the driver log (rulings T9.2, R3).

REVIEW_KINDS <- c("plan", "code", "rereview", "answer")
# From least to most strict; the effective verdict is the strictest of the stated one and the routing tags.
REVIEW_VERDICTS <- c("approved", "needs_fixes", "revise_plan", "needs_carl")
REVIEW_PROMPTS <- c(plan = "review_plan", code = "review_code", rereview = "rereview", answer = "rereview_answer")
# Stage 1's message for an implementer session that ended without a final message (qwen_round.sh:107).
REVIEW_NO_REPORT <- "(no report: the implementer session ended without a final message)"
# The verdict line may be wrapped in bold or backticks; a finding is a list item (-, *, +, 1. or 1)) starting with its
# tag, in any case, also bold or in backticks. Reading more forms only ever adds review (a stricter verdict).
REVIEW_VERDICT_LINE <- "^\\s*[*`]*VERDICT:[*`]*\\s*[*`]*(approved|needs_fixes|revise_plan|needs_carl)[*`]*\\s*$"
REVIEW_FINDING_LINE <- "^\\s*([-*+]|[0-9]+[.)])\\s*[*`]*\\[(defect|plan|carl)\\]"
REVIEW_CAUSE_LINE <- "^\\s*[*`_]*Cause:[*`_]*\\s*[*`_]*(anyway|relay)[*`_]*\\s*$"
# A finding's severity (trial fix 7; finding_severity()). Its position: the first word after the tag (and the tag's
# closing bold or backticks), itself perhaps bold, italic (`*` or `_`), in brackets or after `Severity:`
# (REVIEW_SEVERITY). Minor is read the other way round from a list of hedges (fix round 2): the word counts as Minor only
# when (1) what is glued to it, up to the next white space, is at most closing markup and one `.`, `,`, `:`, `;` or dash,
# ASCII, en or em (REVIEW_SEVERITY_END: so not `Minority`, `Minor_ish`, `minor.R:3`, `Minor-1`, `Minor?`, `Minor+`,
# `Minor|Important`), and (2) the rest of the finding's first line names no other grade and no upward hedge (higher,
# worse, blocking; fix round 3), says no "at least" or "or more" and has no `?` (REVIEW_NOT_ONLY_MINOR). A word counts
# when no letter touches it, so `Minor-Important` (any dash), `Minor&Important` and `minor/high` fail; "non-" before a
# word excuses it (`non-blocking`). The first line is the tag's own line plus its indented continuation lines
# (finding_first_line(): a hard-wrapped finding; fix round 3). Accepted cost, on the safe side: a real Minor finding whose
# first line uses such a word as prose ("an important edge case", "higher memory use") is unreadable too, which costs a
# fix round, never a wrong approval. Anything unreadable never counts as Minor.
REVIEW_SEVERITY <- "^[*`_]*\\s*[*`_(\\[]*\\s*(?:severity\\s*:\\s*)?[*`_]*\\s*(critical|important|minor)"
REVIEW_SEVERITY_END <- paste0("^[*`_)\\]]*[.,:;", intToUtf8(c(0x2013L, 0x2014L)), "-]?[*`_)\\]]*$")   # en and em dash, ASCII source
REVIEW_NOT_ONLY_MINOR <- paste0("(?<!\\p{L})(?<!non-)(?:critical|important|major|moderate|medium|high|higher|severe|serious|",
                                "significant|blocker|blocking|worse|at\\s+least|or\\s+more)(?!\\p{L})|\\?")
# A list item's marker after its indentation (a sub-item or a new finding), and a heading.
REVIEW_LIST_ITEM <- "^\\s*([-*+]|[0-9]+[.)])\\s"
REVIEW_HEADING <- "^\\s*#"

# The line numbers of finding `i`'s first line: line i and the lines right after it that continue it, i.e. that are
# indented deeper than line i and are neither blank, a list item (REVIEW_LIST_ITEM: a sub-item or a new finding), a
# heading nor a verdict line. A sub-item always starts with a list marker, so it ends the first line and is never read
# into it; a blank line, a line at or left of the finding's indent or a heading end it too.
finding_first_line <- function(lines, i) {
  ind <- function(x) nchar(sub("^(\\s*).*$", "\\1", x))
  j <- i
  while (j < length(lines)) {
    nxt <- lines[j + 1L]
    if (!nzchar(trimws(nxt)) || ind(nxt) <= ind(lines[i]) || grepl(REVIEW_LIST_ITEM, nxt) || grepl(REVIEW_HEADING, nxt) ||
        grepl(REVIEW_VERDICT_LINE, nxt)) break
    j <- j + 1L
  }
  i:j
}

# The severity of one finding: `rest` is its first line after the tag (continuation lines joined by a space). "critical", "important" or "minor" (Minor only by
# the rule above), else NA (unreadable).
finding_severity <- function(rest) {
  m <- regmatches(rest, regexec(REVIEW_SEVERITY, rest, ignore.case = TRUE, perl = TRUE))[[1]]
  if (length(m) != 2L) return(NA_character_)
  word <- tolower(m[[2]])
  if (!identical(word, "minor")) return(word)
  after <- substring(rest, nchar(m[[1]]) + 1L)
  glued <- sub("^(\\S*).*$", "\\1", after, perl = TRUE)   # what is glued to the word, up to the next white space
  if (!grepl(REVIEW_SEVERITY_END, glued, perl = TRUE) || grepl(REVIEW_NOT_ONLY_MINOR, after, ignore.case = TRUE, perl = TRUE)) {
    return(NA_character_)
  }
  "minor"
}

# --- reading a review -------------------------------------------------------------------------------------------------

# list(verdict, tags, briefing, cause, valid, minor) from the review text. `verdict` is the effective one: the strictest
# of the last line `VERDICT: <value>` and the routing tags (any [carl] finding is needs_carl, else any [plan]
# revise_plan, else any [defect] needs_fixes): more review, never less. One exception (trial fix 7, with two keys since
# the second final review, C1): when the stated verdict is approved, there is at least one finding, every finding is a
# [defect] or [plan] of severity Minor (finding_severity()) and there is no [carl], the verdict stays approved: the
# reviewer approved and the tags agree. A stated needs_fixes, revise_plan or needs_carl is never lowered, so a finding the
# reader cannot see (written outside a list item) can cost a round, never give an approval the reviewer did not.
# `minor` holds those Minor [defect] and [plan] findings, each as its list item with the lines below it that are
# blank or indented deeper (a finding's sub-items), trailing blank lines cut; character(0) when there are none. It is
# filled whatever the verdict; the relay passes it on only after such an approval. `tags` counts finding lines only (a
# list item starting `- [defect]`, `- [plan]` or `- [carl]`, see REVIEW_FINDING_LINE); a tag in prose is not a finding.
# `briefing` is the text of the `## Briefing for Carl` section (to the next heading of level 1 or 2, or the verdict
# line), NA when absent or empty; `cause` is the section's `Cause: anyway|relay` line (also bold or in backticks), relay
# when there is none. `valid` is FALSE without a verdict line (verdict is then NA).
parse_review <- function(text) {
  if (!is.character(text) || anyNA(text)) stop("parse_review: text must be character", call. = FALSE)
  lines <- gsub("\r", "", strsplit(paste(text, collapse = "\n"), "\n", fixed = TRUE)[[1]], fixed = TRUE)

  said <- grep(REVIEW_VERDICT_LINE, lines)
  stated <- if (length(said)) sub(REVIEW_VERDICT_LINE, "\\1", lines[max(said)]) else NA_character_

  found <- regmatches(lines, regexec(REVIEW_FINDING_LINE, lines, ignore.case = TRUE))
  tag <- vapply(found, function(m) if (length(m) == 3L) tolower(m[[3]]) else NA_character_, "")
  tags <- c(defect = sum(tag %in% "defect"), plan = sum(tag %in% "plan"), carl = sum(tag %in% "carl"))
  forced <- if (tags[["carl"]] > 0L) "needs_carl" else if (tags[["plan"]] > 0L) "revise_plan" else
    if (tags[["defect"]] > 0L) "needs_fixes" else "approved"
  # The severity of each finding line (NA for other lines and for an unreadable severity).
  severity <- vapply(seq_along(lines), function(i) {
    if (is.na(tag[i])) return(NA_character_)
    first <- finding_first_line(lines, i)   # the tag's line and its continuation lines (fix round 3)
    finding_severity(paste(c(substring(lines[i], nchar(found[[i]][[1]]) + 1L), trimws(lines[first[-1]])), collapse = " "))
  }, "")
  is_minor <- !is.na(tag) & tag %in% c("defect", "plan") & severity %in% "minor"
  minor_only <- any(!is.na(tag)) && tags[["carl"]] == 0L && all(is_minor[!is.na(tag)])
  verdict <- if (is.na(stated)) NA_character_ else if (minor_only && identical(stated, "approved")) "approved" else
    REVIEW_VERDICTS[max(match(c(stated, forced), REVIEW_VERDICTS))]
  indent <- function(x) nchar(sub("^(\\s*).*$", "\\1", x))
  minor <- vapply(which(is_minor), function(i) {
    j <- i
    while (j < length(lines) && (!nzchar(trimws(lines[j + 1L])) || indent(lines[j + 1L]) > indent(lines[i])) &&
           !grepl(REVIEW_VERDICT_LINE, lines[j + 1L])) j <- j + 1L
    block <- lines[i:j]
    while (length(block) > 1L && !nzchar(trimws(block[length(block)]))) block <- block[-length(block)]
    paste(block, collapse = "\n")
  }, "")

  briefing <- NA_character_; cause <- "relay"
  start <- grep("^\\s*##\\s+Briefing for Carl\\s*:?\\s*$", lines, ignore.case = TRUE)
  if (length(start)) {
    rest <- if (start[1] < length(lines)) lines[(start[1] + 1L):length(lines)] else character()
    ends <- which(grepl("^\\s*#{1,2}\\s", rest) | grepl(REVIEW_VERDICT_LINE, rest))
    body <- if (length(ends)) rest[seq_len(ends[1] - 1L)] else rest
    text_in <- trimws(paste(body, collapse = "\n"))
    if (nzchar(text_in)) briefing <- text_in
    said_cause <- grep(REVIEW_CAUSE_LINE, body, ignore.case = TRUE)
    if (length(said_cause)) cause <- tolower(sub(REVIEW_CAUSE_LINE, "\\1", body[max(said_cause)], ignore.case = TRUE))
  }
  list(verdict = verdict, tags = tags, briefing = briefing, cause = cause, valid = !is.na(stated), minor = minor)
}

# The Minor findings a review approved with (trial fix 7): parse_review()'s `minor` when its effective verdict is
# approved, else character(0) (a review that sends the work back carries all its findings anyway).
approved_minor_points <- function(text) {
  r <- parse_review(text)
  if (identical(r$verdict, "approved")) r$minor else character()
}

# --- the packet -------------------------------------------------------------------------------------------------------

# The Qwen messages of the run's code rounds (implement, fix, and the retries of those), or of its last plan round
# (plan or revise, with the retry after it), as the lines of REPORT.md. Read from the runs.tsv rows the relay wrote
# (role qwen): one call is the row with attempt 1 and its continuations; its report is its final message
# (logs\<label>.report.md), or, for a call with continuations, each attempt's under `### Attempt <k>` (final review I5).
# A retry belongs to the stage of the call it retries. Stage 1's layout
# (qwen_round.sh:102-107): the first report, then `## Report after the automated-check retry`, then one
# `## Fix round <n> report` per fix round. The Sonnet takeover's call (role sonnet, step sonnet; its final message saved
# by the driver as logs\<label>.report.md) is a code call too: `## Sonnet takeover report` (ruling T11.16). A missing or
# empty report is REVIEW_NO_REPORT.
packet_report_lines <- function(run_id, kind) {
  p <- run_paths(run_id)
  rows <- if (file.exists(p$runs_tsv)) {
    utils::read.delim(p$runs_tsv, quote = "", comment.char = "", colClasses = "character", na.strings = "NA",
                      stringsAsFactors = FALSE)
  }
  steps <- c("plan", "revise", "implement", "fix", "retry")
  q <- if (is.null(rows)) NULL else rows[(rows$role %in% "qwen" & rows$step %in% steps) |
                                           (rows$role %in% "sonnet" & rows$step %in% "sonnet"), , drop = FALSE]
  if (is.null(q) || !nrow(q)) return(REVIEW_NO_REPORT)
  call_no <- cumsum(q$attempt == "1")
  q <- q[call_no > 0L, , drop = FALSE]; call_no <- call_no[call_no > 0L]
  if (!nrow(q)) return(REVIEW_NO_REPORT)
  calls <- lapply(split(seq_len(nrow(q)), call_no), function(i) list(step = q$step[i[1]], labels = q$label[i]))
  report_of <- function(label) {
    # the label comes from a file in the run folder: only a plain name is followed
    if (is.na(label) || !grepl("^[A-Za-z0-9][A-Za-z0-9._-]*$", label)) return(REVIEW_NO_REPORT)
    x <- read_lines_lenient(native_file(p$logs, paste0(label, ".report.md")))
    if (any(nzchar(trimws(x)))) x else REVIEW_NO_REPORT
  }
  # One call's text: its report, or, for a call with continuations, every attempt's report under `### Attempt <k>`, so a
  # question asked in an earlier attempt is not lost (final review, Opus I5).
  report <- function(labels) {
    if (length(labels) == 1L) return(report_of(labels))
    unlist(lapply(seq_along(labels), function(k) c(if (k > 1L) "", sprintf("### Attempt %d", k), "", report_of(labels[k]))))
  }
  # A retry serves either stage (qwen.R), so it takes the stage of the call before it in runs.tsv order.
  stage <- character(length(calls)); previous <- "code"
  for (k in seq_along(calls)) {
    stage[k] <- if (identical(calls[[k]]$step, "retry")) previous else
      if (calls[[k]]$step %in% c("plan", "revise")) "plan" else "code"
    previous <- stage[k]
  }
  mine <- which(stage == (if (identical(kind, "plan")) "plan" else "code"))
  if (identical(kind, "plan") && length(mine)) {      # the last plan or revise call and the retries after it
    first_calls <- mine[!vapply(calls[mine], function(cl) identical(cl$step, "retry"), NA)]
    mine <- mine[mine >= max(first_calls)]
  }
  if (!length(mine)) return(REVIEW_NO_REPORT)
  calls <- calls[mine]
  out <- character(); fix_n <- 0L; impl_n <- 0L
  for (cl in calls) {
    heading <- if (identical(cl$step, "retry")) "## Report after the automated-check retry" else
      if (identical(cl$step, "sonnet")) "## Sonnet takeover report" else
      if (identical(cl$step, "fix")) { fix_n <- fix_n + 1L; sprintf("## Fix round %d report", fix_n) } else {
        impl_n <- impl_n + 1L; if (impl_n > 1L) sprintf("## Implementation round %d report", impl_n)
      }
    out <- c(out, if (length(out)) "", if (!is.null(heading)) c(heading, ""), report(cl$labels))
  }
  out
}

# The result lines of the newest logs\<label>.checks.txt (run_checks() wrote it: names and counts only), without its
# stray line (CHECKS.md lists the stray files afresh); character(0) when none exists.
latest_checks_lines <- function(run_id) {
  logs <- run_paths(run_id)$logs
  f <- list.files(logs, pattern = "\\.checks\\.txt$", full.names = TRUE)
  if (!length(f)) return(character())
  f <- f[order(file.mtime(f), f, decreasing = TRUE)][1]
  x <- read_lines_lenient(f)
  x[!startsWith(x, "stray ")]
}

# The `paths` ("/" separators) of a governed source (state$push_dirs set) whose top-level entry is neither a push_dir nor
# one of the guard's exceptions (compared case-insensitively); character(0) for an ungoverned source. One definition for
# the packet (write_packet) and the briefings (briefing.R): what the reviewer must not see, a briefing must not name.
outside_push_dirs <- function(st, paths) {
  if (is.null(st$push_dirs)) return(character())
  paths[!tolower(sub("/.*$", "", paths)) %in% c(tolower(st$push_dirs), GUARD_EXCEPTIONS)]
}

# The paths changed in the review repo between `from` ("base" is its root commit, else a commit) and `to_sha`.
review_changed_paths <- function(run_id, from, to_sha) {
  p <- run_paths(run_id)
  from_sha <- if (identical(from, "base")) git_one(p$review, c("rev-list", "--max-parents=0", to_sha)) else
    git_one(p$review, c("rev-parse", "--verify", "--quiet", paste0(from, "^{commit}")))
  git_z(p$review, c("diff", "--name-only", "-z", "--no-renames", "--no-ext-diff", from_sha, to_sha, "--"))
}

# The snapshots of an edit in the clone made outside the relay's rounds: carl-<n>, which drive_loop() takes before a
# review or takeover step resumed after a stop, and before-sonnet-<n>, which step_sonnet() takes when the clone changed
# after the review snapshot with no stop in between (an edit made while that review call ran; dry-run fix 4, round 2).
OUTSIDE_EDIT_SNAPSHOT_PATTERN <- "^(carl|before-sonnet)-[0-9]+$"
STOPPED_EDIT_SENTENCE <- paste("The clone changed after the last review outside the relay's rounds (an edit made while the run was stopped",
                               "or while a review ran): %d file(s). Review these changes too.")
# The answer review resumes the session that asked Carl, whose fixed prompt only points at ANSWER.md; an edit made in the
# clone while the run was stopped is in that packet's DIFF.txt and CHECKS.md, and this relay-written note (a count and file
# names only) tells the reviewer to review it, so that the approval which moves last_review_commit past the edit is one
# that was told of it (second final review B1, Opus I2). character(0) when there is no such edit.
STOPPED_EDIT_ANSWER_NOTE <- paste("The clone changed while the run was stopped: %d file(s), counted in %s/CHECKS.md; the diff is in",
                                  "%s/DIFF.txt (since the starting code). Review those changes as part of this answer, before your verdict.")
stopped_edit_answer_note <- function(edits, packet) {
  if (!isTRUE(edits > 0L)) return(character())
  c("", sprintf(STOPPED_EDIT_ANSWER_NOTE, as.integer(edits), packet, packet))
}

# How many files changed in the clone outside the relay's rounds, for CHECKS.md (dry-run fix 4). 0 unless
# state$last_review_commit is recorded. The commits after the last reviewed one (first parent, from `head` back to it, or
# to the root when it is not an ancestor) are cut into runs of consecutive outside-edit snapshots
# (OUTSIDE_EDIT_SNAPSHOT_PATTERN); each run counts the files whose content differs between its top snapshot and the commit
# just below it (trees are compared: an empty carl-<n> commit counts 0), and the count is the number of distinct files
# over all runs. So the changes a relay round made after the last review (a fix round before a gate stop, the takeover)
# are never counted as such an edit, and a snapshot taken before the takeover is still counted at the review after it.
stopped_edit_count <- function(run_id, st, head) {
  last <- st$last_review_commit
  if (!is.character(last) || length(last) != 1L || is.na(last)) return(0L)
  log <- git_lines(run_paths(run_id)$review, c("log", "--first-parent", "--format=%H %s", head))
  sha <- sub(" .*$", "", log)
  carl <- grepl(OUTSIDE_EDIT_SNAPSHOT_PATTERN, sub("^[^ ]* ?", "", log))
  end <- match(last, sha)                      # sha[seq_len(end - 1L)]: the commits after the last reviewed one
  if (is.na(end)) end <- length(sha)
  changed <- character()
  i <- 1L
  while (i < end) {
    if (!carl[i]) { i <- i + 1L; next }
    top <- i
    while (i < end && carl[i]) i <- i + 1L     # sha[i]: the commit just below this run of snapshots
    changed <- union(changed, review_changed_paths(run_id, sha[i], sha[top]))
  }
  length(changed)
}

# CHECKS.md: the relay's own check result, the base test counts, the stray files, (governed sources) how many changed
# paths lie outside push_dirs (their names never reach Claude: ruling I3, round 1), and the outside-world warnings
# (ruling T9.4). A stray file that is also outside push_dirs is counted there, not named, also in the `fails` line
# copied from the checks file.
#   `stopped_edits`: stopped_edit_count(); above 0, one fixed sentence with that count (no names; dry-run fix 4).
packet_checks_lines <- function(run_id, st, stray, outside, stopped_edits = 0L) {
  bullets <- function(x) if (length(x)) paste("-", x) else "none"
  checks <- latest_checks_lines(run_id)
  stray <- stray[!stray$path %in% outside, , drop = FALSE]
  if (!is.null(st$push_dirs)) {
    # Fail closed (round 2, N1): a line of the checks file that holds the name of a path outside push_dirs, in any
    # spelling of the slashes and any case, is replaced whole. The test is on the original line, before any cut,
    # and does not depend on run_checks()' wording. checks.txt stays local and complete.
    hidden <- tolower(c(outside, gsub("/", "\\", outside, fixed = TRUE)))
    names_one <- vapply(tolower(checks), function(l) any(vapply(hidden, grepl, NA, x = l, fixed = TRUE)), NA, USE.NAMES = FALSE)
    checks[names_one] <- "(a line of the relay's checks that names a path outside the shared folders is left out here)"
    # run_checks() names the stray files in its `fails` line; the rest of the segment is replaced too, up to the next
    # fail that run_checks() writes after it or the end of the line (round 1b).
    checks <- sub(paste0("\\Q", CHECKS_STRAY_LEAD, "\\E.*?(?=; \\Q", CHECKS_FAIL_TIMEOUT, "\\E|; \\Q", CHECKS_FAIL_NO_REPORT, "\\E|$)"),
                  "new files that are not part of the planned work (see the stray list below; paths outside the shared folders are only counted)",
                  checks, perl = TRUE)
  }
  c("# Checks run by the relay", "",
    if (stopped_edits > 0L) c(sprintf(STOPPED_EDIT_SENTENCE, as.integer(stopped_edits)), ""),
    "## Result of the relay's checks after the last round",
    if (length(checks)) checks else "none ran in this run", "",
    "## Test counts at the starting code",
    if (is.list(st$base_counts)) sprintf("passed %s, failed %s", format(st$base_counts$passed), format(st$base_counts$failed)) else
      "not recorded", "",
    "## New files that are not part of the planned work (stray; their hunks are not in DIFF.txt)",
    bullets(if (nrow(stray)) sprintf("%s (%s)", stray$path, stray$reason)), "",
    if (!is.null(st$push_dirs)) c("## Changed outside the shared folders (not shown)",
                                  sprintf("%d changed file(s) outside the shared folders, not shown", length(outside)), ""),
    "## Outside-world warnings", bullets(as.character(st$outside_warnings)))
}

# Carl's answers to earlier questions in this run (dry-run fix 6): the answers\answer-NN.md files (ANSWER_FILE_PATTERN),
# by number, that are exactly as Carl's `continue` passed them (carl_answers_recorded()). A fresh Claude session (a plan,
# code or re-review, and the takeover; never the answer review, which resumes the session that asked) gets each as
# packet\CARL_answer-NN.md, gated with the rest of the packet, and its prompt gets carl_answers_note(). Without them a
# fresh review could not tell Carl's answer from the implementer's account of it, and asked Carl again (toy run 6, plan-2).
CARL_ANSWER_PACKET_PREFIX <- "CARL_"
CARL_ANSWERS_SENTENCE <- paste("The files %s/CARL_answer-NN.md are Carl's own answers to earlier questions in this run (Carl",
                               "wrote them, not the implementer): check the work against them, and do not ask Carl to confirm",
                               "what an answer already states.")

# Listed in any letter case (second final review A2): Windows opens answers\answer-NN.md for ANSWER-NN.md too, so a file
# Qwen's shell planted under another case must be in the stop record and in what a review may be given as Carl's.
carl_answer_files <- function(run_id) {
  d <- run_paths(run_id)$answers
  f <- list.files(d, pattern = ANSWER_FILE_PATTERN, ignore.case = TRUE)
  f <- f[!dir.exists(native_file(d, f))]
  f <- f[order(as.numeric(sub("^answer-([0-9]+)\\.md$", "\\1", f, ignore.case = TRUE)), f)]
  native_file(d, f)
}

# Is `file` the relay's own answer file of this run: answers\answer-NN.md (ANSWER_FILE_PATTERN, in the relay's own
# spelling: answer_label()) directly in this run's answers folder? The only file an answer review may present as Carl's
# answer (second final review A1).
relay_answer_file <- function(run_id, file) {
  if (!is.character(file) || length(file) != 1L || is.na(file) || identical(answer_label(file), "?")) return(FALSE)
  identical(answer_key(dirname(native_path(file))), answer_key(run_paths(run_id)$answers))
}

# Answer paths compared as the relay writes them: native separators, any letter case.
answer_key <- function(x) tolower(native_path(x))

# The sha256 of a file's bytes, as file_sha256() gives for the file holding them.
bytes_sha256 <- function(bytes) unname(tools::sha256sum(bytes = bytes))

# Which answer files a fresh session may be given as Carl's (dry-run fix 6, round 1): those whose sha256 now is the one
# Carl's `continue` recorded (state$carl_answers: only answer_continue_check() writes it, and run_control detects a round
# that edits it). A file Qwen's shell planted in answers\, or a recorded one changed since, is not Carl's as far as the
# relay can show: list(files, bytes, left_out), the last only a count. Each file is read once; `bytes` are the bytes whose
# sha was checked, so the caller copies exactly those (round 2, N3).
carl_answers_recorded <- function(run_id, st) {
  files <- carl_answer_files(run_id)
  rec <- unlist(st$carl_answers)
  bytes <- lapply(files, function(f) tryCatch(readBin(f, "raw", file.size(f)), error = function(e) NULL))
  ok <- vapply(seq_along(files), function(k) {
    i <- match(answer_key(files[k]), answer_key(names(rec)))
    !is.na(i) && !is.null(bytes[[k]]) && identical(bytes_sha256(bytes[[k]]), unname(rec[[i]]))
  }, NA)
  list(files = files[ok], bytes = bytes[ok], left_out = sum(!ok))
}

# What answers\ holds when the driver records a stop (conclude(), round 2, I1): path -> sha256 of each answer file (NA when
# unreadable). `continue` records an answer as Carl's only when it is new or changed since then (answer_is_carls()).
answers_at_stop <- function(run_id) {
  files <- carl_answer_files(run_id)
  as.list(stats::setNames(vapply(files, function(f) tryCatch(file_sha256(f), error = function(e) NA_character_), "",
                                 USE.NAMES = FALSE), files))
}

# The stop record's entry for `file` (stop$answers, from answers_at_stop()): NULL when the stop has no record; else
# list(there, sha): `there` FALSE when the file was not in answers\ at the stop; `sha` NA when it was there but unreadable.
# Looked up in the record's own names, so an entry whose NA state.json turned into null still counts as there
# (round 3, N4).
answer_at_stop <- function(stop, file) {
  if (!is.list(stop) || is.null(stop$answers)) return(NULL)
  rec <- stop$answers
  i <- match(answer_key(file), answer_key(names(rec)))
  if (is.na(i)) return(list(there = FALSE, sha = NA_character_))
  v <- rec[[i]]
  list(there = TRUE, sha = if (is.character(v) && length(v) == 1L && !is.na(v)) v else NA_character_)
}

# Did Carl write or change `file` (sha `sha` now) while the run was stopped? TRUE when the file was not there at the stop,
# or had another readable sha then. No record (a stop recorded without it) or an entry unreadable at the stop: FALSE
# (fail closed).
answer_is_carls <- function(stop, file, sha) {
  at <- answer_at_stop(stop, file)
  if (is.null(at)) return(FALSE)
  if (!at$there) return(TRUE)
  !is.na(at$sha) && !identical(at$sha, sha)
}

# The lines a fresh session's prompt gets when packet\ holds Carl's answers (after the gate passed them): a heading and
# CARL_ANSWERS_SENTENCE; character(0) when it holds none. Relay-made text and the packet path only (ruling T9.8).
carl_answers_note <- function(packet) {
  if (!any(startsWith(list.files(packet), CARL_ANSWER_PACKET_PREFIX))) return(character())
  c("", "## Carl's answers to earlier questions", "", sprintf(CARL_ANSWERS_SENTENCE, packet))
}

# The Minor points of the plan review that approved the plan (second final review C2, Fable Q2-2): the implement prompt
# carried them, and nothing checked them after. The code review's packet gets them as PLAN_REVIEW_POINTS.md (gated with the
# rest of the packet) and its prompt PLAN_REVIEW_POINTS_SENTENCE; the done briefing lists them (briefing.R).
PLAN_REVIEW_POINTS_FILE <- "PLAN_REVIEW_POINTS.md"
PLAN_REVIEW_POINTS_SENTENCE <- "Check that each point in %s/PLAN_REVIEW_POINTS.md was applied, or say why not."

# list(file, minor): state$approved_plan_review (the review whose approval started the implementation, next_step()) when it
# is a file in the run's logs folder, the run's review records are not voided (review_voided()) and it approved with Minor
# points (approved_minor_points()); else list(file = NULL, minor = character(0)).
plan_review_points <- function(run_id, st) {
  none <- list(file = NULL, minor = character())
  f <- st$approved_plan_review
  if (review_voided(st) || !inside_logs(run_id, f) || !file.exists(f)) return(none)
  minor <- approved_minor_points(read_lines_lenient(f))
  if (!length(minor)) return(none)
  list(file = f, minor = minor)
}

# The lines a code review's prompt gets when its gated packet holds PLAN_REVIEW_POINTS.md; character(0) otherwise.
plan_review_points_note <- function(packet) {
  if (!file.exists(file.path(packet, PLAN_REVIEW_POINTS_FILE))) return(character())
  c("", "## Minor points of the plan review", "", sprintf(PLAN_REVIEW_POINTS_SENTENCE, packet))
}

# The kind (and, for an answer, the answer file) of a review: an error for anything else.
check_review_args <- function(kind, answer) {
  if (!is.character(kind) || length(kind) != 1L || !kind %in% REVIEW_KINDS) {
    stop("kind must be one of ", paste(REVIEW_KINDS, collapse = ", "), call. = FALSE)
  }
  if (identical(kind, "answer") && (!is.character(answer) || length(answer) != 1L || is.na(answer) ||
                                    !file.exists(answer) || dir.exists(answer))) {
    stop("an answer review needs `answer`: the path of Carl's answer file", call. = FALSE)
  }
  invisible(TRUE)
}

# Write the packet folder (packet\, emptied first) and return the paths of its files. Every file is relay-made or a
# copy of a relay file; none is read from ws\ (Qwen can edit that). `kind`:
#   plan      BRIEF.md, SPEC.md (newest spec), PLAN.md (newest plan, if any), REPORT.md (the last plan round's message)
#   code      the same with the code rounds' REPORT.md, plus CHECKS.md and DIFF.txt (the diff since `from`, default
#             "base"; the stray files are left out of its hunks; for a governed source (state$push_dirs set) every
#             changed path outside push_dirs and the guard's exception list is left out of its stat and hunks, counted
#             in CHECKS.md and named only in logs\outside_push_dirs.txt: rulings T9.6, I3); CHECKS.md also counts the
#             files changed while the run was stopped (stopped_edit_count(); dry-run fix 4)
#             The code kind also gets PLAN_REVIEW_POINTS.md when the plan review that approved the plan did so with
#             Minor points (plan_review_points(); second final review C2)
#   rereview  as code, `from` defaulting to state$last_review_commit, plus PREVIOUS_REVIEW.md (the last review)
#   answer    plus ANSWER.md, a copy of the file `answer`, on the packet of the stage being reviewed: plan when the
#             run has no code yet or its step is a plan step (plan, plan_review, plan_revise), else code
# Every kind but answer (each starts a fresh session) also gets CARL_answer-NN.md, a copy of each of Carl's answers as
# his `continue` recorded it (carl_answers_recorded(); any other file in answers\ is left out and counted in the driver
# log; dry-run fix 6).
write_packet <- function(run_id, kind, from = NULL, answer = NULL) {
  check_review_args(kind, answer)
  if (!is.null(from) && (!is.character(from) || length(from) != 1L || is.na(from) || !nzchar(from) || grepl("^-|[[:cntrl:]]", from))) {
    stop("from must be \"base\" or a commit", call. = FALSE)
  }
  p <- run_paths(run_id)
  st <- read_state(run_id)
  update_state(run_id, packet_gated = NULL)   # the packet is being replaced: no gate evidence for it until a gate passes (ruling G)
  dir.create(p$packet, showWarnings = FALSE)
  old <- list.files(p$packet, all.files = TRUE, no.. = TRUE, full.names = TRUE)
  unlink(old, recursive = TRUE, force = TRUE, expand = FALSE)   # expand = FALSE: a name like a[1].txt is not a glob
  if (any(file.exists(old))) stop("could not clear ", p$packet, " (is a program holding a file open?)", call. = FALSE)
  save <- function(lines, name) write_lf(lines, native_file(p$packet, name))

  stage <- if (!identical(kind, "answer")) kind else if (isTRUE(st$has_code) && !st$step %in% c("plan", "plan_review", "plan_revise")) "code" else "plan"
  save(read_lines_lenient(p$brief), "BRIEF.md")
  save(read_lines_lenient(newest_spec(run_id)), "SPEC.md")
  plan <- newest_numbered(p$plan, "PLAN")
  if (!is.null(plan)) save(read_lines_lenient(plan), "PLAN.md")
  save(packet_report_lines(run_id, stage), "REPORT.md")
  if (!identical(kind, "answer")) {
    carl <- carl_answers_recorded(run_id, st)
    for (k in seq_along(carl$files)) {   # the very bytes whose sha was checked, read as all relay text (A3; N3, rounds 2-3)
      save(lines_lenient(carl$bytes[[k]]), paste0(CARL_ANSWER_PACKET_PREFIX, basename(carl$files[k])))
    }
    if (carl$left_out > 0L) {
      log_event(run_id, sprintf("packet: %d file(s) in answers/ left out: not as Carl's continue recorded them", carl$left_out))
    }
  }

  if (!identical(stage, "plan")) {
    if (is.null(from)) {
      from <- if (identical(kind, "rereview")) st$last_review_commit else "base"
      if (!is.character(from) || length(from) != 1L || is.na(from)) {
        stop("a re-review needs the commit the last review looked at, and no last reviewed commit is recorded", call. = FALSE)
      }
    }
    head <- git_one(p$review, c("rev-parse", "HEAD"))
    stray <- stray_files(run_id, plan_text = newest_plan_text(run_id),
                         brief_text = paste(read_lines_lenient(p$brief), collapse = "\n"))
    changed <- review_changed_paths(run_id, from, head)
    # Outside push_dirs: every changed path, and every stray path (an ignored stray file is not in the review repo, so
    # not in `changed`) whose top-level entry is neither a push_dir nor one of the guard's exceptions.
    outside <- unique(c(outside_push_dirs(st, changed), outside_push_dirs(st, stray$path)))
    # The names go to a local file only: a name can hold what no identifier shape matches, and the deny rules hide these
    # paths from the reviewer. DIFF.txt shows them neither in its stat nor in its hunks, CHECKS.md only their number.
    if (!is.null(st$push_dirs)) write_lf(outside, native_file(p$logs, "outside_push_dirs.txt"))
    save(diff_text(run_id, from, to = head, exclude = stray$path, hide = outside), "DIFF.txt")
    save(packet_checks_lines(run_id, st, stray, outside, stopped_edit_count(run_id, st, head)), "CHECKS.md")
  }
  if (identical(kind, "code")) {
    points <- plan_review_points(run_id, st)
    if (length(points$minor)) {
      save(c("# Minor points of the plan review", "",
             sprintf(paste("The plan review (%s, written by the Opus reviewer) approved the plan with these Minor points; the",
                           "relay passed them to the implementer to apply while implementing."), basename(points$file)), "",
             unlist(lapply(points$minor, function(m) c(strsplit(m, "\n", fixed = TRUE)[[1]], "")))), PLAN_REVIEW_POINTS_FILE)
    }
  }
  if (identical(kind, "rereview")) {
    last <- st$last_review
    if (!inside_logs(run_id, last) || !file.exists(last)) stop("a re-review needs the last review's file in the run's logs folder", call. = FALSE)
    save(read_lines_lenient(last), "PREVIOUS_REVIEW.md")
  }
  if (identical(kind, "answer")) save(read_lines_lenient(answer), "ANSWER.md")
  native_file(p$packet, list.files(p$packet))
}

# --- gate evidence (ruling G) ----------------------------------------------------------------------------------------------

# gate_review_tree() that records what it passed: state$tree_gated_head is cleared first, then set to the review repo's
# HEAD (read before the scan) only when the gate passes. A hit, an error or an R error leaves it empty. Briefings list
# changed file names only while the current HEAD equals it. The driver (Task 11) calls this too, before a handover.
gated_review_tree <- function(run_id, step = "review_tree") {
  update_state(run_id, tree_gated_head = NULL)
  head <- git_one(run_paths(run_id)$review, c("rev-parse", "HEAD"))
  gate <- gate_review_tree(run_id, step)
  if (identical(gate$result, "pass")) update_state(run_id, tree_gated_head = head)
  gate
}

# gate_packet() that records what it passed: state$packet_gated is cleared first, then set to the gate's shas (named by
# the native paths the gate was given) only when the gate passes. Briefings name packet\ files only while every file in
# packet\ still has its recorded sha.
gated_packet <- function(run_id, step, files, diff_file = NULL) {
  update_state(run_id, packet_gated = NULL)
  gate <- gate_packet(run_id, step, files = files, diff_file = diff_file)
  if (identical(gate$result, "pass")) update_state(run_id, packet_gated = as.list(gate$shas))
  gate
}

# gated_packet() over every file now in packet\, listed from disk (subfolders included, so the gate sees them: T9.7), with
# DIFF.txt passed only as the diff. The one place that rule lives: run_review() and the driver's takeover both use it.
gated_packet_dir <- function(run_id, step) {
  p <- run_paths(run_id)
  listed <- list.files(p$packet, all.files = TRUE, no.. = TRUE)
  full <- native_file(p$packet, listed)
  diff <- listed == "DIFF.txt"
  gated_packet(run_id, step, files = full[!diff], diff_file = if (any(diff)) full[diff])
}

# --- the review -------------------------------------------------------------------------------------------------------

# The next free label of this kind: code-1, code-2, ... (a call's logs are logs\<label>.jsonl, .err, .review.md).
review_label <- function(run_id, kind) {
  files <- list.files(run_paths(run_id)$logs, pattern = paste0("^", kind, "-[0-9]+\\."))
  n <- if (length(files)) max(as.integer(sub(paste0("^", kind, "-([0-9]+)\\..*$"), "\\1", files))) + 1L else 1L
  paste0(kind, "-", n)
}

# One review. `kind` is plan, code, rereview or answer (the last needs `answer`, the path of Carl's answer file, which
# must be the relay's own answers\answer-NN.md of this run (relay_answer_file(); else harness_error, nothing sent:
# second final review A1), and resumes state$review_session). Steps: write the packet; gate_review_tree(); gate_packet() over every file found in
# packet\ (DIFF.txt as the diff); claude_call(role = "review", wd = packet, packet_sha = the gate's shas), the prompt
# being a relay template filled with the review and packet paths only (a fresh session whose packet holds Carl's answers
# also gets carl_answers_note(): dry-run fix 6). A review without a VERDICT line resumes the
# same session once with verdict_missing.md. Returns list(event, review_file, session, gate_shas):
#   gate_hit       the gate withheld something; claude was not called; gate_shas holds the shas the hit named
#                  (option A; character(0) for a hit with no shas)
#   harness_error  the gate errored, an R error came before the gate passed or in the outside check before the call
#                  (option A, Task 4), the claude call raised an error or was not ok, or there is no verdict after the
#                  reminder; nothing is stored
#   outside_before the outside world's stop tier differs from the chain record: found by the check before the call
#                  (option A, Task 4, which judges a change whose only label is allow_list) or by claude_call()
#                  refusing inside the lock (final review F1); the result also carries `names`, the changed labels;
#                  nothing was sent
#   else           the effective verdict (approved, needs_fixes, revise_plan, needs_carl); the review text is saved as
#                  logs\<label>.review.md and state gets review_session, last_review_commit (the review repo's HEAD
#                  the packet was built from) and last_review (ruling T9.3), and review_void is cleared (final fix 2)
# The driver log gets one line per non-verdict outcome, never a gate error's detail or an R condition message (those can
# quote file names Qwen chose): ruling T9.2. R condition messages go to logs\review_errors.log (round 1, M1). An
# approved review during which the egress guard denied reads is logged in the driver log (round 1, M4).
run_review <- function(run_id, kind, answer = NULL) {
  check_review_args(kind, answer)
  p <- run_paths(run_id)
  st <- read_state(run_id)
  label <- review_label(run_id, kind)
  ended <- function(event, why, gate_shas = character()) {
    log_event(run_id, paste0("review ", label, ": ", why))
    list(event = event, review_file = NA_character_, session = NA_character_, gate_shas = gate_shas)
  }
  # R condition messages can quote what Qwen named (a git error holds a path): they go to logs\review_errors.log, which
  # nothing reads or quotes (the pattern of logs\gate_stderr.log); the driver log only names the file.
  error_log <- function(what, e) {
    try(write_lf(c(paste("==", iso_now(), label, what), conditionMessage(e)), native_file(p$logs, "review_errors.log"),
                 append = TRUE), silent = TRUE)
    NULL
  }
  resume <- NULL
  if (identical(kind, "answer")) {
    # Only the relay's own answer file is ever presented as Carl's answer (second final review A1): a path state.json names
    # can be one Qwen's shell wrote there.
    if (!relay_answer_file(run_id, answer)) {
      return(ended("harness_error", "the answer to review is not the relay's own answer file of this run (answers/answer-NN.md); nothing was sent"))
    }
    resume <- st$review_session
    if (!is.character(resume) || length(resume) != 1L || is.na(resume) || !grepl(CLAUDE_SESSION_PATTERN, resume)) {
      return(ended("harness_error", "there is no review session to resume"))
    }
  }

  before_gate <- tryCatch({
    head <- git_one(p$review, c("rev-parse", "HEAD"))
    write_packet(run_id, kind, answer = answer)
    # An answer review on a code packet is told of the clone's edits made while the run was stopped (second final review B1)
    edits <- if (identical(kind, "answer") && file.exists(native_file(p$packet, "DIFF.txt"))) stopped_edit_count(run_id, st, head) else 0L
    tree <- gated_review_tree(run_id)
    if (!identical(tree$result, "pass")) {
      list(gate = tree)
    } else {
      list(gate = gated_packet_dir(run_id, paste0("review_", kind)), head = head, edits = edits)   # what is on disk (T9.7)
    }
  }, error = function(e) error_log("before the gate passed", e))
  if (is.null(before_gate)) return(ended("harness_error", "an R error came before the gate passed (message in logs/review_errors.log)"))
  gate <- before_gate$gate
  if (identical(gate$result, "hit")) {
    # option A: the run keeps the shas the hit named (the review-tree or the packet gate, whichever hit)
    return(ended("gate_hit", "the gate withheld the packet (gate.tsv, logs/gate_hits.tsv)",
                 gate_shas = gate_hit_shas(gate$hits)))
  }
  if (!identical(gate$result, "pass")) return(ended("harness_error", paste0("gate error: ", gate$error)))

  # option A, Task 4: the outside world's stop tier against the chain record, before the call (the lock re-checks it):
  # a change whose only label is allow_list is judged (where = "before review"; there is no bracket here, so the
  # acceptance's writes are fine); anything still changed is outside_before, as the lock's refusal (nothing is sent).
  # An R error here is a harness_error with its message in logs\review_errors.log (Task 4 review, Minor 3).
  moved <- tryCatch({
    before_review <- outside_stop_tier(run_id)
    m <- chain_changes(run_id, before_review)
    if ("allow_list" %in% m) {
      chain <- read_state(run_id)$outside_chain
      m <- judge_allow_list(run_id, m, if (is.list(chain)) chain[["allow_list"]] else NULL,
                            before_review, where = "before review")
    }
    as.character(m)
  }, error = function(e) error_log("the outside check before the call", e))
  if (is.null(moved)) {
    return(ended("harness_error", "an R error came in the outside check before the call (message in logs/review_errors.log)"))
  }
  if (length(moved)) {
    return(c(ended("outside_before", "the outside world changed since the last check; nothing was sent"),
             list(names = as.character(moved))))
  }

  values <- list(DIR = p$review, PACKET = p$packet)
  ask <- function(call_label, prompt_name, resume, note = character()) {
    prompt <- paste(c(qwen_template(prompt_name, values), note), collapse = "\n")
    r <- tryCatch(claude_call(run_id, call_label, "review", prompt, p$packet, resume = resume,
                              packet_sha = gate$shas), error = function(e) e)
    if (inherits(r, "error")) {
      error_log(paste("claude call", call_label), r)
      return(ended("harness_error", "the claude call raised an error (message in logs/review_errors.log)"))
    }
    if (!is.null(r$outside)) {   # claude_call() found the outside world changed since the last check: nothing was sent
      return(c(ended("outside_before", "the claude call was refused: something outside the workspace changed"), list(names = r$outside)))
    }
    if (!isTRUE(r$ok)) return(ended("harness_error", paste0("the claude call was not ok (logs/", call_label, ".jsonl)")))
    r
  }
  # A fresh session whose gated packet holds Carl's answers is told what they are (dry-run fix 6), and a code review, to
  # check the plan review's Minor points (second final review C2); an answer review, of the clone's edits made while the
  # run was stopped (second final review B1).
  first <- ask(label, REVIEW_PROMPTS[[kind]], resume,
               note = if (is.null(resume)) c(carl_answers_note(p$packet), plan_review_points_note(p$packet)) else
                 stopped_edit_answer_note(before_gate$edits, p$packet))
  if (!is.null(first$event)) return(first)
  text <- first$text; session <- first$session; blocked <- first$guard_blocks
  review_file <- native_file(p$logs, paste0(label, ".review.md"))
  write_lf(text, review_file)
  parsed <- parse_review(text)
  if (!parsed$valid) {
    if (is.na(session)) return(ended("harness_error", "the review has no verdict and no session to ask again in"))
    again <- ask(paste0(label, "-verdict"), "verdict_missing", session)
    if (!is.null(again$event)) return(again)
    text <- paste0(text, "\n\n## Reply to the request for a verdict\n\n", again$text)
    if (!is.na(again$session)) session <- again$session
    blocked <- blocked + again$guard_blocks
    write_lf(text, review_file)
    parsed <- parse_review(text)
    if (!parsed$valid) return(ended("harness_error", "the review has no VERDICT line, also after asking again"))
  }
  # A new review written by the relay: briefings may name the last review again (review_void, final fix 2).
  update_state(run_id, review_session = session, last_review_commit = before_gate$head, last_review = review_file,
               review_void = NULL)
  if (identical(parsed$verdict, "approved") && isTRUE(blocked > 0L)) {
    log_event(run_id, paste0("review ", label, ": approved although the egress guard denied ", blocked,
                             " read(s); see logs/", label, ".jsonl"))
  }
  list(event = parsed$verdict, review_file = review_file, session = session)
}
