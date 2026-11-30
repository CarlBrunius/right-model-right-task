# The driver (spec 6.4): the state machine next_step() (pure), the step executors step_<name>() (one per step value,
# each returning the step's outcome) and drive(), the loop that runs a run until it is no longer `running`. The driver
# decides when the gate runs and when Claude is called:
#   - every review and plan review goes through run_review() (review.R), which gates the review tree and the packet
#     before its claude call; the takeover gates its own packet here through gated_review_tree() and gated_packet()
#     (never gate_review_tree() / gate_packet() bare: rulings T11.17, T11.19), then passes the gate's shas to
#     claude_call();
#   - a briefing names files only on gate evidence recorded in state (ruling G): before a done, takeover_failed or
#     handover briefing (conclude(); handover since ruling T12.z) the driver takes a snapshot() and then
#     gated_review_tree(), in that order;
#   - the outside world's stop tier is compared with the chain record (checks.R chain_changes()) before every Qwen and
#     Sonnet round, and inside claude_call()'s lock before every Claude call: a change is an `outside` stop (final
#     review, Fable F1);
#   - no R condition message reaches a briefing or the driver log (they can quote paths Qwen chose): the message goes to
#     logs\driver_errors.log, which nothing reads or quotes, and the driver log gets a fixed line naming that file.

DRIVER_FIX_ROUNDS <- 2L          # F: fix rounds per plan version before Sonnet takes over (decision 11)
DRIVER_PLAN_REVISIONS <- 3L      # R before any bonus: plan revisions per task
DRIVER_HOURS <- 10               # active hours before any bonus
DRIVER_BONUS_HOURS <- 4          # hours one `continue` after an hours ceiling grants (ruling T11.3)
DRIVER_STEPS <- c("gate_ws", "plan", "plan_review", "implement", "review", "fix", "plan_revise", "sonnet",
                  "review_after_sonnet", "done")
DRIVER_EVENTS <- c("pass", "round_done", "approved", "needs_fixes", "revise_plan", "needs_carl", "gate_hit", "refused",
                   "outside_stop", "outside_before", "harness_error", "takeover_failed")
# The Qwen steps and the round kind each runs (qwen_round()'s kinds; runs.tsv's step column, ruling T11.16).
DRIVER_QWEN_KINDS <- c(plan = "plan", implement = "implement", fix = "fix", plan_revise = "revise")
DRIVER_STEP_PROMPTS <- c(plan = "plan", implement = "implement", fix = "fix", plan_revise = "plan_revise")
# Appended to the driver-log transition line of a plan revision that follows the review of Carl's answer (trial fix 7):
# state$plan_revisions counts only the others, and the summary (profile.R) adds these back to report every revision.
DRIVER_ANSWER_REVISION_NOTE <- "(after Carl's answer; not counted against the plan-revision ceiling)"
# The heading under which the implement prompt carries the Minor findings of a plan review that approved with them.
DRIVER_MINOR_HEADING <- "## Minor points from the plan review: apply them while implementing"

# --- the state machine (pure: no I/O) ------------------------------------------------------------------------------

driver_plan_revision_cap <- function(st) DRIVER_PLAN_REVISIONS + as.integer(st$bonus$revise)
driver_hours_cap_s <- function(st) (DRIVER_HOURS + DRIVER_BONUS_HOURS * as.numeric(st$bonus$hours)) * 3600

# `st` stopped: status "stopped" and stop = list(kind, resume_step, briefing, n, what); the step is the resume step.
# briefing and n are filled in by drive() once the briefing is written.
stop_state <- function(st, kind, resume_step, what = NULL) {
  st$step <- resume_step
  st$status <- "stopped"
  st$stop <- list(kind = kind, resume_step = resume_step, briefing = NULL, n = NULL, what = what)
  st
}

# The run ended: status `status` (refused, handed_over, done). A refused or handed-over run keeps a stop record of
# `kind` (no resume step) so that its briefing's path is recorded; a done run has none.
end_state <- function(st, status, kind = NULL) {
  st$status <- status
  st["stop"] <- list(if (!is.null(kind)) list(kind = kind, resume_step = NULL, briefing = NULL, n = NULL, what = NULL))
  st
}

# The state after event `ev` at step st$step (the transition table of the plan's Task 11, with ruling T11.3). Counters
# are raised on the transition that starts their round: fix_round when a fix starts, plan_revisions when a plan revision
# starts (so a round resumed after a harness stop is not counted twice). `answer` TRUE: the event is the verdict of the
# review of Carl's answer (review_step()); at plan_review a revision it routes to applies Carl's decision, so it neither
# raises plan_revisions nor meets the ceiling (trial fix 7; drive_loop() marks it in the driver log, from which the
# summary counts it: DRIVER_ANSWER_REVISION_NOTE). `outside_stop` resumes the step this round's success leads to, with
# that success's other changes (has_code); `outside_before` (a change found before a round or a Claude call started)
# resumes the same step. An event the step cannot have is an error.
next_step <- function(st, ev, answer = FALSE) {
  if (!is.list(st) || !is.character(st$step) || length(st$step) != 1L || !st$step %in% DRIVER_STEPS) {
    stop("next_step: the state's step is not a driver step", call. = FALSE)
  }
  if (!is.character(ev) || length(ev) != 1L || !ev %in% DRIVER_EVENTS) {
    stop("next_step: unknown event ", paste(format(ev), collapse = " "), call. = FALSE)
  }
  step <- st$step
  go <- function(to, ...) {
    set <- list(...)
    for (k in names(set)) st[k] <- list(set[[k]])
    st$step <- to
    st
  }
  revise <- function() {
    if (st$plan_revisions < driver_plan_revision_cap(st)) go("plan_revise", plan_revisions = as.integer(st$plan_revisions) + 1L)
    else stop_state(st, "ceiling", "plan_revise", what = "revisions")
  }
  if (identical(ev, "gate_hit")) return(stop_state(st, "gate", step))
  if (identical(ev, "harness_error")) return(stop_state(st, "harness", step))
  if (identical(ev, "outside_stop")) {
    ok <- next_step(st, "round_done")
    return(stop_state(ok, "outside", ok$step))
  }
  # Found before a round or a Claude call started (the chain record, final review F1): nothing ran, the step repeats.
  if (identical(ev, "outside_before")) return(stop_state(st, "outside", step))
  out <- switch(step,
    gate_ws = switch(ev, pass = go(if (isTRUE(st$plan_stage)) "plan" else "implement"),
                     refused = end_state(st, "refused", "refused")),
    plan = switch(ev, round_done = go("plan_review")),
    plan_review = switch(ev,
      # the review that approved the plan (run_review() has just recorded it): its Minor points go on (C2)
      approved = go("implement", fix_round = 0L, plan_version = as.integer(st$plan_version) + 1L,
                    approved_plan_review = st$last_review),
      revise_plan = , needs_fixes = if (isTRUE(answer)) go("plan_revise") else revise(),
      needs_carl = stop_state(st, "carl", step)),
    implement = switch(ev, round_done = go("review", has_code = TRUE)),
    review = switch(ev,
      approved = go("done"),
      needs_fixes = if (st$fix_round < DRIVER_FIX_ROUNDS) go("fix", fix_round = as.integer(st$fix_round) + 1L) else go("sonnet"),
      revise_plan = revise(),
      needs_carl = stop_state(st, "carl", step)),
    fix = switch(ev, round_done = go("review")),
    plan_revise = switch(ev, round_done = go("plan_review")),
    sonnet = switch(ev, round_done = go("review_after_sonnet"),
                    takeover_failed = end_state(st, "handed_over", "takeover_failed")),
    review_after_sonnet = switch(ev,
      approved = go("done"),
      needs_fixes = , revise_plan = end_state(st, "handed_over", "takeover_failed"),
      needs_carl = stop_state(st, "carl", step)),
    done = switch(ev, pass = end_state(st, "done"))
  )
  if (is.null(out)) stop("next_step: event ", ev, " cannot happen at step ", step, call. = FALSE)
  out
}

# --- small helpers -----------------------------------------------------------------------------------------------------

# One step's outcome: the event and what the briefing may need (all relay-made values: a fixed gate message, check
# labels, a count note, the review file).
step_out <- function(event, ...) c(list(event = event), list(...))

# An R condition message goes to logs\driver_errors.log only (it can quote a path Qwen chose); never to the driver log,
# a briefing or the state.
driver_error_log <- function(run_id, what, e) {
  try(write_lf(c(paste("==", iso_now(), what), conditionMessage(e)), native_file(run_paths(run_id)$logs, "driver_errors.log"),
               append = TRUE), silent = TRUE)
  invisible(NULL)
}

# state$fingerprints as stored: each tier a named list, so the labels survive JSON (a named character vector would be
# written as a bare array). `own`: the takeover round's label (sonnet-<n>), whose own files the cut-round check of that
# round must leave out of run_control as the round's bracket did (checks.R run_control_fp()).
fingerprint_record <- function(fp, own = NULL) {
  c(list(stop = as.list(fp$stop), warn = as.list(fp$warn)), if (!is.null(own_call_label(own))) list(own = own_call_label(own)))
}

# A driver-log line that cannot fail: inside an error handler a failing log write must not replace the handler's own
# outcome (Task 11 round 1, N1).
log_quiet <- function(run_id, msg) invisible(try(log_event(run_id, msg), silent = TRUE))

# The lines Qwen gets for Carl's answers (spec 6.4: the answer goes into the next prompt): each answer file verbatim
# under "Carl decided:". A listed file that is missing is an error (an answer must never be dropped silently), and so is
# one whose sha256 is not the one the send gate passed (`shas`, state$answer_shas): answers_checked() runs first, so this
# only fails closed on a change in between (follow-up 2026-11-02, Part 1).
answer_lines <- function(files, shas = NULL) {
  files <- as.character(files)
  if (!length(files)) return(character())
  missing <- files[!file.exists(files) | dir.exists(files)]
  if (length(missing)) stop("an answer file listed for Qwen is missing: ", missing[1], call. = FALSE)
  shas <- unlist(shas)
  for (f in files) {
    rec <- if (!is.null(shas) && f %in% names(shas)) shas[[f]] else NA_character_
    if (!identical(tryCatch(file_sha256(f), error = function(e) NA_character_), rec)) {
      stop("an answer file listed for Qwen is not the one the send gate passed: ", f, call. = FALSE)
    }
  }
  c("", "Carl decided:", unlist(lapply(files, function(f) c("", read_lines_lenient(f)))))
}

# Before a Qwen round that carries Carl's answers (follow-up 2026-11-02, Part 1): each answer file must still have the
# sha256 recorded when the send gate passed it (state$answer_shas). A changed or unrecorded one is scanned again
# (scan_answer(), gate.R): a pass records its new sha; a hit or a scan that cannot run is a `gate` stop that resumes the
# same step. Its outcome carries `answer_file` (the relay's answer file, or a fixed phrase) and `answer_said` (the hit
# count and shape names, or the gate's fixed error), from which the gate briefing takes its answer wording (follow-up
# review M-1). NULL when all pass.
answers_checked <- function(run_id, st) {
  files <- as.character(st$answers_for_qwen)
  for (f in files) {
    shas <- read_state(run_id)$answer_shas
    rec <- if (is.list(shas) && f %in% names(shas)) shas[[f]] else NA_character_
    now <- tryCatch(file_sha256(f), error = function(e) NA_character_)
    if (!is.na(now) && identical(now, rec)) next
    log_event(run_id, sprintf("answers: %s is not as the send gate passed it (changed or not recorded); scanned again", answer_label(f)))
    scan <- scan_answer(run_id, f)
    if (!identical(scan$result, "pass")) {
      log_event(run_id, sprintf("answers: the send gate did not pass %s (%s); gate stop", answer_label(f),
                                if (identical(scan$result, "hit")) "hit" else "error"))
      shown_file <- if (identical(answer_label(f), "?")) "(an answer file listed for Qwen; its name is not the relay's own)" else
        slash_path(native_file(run_paths(run_id)$answers, answer_label(f)))
      return(step_out("gate_hit", answer_file = shown_file, answer_said = answer_scan_said(scan)))
    }
    shas <- if (is.list(shas)) shas else list()
    shas[[f]] <- scan$sha
    update_state(run_id, answer_shas = shas)
  }
  NULL
}

# The last review's text, verbatim (a fix or a plan revision carries it); an error without one. `sha`: the sha256 the
# send gate passed it with (review_checked()); a file that no longer has it is an error (fail closed, follow-up fix
# round 2).
last_review_lines <- function(run_id, st, sha = NULL) {
  f <- last_review_file(run_id, st)
  if (is.null(f)) stop("the step needs the last review, and none is recorded in the run's logs folder", call. = FALSE)
  if (!identical(tryCatch(file_sha256(f), error = function(e) NA_character_), sha)) {
    stop("the last review is not the file the send gate passed for Qwen", call. = FALSE)
  }
  read_lines_lenient(f)
}

# Before a fix or plan_revise prompt pastes the last review (follow-up fix round 2, PROBE-R), or an implement prompt its
# Minor findings (the last review approved with them: approved_minor_points(); trial fix 7): every file the relay pastes
# into a Qwen prompt is a relay template or has been scanned. The review is scanned on every such paste
# (scan_review_for_qwen(), gate.R). list(sha) when it passed (or there is no review: last_review_lines() then stops the
# step as before; at implement, no review or none approved with Minor findings: nothing is pasted, list(sha = NULL));
# else a `gate` stop that resumes the same step, carrying `review_file` (the file's name when it is one
# the relay writes, else a fixed phrase) and `review_said` (the hit count and shape names, or the gate's fixed error),
# from which the gate briefing takes its review wording.
review_checked <- function(run_id, st, step) {
  if (!step %in% c("fix", "plan_revise", "implement")) return(list(sha = NULL))
  f <- last_review_file(run_id, st)
  if (is.null(f)) return(list(sha = NULL))
  if (identical(step, "implement") && !length(approved_minor_points(read_lines_lenient(f)))) return(list(sha = NULL))
  scan <- scan_review_for_qwen(run_id, f)
  if (identical(scan$result, "pass")) return(list(sha = scan$sha))
  shown_name <- review_label_shown(f)
  log_event(run_id, sprintf("review to Qwen: the send gate did not pass the last review %s (%s); gate stop",
                            if (is.na(shown_name)) "?" else shown_name, if (identical(scan$result, "hit")) "hit" else "error"))
  list(stop = step_out("gate_hit",
                       review_file = if (is.na(shown_name)) "(the file the run's state names as the last review; its name is not one the relay writes)" else
                         slash_path(native_file(run_paths(run_id)$logs, shown_name)),
                       review_said = answer_scan_said(scan)))
}

# The prompt body of a Qwen step: its template, the last review's findings verbatim (fix, plan_revise), at implement the
# Minor findings the plan review approved with under DRIVER_MINOR_HEADING (only when review_checked() scanned that
# review: `review_sha` set; trial fix 7), then Carl's answers verbatim. Appended, never substituted into the template,
# so no text in them is read as a placeholder.
qwen_step_body <- function(run_id, st, step, review_sha = NULL) {
  name <- if (identical(step, "implement") && isTRUE(st$has_code)) "implement_revised" else DRIVER_STEP_PROMPTS[[step]]
  minor <- if (identical(step, "implement") && !is.null(review_sha)) approved_minor_points(last_review_lines(run_id, st, review_sha))
  c(qwen_template(name),
    if (step %in% c("fix", "plan_revise")) c("", last_review_lines(run_id, st, review_sha)),
    if (length(minor)) c("", DRIVER_MINOR_HEADING, "", unlist(lapply(minor, function(m) c(m, "")))),
    answer_lines(st$answers_for_qwen, read_state(run_id)$answer_shas))
}

# Is a Qwen round's result usable? NULL when it is, else a harness outcome (ruling T11.13): usage unread (!stats$ok:
# then guard_blocks and outside are NA, never read as 0), the data guard withheld output (spec 11), the 429 back-off
# used up, or the round incomplete after its continuations (no report, no change, a timeout or a failed exit).
round_problem <- function(run_id, label, r) {
  harness <- function(why, note = NULL) {
    log_event(run_id, paste0("round ", label, ": ", why))
    step_out("harness_error", note = note)
  }
  if (!isTRUE(r$stats$ok)) return(harness("the round's usage could not be read (oc_stats)"))
  blocks <- r$stats$guard_blocks
  if (isTRUE(blocks > 0)) {
    return(harness(sprintf("the data guard withheld %d tool output(s) from Qwen", as.integer(blocks)),
                   sprintf(paste("The data guard withheld %d tool output(s) from Qwen in this round, so Qwen worked without",
                                 "seeing them (for example, Qwen cannot read a file it edited whose earlier content you vouched",
                                 "for). The relay stops rather than send work done half-blind to review."), as.integer(blocks))))
  }
  if (isTRUE(r$rate_limited)) return(harness("the rate-limit back-off is used up"))
  if (isTRUE(r$incomplete)) return(harness("the round did not finish (no final report, no change, a timeout or a failed exit) after its continuations"))
  NULL
}

# A round of the fix step (the fix call or its retry) that ended incomplete only because it changed nothing, with a final
# report (no timeout, exit 0, no rate limit: qwen_round()'s no_report is FALSE), is complete for the driver (trial fix 7):
# `r` with incomplete FALSE and a fixed driver-log line, so it goes to the re-review as a `## Questions for review` round
# does. The same round at implement (the implement call or its retry) is complete when the workspace already holds work
# the review has not seen (ws_holds_work()): an earlier call did the work, and this one only cleaned up (deleted an
# ignored stray file, which round_fingerprint() does not see) or confirmed it after a stop; the checks then decide, and
# their empty-diff check still fails a round with no work at all (pre-hackathon fix, 2026-11-30: runs oa-t5b and
# slice1-r27). Every other round is returned unchanged (still a harness stop when incomplete).
report_only_round <- function(run_id, label, step, r) {
  if (!step %in% c("fix", "implement") || !isTRUE(r$incomplete) || !isTRUE(r$empty_diff) || isTRUE(r$no_report) ||
      isTRUE(r$rate_limited) || isTRUE(r$timed_out)) return(r)
  if (identical(step, "implement")) {
    if (!ws_holds_work(run_id)) return(r)
    log_event(run_id, sprintf(paste("round %s: the implement round changed no file but has a final report, and the",
                                    "workspace holds the step's work; the checks decide"), label))
  } else {
    log_event(run_id, sprintf("round %s: the fix round changed no file but has a final report; it goes to the re-review", label))
  }
  r$incomplete <- FALSE
  r
}

# Does the workspace hold changes the review has not seen: a diff of ws against the review's HEAD (the last
# snapshot, or base before the first), as run_checks() sees it (sync_review(), then the staged diff)?
ws_holds_work <- function(run_id) {
  p <- run_paths(run_id)
  sync_review(run_id)
  length(git_z(p$review, c("diff", "--cached", "--name-only", "-z", "--no-renames", "HEAD", "--"))) > 0L
}

# Add warnings to state$outside_warnings (ruling T11.8): they reach CHECKS.md and the closing summary.
add_outside_warnings <- function(run_id, lines) {
  if (!length(lines)) return(invisible(NULL))
  update_state(run_id, outside_warnings = c(as.character(read_state(run_id)$outside_warnings), lines))
  invisible(NULL)
}

# A round's `outside` count from oc_stats (tool calls that named the source repo or the guard folder) is a warning
# (ruling T11.7): the warning line, or character(0). The round keeps it and outside_after() writes it after the bracket's
# comparison (second final review F3), so that no relay write to outside_warnings falls inside the bracket and run_state
# watches the field (a round that erases an earlier round's warning is caught).
round_outside_lines <- function(label, r) {
  n <- r$stats$outside
  if (!isTRUE(r$stats$ok) || !isTRUE(n > 0)) return(character())
  sprintf("%s %s: %d tool call(s) named a path outside the workspace (the source repository or the guard folder)",
          iso_now(), label, as.integer(n))
}

# A run_state change found by the round bracket (second final review F1, re-review R2): `pre` is the state the step
# started from (drive_loop()'s copy, passed to the step). Between it and the bracket's after-record the relay writes no
# run_state field (the step's own writes before the bracket are run_control's, those inside it ROUND_WRITTEN_FIELDS, and
# those after it come later), so every run_state field that differs now is Qwen's shell's: its value from `pre` is written
# back, before the transition reads the state, and a fixed driver-log line names the fields. Returns their names (relay
# labels from STATE_FIELDS, never values: some fields can hold Qwen text).
restore_run_state <- function(run_id, pre, label) {
  now <- read_state(run_id)
  fields <- run_state_fields()
  changed <- fields[!vapply(fields, function(f) identical(pre[[f]], now[[f]]), NA)]
  if (!length(changed)) return(character())
  do.call(update_state, c(list(run_id), pre[changed]))
  log_event(run_id, sprintf("round %s: put back the state field(s) %s that changed during the round", label, paste(changed, collapse = ", ")))
  changed
}

# The outside_warnings lines for warn-tier changes found after a round (`glossed`: the labels with their glosses). With
# `since` (the time the round's before-record was taken) a line gives the window the change happened in, so that no
# reader takes the time the relay noticed it for the time it changed (pre-hackathon fix, 2026-11-30: a reviewer reported a
# claude_plugins change at the notice time); without it, the notice time as before.
warn_tier_lines <- function(glossed, label, since = NULL) {
  now <- iso_now()
  if (is.null(since)) return(paste0(now, " ", glossed, " changed during ", label))
  paste0(since, " to ", now, ": ", glossed, " changed during ", label,
         " (at some time in that window; the relay noticed it at the end)")
}

# Compare the outside world with `before` (taken immediately before the round, with the same `own`). A run_state change
# with `pre` given (the state the step started from) is put back first (restore_run_state(); the field names go with the
# result as its attribute `restored`). Then the round's `held` warning lines and the warn-tier changes are added to the
# state's warnings (after the comparison, F3); the stop-tier names (relay labels only, never paths) are returned and
# logged. A clean stop tier is the new chain record (final review, Fable F1). A change that names run_control voids the
# run's gate evidence and review naming (void_run_evidence(), checks.R). Used by the round bracket and the cut-round
# check. `ignore`: stop-tier labels left out of this comparison on both sides (the cut-round check leaves out
# driver_record and run_state). `accept_allow` (option A, Task 4): when TRUE and the only stop-tier label in the
# difference is allow_list, the change is judged after the after-record (judge_allow_list(), where = "round"); an
# acceptance empties the difference, re-bases the chain record and appends its warning line after the round's other
# warning lines (the existing order, F3). The cut-round check passes FALSE: it compares what the cut round saw.
outside_after <- function(run_id, before, label, own = own_call_label(label), ignore = character(), pre = NULL,
                          held = character(), accept_allow = TRUE, since = NULL) {
  now <- outside_fingerprints(run_id, own)
  drop <- function(fp) { fp$stop <- fp$stop[!names(fp$stop) %in% ignore]; fp }
  d <- outside_compare(drop(before), drop(now))
  restored <- if ("run_state" %in% d$stop && is.list(pre)) restore_run_state(run_id, pre, label) else character()
  gloss <- function(n) ifelse(n %in% names(OUTSIDE_GLOSS), paste0(n, " (", OUTSIDE_GLOSS[n], ")"), n)
  add_outside_warnings(run_id, c(as.character(held), if (length(d$warn)) warn_tier_lines(gloss(d$warn), label, since)))
  accepted <- FALSE
  if (isTRUE(accept_allow) && identical(d$stop, "allow_list")) {
    d$stop <- judge_allow_list(run_id, d$stop, before$stop[["allow_list"]], now$stop, where = "round")
    accepted <- !length(d$stop)
  }
  if (length(d$stop)) {
    log_event(run_id, paste0("round ", label, ": changed outside the workspace: ", paste(d$stop, collapse = ", ")))
    if ("run_control" %in% d$stop) void_run_evidence(run_id)   # final fix 2 (I-1c): the planted evidence is not kept
  } else if (!accepted) {
    update_state(run_id, outside_chain = chain_of(now$stop))   # an acceptance already re-based the chain record
  }
  structure(d$stop, restored = restored)
}

# Before a Qwen or Sonnet round starts (final review, Fable F1): the stop tier of `before` (taken now, with `own`, the
# takeover round's label) against the chain record. The labels that changed since the relay last compared cleanly (or
# `outside_record` without a record), logged; character(0) when nothing changed. When the only changed label is
# allow_list, the change is judged (option A, Task 4, where = "before round"): a silent verdict, or an askable one
# Carl answered Yes to, is accepted (the warning line and the re-based chain record are written). The acceptance writes
# state, so the before-record is taken again after it (with `own`) and the chain is compared once more on it: any label
# still changed is returned as is (no second judging). The result's attributes: `accepted` TRUE when the allow-list
# change was accepted (the caller re-reads the state, its new `pre`), and `before` the before-record the round brackets
# on (the re-taken one after an acceptance, else as given).
chain_moved <- function(run_id, before, label, own = NULL) {
  moved <- chain_changes(run_id, before$stop)
  accepted <- FALSE
  if ("allow_list" %in% moved) {
    chain <- read_state(run_id)$outside_chain
    moved <- judge_allow_list(run_id, moved, if (is.list(chain)) chain[["allow_list"]] else NULL,
                              before$stop, where = "before round")
    accepted <- !length(moved)
    if (accepted) {
      before <- outside_fingerprints(run_id, own)   # the acceptance's writes happened before this record
      moved <- chain_changes(run_id, before$stop)
    }
  }
  if (length(moved)) {
    log_event(run_id, paste0("round ", label, ": not started; changed outside the workspace since the last check: ",
                             paste(moved, collapse = ", ")))
  }
  structure(moved, accepted = accepted, before = before)
}

# A harness outcome after a round that also changed something outside the workspace: the names go with it, so the
# briefing says so (and a change to run_control keeps brief.md out of it).
with_outside <- function(out, names) {
  if (length(names)) out$names <- as.character(names)
  if (length(attr(names, "restored"))) out$fields <- attr(names, "restored")   # F1: the state fields put back
  out
}

OUTSIDE_CHECK_FAILED_NOTE <- paste("The relay could not compare the outside world (guards, settings, its own code) with how it",
                                   "was before this round. Check those yourself in your own terminal before you let the run go on.")

# `out` (an outcome that ends a round early) with the outside-world comparison against `before`. The comparison is
# guarded: when it cannot run (Qwen's shell can make it fail, e.g. by removing brief.md), the outcome carries a fixed
# note, the name `outside_check` (an untrusted name: the briefing gives counts only and leaves brief.md out, and the stop
# record keeps it for a later handover) and the run's gate evidence and review naming are voided, as the cut-round check
# does (final fix 3, I-2). As on the normal path (fix round 3, H1), the run_state fields that differ from `pre` are put
# back (restore_run_state(): between `pre` and this point the relay writes no run_state field; the comparison fails before
# it writes anything, at its fingerprints) and named in `fields`, and the round's held warning lines are written (those
# already in the state are not added twice). The message goes to logs\driver_errors.log.
outside_checked <- function(run_id, before, label, out, pre = NULL, held = character(), since = NULL) {
  tryCatch(with_outside(out, outside_after(run_id, before, label, pre = pre, held = held, since = since)), error = function(e) {
    driver_error_log(run_id, paste("outside check after", label), e)
    log_quiet(run_id, sprintf("round %s: the outside-world check could not run (message in logs/driver_errors.log)", label))
    out$note <- c(out$note, OUTSIDE_CHECK_FAILED_NOTE)
    out$names <- unique(c(as.character(out$names), "outside_check"))
    if (is.list(pre)) {
      restored <- tryCatch(restore_run_state(run_id, pre, label), error = function(e2) {
        driver_error_log(run_id, paste("putting the state back after", label), e2)
        character()
      })
      if (length(restored)) out$fields <- restored
    }
    tryCatch(add_outside_warnings(run_id, setdiff(as.character(held), as.character(read_state(run_id)$outside_warnings))),
             error = function(e2) driver_error_log(run_id, paste("writing the round's warnings after", label), e2))
    tryCatch(void_run_evidence(run_id), error = function(e2) {
      driver_error_log(run_id, paste("voiding the run's records after", label), e2)
      log_quiet(run_id, sprintf("round %s: the run's gate records could not be voided (message in logs/driver_errors.log)", label))
    })
    out
  })
}

# Run `body` (everything a round does once the outside fingerprints `before` are taken). An R error in it is a harness
# stop that still compares the outside world (T5.2, T11.10): a round that tampered with a guard and then failed is never
# re-baselined silently by the next round's fingerprints. `check(out)`: the round's own outside_checked() (with its `pre`
# and held warnings); without it, a plain one.
guarded_round <- function(run_id, before, label, what, body, check = NULL) {
  tryCatch(body(), error = function(e) {
    driver_error_log(run_id, what, e)
    log_quiet(run_id, sprintf("%s: an R error stopped the round %s (message in logs/driver_errors.log)", what, label))
    if (is.function(check)) check(step_out("harness_error")) else outside_checked(run_id, before, label, step_out("harness_error"))
  })
}

# The plan check after a plan round (`plan`, `revise`): .relay\PLAN.md exists, holds more than white space, and in a
# revision differs from the plan it started from (`start_fp`, the md5 of the copy refresh_relay_files() put there).
plan_check <- function(run_id, kind, start_fp) {
  f <- file.path(run_paths(run_id)$ws, ".relay", "PLAN.md")
  if (!file.exists(f) || dir.exists(f)) return("the plan file .relay/PLAN.md does not exist")
  if (!any(nzchar(trimws(read_lines_lenient(f))))) return("the plan file .relay/PLAN.md is empty")
  if (identical(kind, "revise") && identical(file_fp(f), start_fp)) return("the plan file .relay/PLAN.md was not changed in this revision")
  character()
}

# --- the Qwen steps -------------------------------------------------------------------------------------------------

# One Qwen step (plan, implement, fix, plan_revise). Order per round: outside fingerprints (whose stop tier must match
# the chain record, or the step stops `outside_before` and Qwen never starts: final review F1), Qwen, checks (run_checks()
# on code steps, plan_check() on plan steps), at most one retry in the same session naming the fails and the checks
# again, the plan copy (plan steps), snapshot(), then the outside-world comparison (after the checks: the test run
# executes Qwen's code; ruling T11.10). A code step whose checks still fail after the retry goes to review anyway (spec
# 6.4 step 5) unless the round left no change or no report; a code round whose report asks under `## Questions for review`
# goes to review even with no change (no continuation, retry or stuck stop for that: Opus I5). Everything after the
# fingerprints runs in guarded_round():
# any end of the round compares the outside world. Sessions (controller ruling, round 1): plan and plan_revise resume
# qwen_plan_session (a revision revises Qwen's own plan); implement creates qwen_session, which implement and fix resume.
# Carl's answers stay in answers_for_qwen until a round that carried them ends with round_done or outside_stop (a round
# that stopped earlier may never have reached Qwen; a duplicate in a resumed session is harmless). Before anything else
# the answers must be as the send gate passed them (answers_checked()); else the step is a `gate` stop, Qwen never starts.
qwen_step <- function(run_id, st, step) {
  p <- run_paths(run_id)
  kind <- DRIVER_QWEN_KINDS[[step]]
  code_step <- kind %in% c("implement", "fix")
  refresh_relay_files(run_id)
  plan_file <- file.path(p$ws, ".relay", "PLAN.md")
  start_fp <- file_fp(plan_file)
  held <- answers_checked(run_id, st)   # Carl's answers as the send gate passed them, or a gate stop (follow-up, Part 1)
  if (!is.null(held)) return(held)
  review <- review_checked(run_id, st, step)   # the last review as the send gate passed it, or a gate stop (fix round 2)
  if (!is.null(review$stop)) return(review$stop)
  prompt <- qwen_prompt(run_id, qwen_step_body(run_id, st, step, review$sha))
  session_field <- if (step %in% c("plan", "plan_revise")) "qwen_plan_session" else "qwen_session"
  session <- st[[session_field]]
  if (!is.character(session) || length(session) != 1L || is.na(session)) session <- NULL
  label <- review_label(run_id, paste0("qwen-", kind))

  since <- iso_now()   # the start of the window a warn-tier change is reported in (warn_tier_lines()): before the record
  before <- outside_fingerprints(run_id)
  moved <- chain_moved(run_id, before, label)
  if (isTRUE(attr(moved, "accepted"))) {   # option A, Task 4: the allow-list acceptance wrote state before these
    st <- read_state(run_id)               # the new pre (the bracket puts run_state back from it)
    before <- attr(moved, "before")        # the before-record taken after the acceptance's writes
  }
  if (length(moved)) return(step_out("outside_before", names = as.character(moved)))   # plain names
  # The round's own outside-world check: `st` (the state the step started from, re-read after an allow-list acceptance)
  # for putting run_state fields back, and the warning lines the round holds until after the comparison (F1, F3).
  held <- new.env()
  held$warn <- character()
  checked <- function(out) outside_checked(run_id, before, label, out, pre = st, held = held$warn, since = since)
  out <- guarded_round(run_id, before, label, paste("step", step), check = checked, body = function() {
    update_state(run_id, fingerprints = fingerprint_record(before))
    r <- qwen_round(run_id, label, kind, prompt, session = session)
    if (!is.na(r$session)) do.call(update_state, stats::setNames(list(run_id, r$session), c("run_id", session_field)))
    held$warn <- c(held$warn, round_outside_lines(label, r))
    r <- report_only_round(run_id, label, step, r)
    bad <- round_problem(run_id, label, r)
    if (!is.null(bad)) return(checked(bad))

    # A code round whose report asks under `## Questions for review` goes to review even with no change: an empty diff is
    # then no reason for a retry or a stop (final review, Opus I5). So does a fix round with a final report (trial fix 7):
    # the re-review judges whether the report answers the findings.
    asked <- code_step && report_asks(r$report_file)
    stray_count <- 0L   # of the newest code check; the retry prompt gets fails_for_qwen(), never the file names
    check <- function(lbl, q) {
      if (!code_step) return(plan_check(run_id, kind, start_fp))
      res <- run_checks(run_id, lbl, q)
      stray_count <<- res$stray_count
      if (asked || (identical(step, "fix") && isTRUE(res$report_ok))) setdiff(res$fails, CHECKS_FAIL_EMPTY_DIFF) else res$fails
    }
    fails <- check(label, r)
    if (length(fails)) {
      retry_label <- review_label(run_id, "qwen-retry")
      log_event(run_id, sprintf("round %s: %d check(s) failed; one retry (%s)", label, length(fails), retry_label))
      r2 <- qwen_round(run_id, retry_label, "retry", qwen_template("retry", list(FAILS = paste(fails_for_qwen(fails, stray_count), collapse = "; "))),
                       session = r$session, questions_complete = code_step)
      held$warn <- c(held$warn, round_outside_lines(retry_label, r2))
      r2 <- report_only_round(run_id, retry_label, step, r2)
      bad <- round_problem(run_id, retry_label, r2)
      if (!is.null(bad)) return(checked(bad))
      asked <- asked || (code_step && report_asks(r2$report_file))
      fails <- check(retry_label, r2)
      stuck <- if (code_step) intersect(fails, c(CHECKS_FAIL_EMPTY_DIFF, CHECKS_FAIL_NO_REPORT, CHECKS_FAIL_TIMEOUT)) else fails
      if (length(stuck)) {
        log_event(run_id, sprintf("round %s: after the retry the round still has no change, no report or no usable plan", label))
        return(checked(step_out("harness_error")))
      }
      if (length(fails)) log_event(run_id, sprintf("round %s: %d check(s) still fail after the retry; the review sees them", label, length(fails)))
    }

    if (!code_step) {
      n <- as.integer(read_state(run_id)$plan_files) + 1L
      write_lf(read_lines_lenient(plan_file), native_file(p$plan, sprintf("PLAN-v%d.md", n)))
      update_state(run_id, plan_files = n)
    }
    snapshot(run_id, label)      # a stop below still leaves this round's commit for the review
    stopped <- outside_after(run_id, before, label, pre = st, held = held$warn, since = since)
    if (length(stopped)) return(with_outside(step_out("outside_stop"), stopped))
    step_out("round_done")
  })
  if (out$event %in% c("round_done", "outside_stop") && length(st$answers_for_qwen)) {   # Qwen has them now
    # A failed write here must not replace the round's outcome (its outside-world names above all: Task 11 N1).
    tryCatch(update_state(run_id, answers_for_qwen = setdiff(as.character(read_state(run_id)$answers_for_qwen), st$answers_for_qwen)),
             error = function(e) {
               driver_error_log(run_id, "clearing the answers Qwen had", e)
               log_quiet(run_id, "round: the answers Qwen had could not be cleared from the state (message in logs/driver_errors.log)")
             })
  }
  out
}

step_plan <- function(run_id, st) qwen_step(run_id, st, "plan")
step_implement <- function(run_id, st) qwen_step(run_id, st, "implement")
step_fix <- function(run_id, st) qwen_step(run_id, st, "fix")
step_plan_revise <- function(run_id, st) qwen_step(run_id, st, "plan_revise")

# --- the review steps ---------------------------------------------------------------------------------------------------

# A review of `kind` (plan, code, rereview), or, while state$pending_answer names Carl's answer, the answer review that
# resumes the reviewer's session; pending_answer is cleared once that review has given a verdict. A pending_answer that is
# not the relay's own answer file of this run (relay_answer_file(), review.R; run_review() refuses it too) is cleared here,
# before anything else, so a planted path that does not even exist cannot repeat the stop: a harness stop with
# FOREIGN_ANSWER_NOTE, and the review after `continue` is an ordinary one (second final review A1). The
# event is run_review()'s: a verdict, gate_hit, outside_before (with the changed labels as `names`) or harness_error (never
# an approval without a verdict). An answer review's outcome also has `answer_review = TRUE` (next_step()'s `answer`).
FOREIGN_ANSWER_NOTE <- paste("The run's state named a file as your answer for the reviewer that is not the relay's own answer file",
                             "(answers/answer-NN.md in the run folder), so no answer review ran and nothing was sent to Claude.",
                             "The relay dropped that record; when you continue, the review runs without an answer. Something",
                             "other than the relay wrote it: check the run before you continue, or hand it over.")
review_step <- function(run_id, st, kind) {
  answer <- st$pending_answer
  if (is.character(answer) && length(answer) == 1L && !is.na(answer)) {
    if (!relay_answer_file(run_id, answer)) {   # second final review A1: nothing is sent; the record is dropped first
      update_state(run_id, pending_answer = NULL)
      log_event(run_id, "review: the answer to review is not the relay's own answer file of this run (answers/answer-NN.md); nothing was sent")
      return(step_out("harness_error", note = FOREIGN_ANSWER_NOTE))
    }
    r <- run_review(run_id, "answer", answer = answer)
    if (r$event %in% REVIEW_VERDICTS) update_state(run_id, pending_answer = NULL)
    return(step_out(r$event, review_file = r$review_file, names = r$names, answer_review = TRUE,
                    gate_shas = r$gate_shas))
  }
  r <- run_review(run_id, kind)
  step_out(r$event, review_file = r$review_file, names = r$names, gate_shas = r$gate_shas)
}

step_plan_review <- function(run_id, st) review_step(run_id, st, "plan")
# A review after a fix round re-reviews the fix delta; after an implement round it reviews the whole change.
step_review <- function(run_id, st) review_step(run_id, st, if (st$fix_round > 0) "rereview" else "code")
step_review_after_sonnet <- function(run_id, st) review_step(run_id, st, "rereview")

# --- the takeover -----------------------------------------------------------------------------------------------------

# Sonnet takes over (spec 6.4 step 8). Everything it needs goes to packet\ (ruling T11.15: in a governed source it cannot
# read ws\.relay\): the brief, the spec, the plan, Qwen's reports, the diff since the starting code, the checks and the
# last review with the open findings (write_packet(kind = "rereview", from = "base")). The review tree and the packet are
# gated through the recording helpers, then claude_call() runs in ws with the gate's shas (re-checked inside the lock).
# A stop tier that differs from the chain record, before the round or inside claude_call()'s lock, is `outside_before`
# (nothing is sent; final review F1). Not ok: takeover_failed (no_result). No change after it, judged twice: in ws (round_fingerprint(), before the test run)
# and in what reaches the review repo (run_checks()' empty-diff fail, on the staged review state: a change only to a
# stray-ignored or ignored file is no change; review round 1, I1): takeover_failed (empty_diff). Otherwise its report
# (logs\<label>.report.md, read into the next REPORT.md), snapshot(), the outside-world comparison, round_done. Everything
# after the outside fingerprints runs in guarded_round(). Before its gates, on every entry, the clone as Sonnet will find
# it is the review HEAD: a takeover resumed after a stop starts on drive_loop()'s carl-<n> snapshot, and a clone that still
# differs from the review HEAD (an edit made while the last review call ran, with no stop in between) is snapshotted here
# as before-<label> (dry-run fix 4, rounds 1 and 2). That edit is then in the gated tree, in fp0 (taken after it) and in
# the HEAD run_checks() diffs against, so only the takeover's own change counts as a change. An R error in that snapshot
# is a harness stop before any Claude call (run_step()). A `relay stop` during the Sonnet call leaves its partial edits in
# the clone; the resume snapshots them as carl-<n>, so they count as an edit made while stopped (round 1 re-review, N1).
# Inside claude_call()'s lock the clone is compared again with the commit the gates scanned (`clone_head`, round 3): an
# edit made after the gates (while the call waited for the lock) means no call and a harness stop at sonnet with a counts
# note; `continue` repeats the step, whose snapshot and gates then scan the edit. An edit made while Sonnet itself runs
# cannot be gated before it reads it (recorded residual risk).
CLONE_CHANGED_NOTE <- paste("The relay's clone changed after the takeover's send gate passed and before Sonnet started:",
                            "%d file(s). Nothing was sent to Claude. When you continue, the relay takes a new snapshot of",
                            "the clone and runs the send gate on it before the takeover.")
step_sonnet <- function(run_id, st) {
  p <- run_paths(run_id)
  refresh_relay_files(run_id)
  label <- review_label(run_id, "sonnet")
  if (length(clone_changes(run_id, "HEAD"))) {
    snapshot(run_id, paste0("before-", label))
    log_event(run_id, sprintf("takeover %s: the clone changed after the review snapshot; a new snapshot (before-%s) before the gates",
                              label, label))
  }
  write_packet(run_id, "rereview", from = "base")
  gated_head <- git_one(p$review, c("rev-parse", "HEAD"))   # the commit the takeover_tree gate scans
  tree <- gated_review_tree(run_id, "takeover_tree")
  if (identical(tree$result, "hit")) return(step_out("gate_hit", gate_shas = gate_hit_shas(tree$hits)))
  if (!identical(tree$result, "pass")) return(step_out("harness_error", message = tree$error, after_gate = TRUE))
  gate <- gated_packet_dir(run_id, "takeover")
  if (identical(gate$result, "hit")) return(step_out("gate_hit", gate_shas = gate_hit_shas(gate$hits)))
  if (!identical(gate$result, "pass")) return(step_out("harness_error", message = gate$error, after_gate = TRUE))

  fp0 <- round_fingerprint(run_id, "fix")
  before <- outside_fingerprints(run_id, own = label)
  moved <- chain_moved(run_id, before, label, own = label)
  if (isTRUE(attr(moved, "accepted"))) {   # option A, Task 4: the allow-list acceptance wrote state before these
    st <- read_state(run_id)               # the new pre (the bracket puts run_state back from it)
    before <- attr(moved, "before")        # the before-record taken after the acceptance's writes, with the round's own
  }
  if (length(moved)) return(step_out("outside_before", names = as.character(moved)))   # plain names
  checked <- function(out) outside_checked(run_id, before, label, out, pre = st)   # F1: run_state put back from `st`
  guarded_round(run_id, before, label, "step sonnet", check = checked, body = function() {
    update_state(run_id, fingerprints = fingerprint_record(before, own = label))
    prompt <- paste(c(qwen_template("takeover", list(WS = p$ws, TMP = p$tmp, PACKET = p$packet)),
                      carl_answers_note(p$packet)), collapse = "\n")   # Carl's answers, when the gated packet holds them (dry-run fix 6)
    r <- claude_call(run_id, label, "sonnet", prompt, p$ws, packet_sha = gate$shas, clone_head = gated_head)
    if (!is.null(r$outside)) return(step_out("outside_before", names = r$outside))   # refused inside the lock: not sent
    if (!is.null(r$clone_changed)) {   # refused inside the lock: the clone changed after the gates; nothing was sent
      return(step_out("harness_error", note = sprintf(CLONE_CHANGED_NOTE, as.integer(r$clone_changed))))
    }
    if (!isTRUE(r$ok)) {
      log_event(run_id, paste0("takeover ", label, ": the call was not ok (logs/", label, ".jsonl)"))
      return(checked(step_out("takeover_failed", reason = "no_result")))
    }
    empty <- function() {
      log_event(run_id, paste0("takeover ", label, ": no file changed that the review would see"))
      checked(step_out("takeover_failed", reason = "empty_diff"))
    }
    report_file <- native_file(p$logs, paste0(label, ".report.md"))
    write_lf(r$text, report_file)
    if (identical(round_fingerprint(run_id, "fix"), fp0)) return(empty())
    fails <- run_checks(run_id, label, list(timed_out = FALSE, report_file = report_file))$fails
    if (CHECKS_FAIL_EMPTY_DIFF %in% fails) return(empty())
    snapshot(run_id, label)
    stopped <- outside_after(run_id, before, label, pre = st)
    if (length(stopped)) return(with_outside(step_out("outside_stop"), stopped))
    step_out("round_done")
  })
}

# --- gate_ws and done -----------------------------------------------------------------------------------------------

# push_dirs of the source repo at base (ruling T8.1, T11.14): the raw text of `git show <base>:sync.conf` read as the
# guard reads it (parse_push_dirs()); NULL when base has no top-level sync.conf. A NUL byte or invalid UTF-8 is an error.
base_push_dirs <- function(repo, base) {
  listed <- git_z(repo, c("ls-tree", "-z", "--name-only", base, "--", "sync.conf"), global = TRUE)
  if (!"sync.conf" %in% listed) return(NULL)
  bytes <- git_raw(repo, c("show", paste0(base, ":sync.conf")), global = TRUE)
  if (as.raw(0) %in% bytes) stop("the source's sync.conf at base contains a NUL byte", call. = FALSE)
  text <- rawToChar(bytes)
  Encoding(text) <- "UTF-8"
  if (!validUTF8(text)) stop("the source's sync.conf at base is not valid UTF-8", call. = FALSE)
  parse_push_dirs(text)
}

# The first step (spec 6.4 step 1). The class comes first (ruling T11.9): a brief other than class a is refused before
# anything is made, so no Qwen shell ever runs for it. The step is idempotent (ruling T11.2): a partial ws, review,
# packet and base-rules folder from an earlier attempt is removed first. Then make_workspace(), push_dirs from the source
# at base, the base gate (hit: gate_hit; error: harness_error), the base test counts (a suite that does not run at base
# is a harness stop) and the outside-world fingerprints.
step_gate_ws <- function(run_id, st) {
  p <- run_paths(run_id)
  brief <- read_brief(p$brief)
  if (!identical(gate_class(brief), "pass")) {
    gate_log(run_id, "gate_ws", class_label(brief), list(result = "refused", hits = empty_hits(), detail = ""))
    log_event(run_id, "gate_ws: refused (the brief's class is not a)")
    return(step_out("refused"))
  }
  partial <- c(p$ws, p$review, p$packet, base_rules_dir(run_id))
  unlink(partial, recursive = TRUE, force = TRUE, expand = FALSE)
  if (any(dir.exists(partial))) stop("could not clear the partial workspace of run ", run_id, call. = FALSE)
  for (d in c(p$ws, p$review)) if (!dir.create(d)) stop("could not create ", d, call. = FALSE)
  update_state(run_id, tree_gated_head = NULL, packet_gated = NULL)

  base <- make_workspace(run_id)
  update_state(run_id, push_dirs = base_push_dirs(brief$fields$repo, base))
  g <- gate_workspace(run_id)
  if (identical(g$result, "hit")) return(step_out("gate_hit", gate_shas = gate_hit_shas(g$hits)))
  if (!identical(g$result, "pass")) return(step_out("harness_error", message = g$error, after_gate = TRUE))
  update_state(run_id, base_unscannable = as.integer(g$unscannable))

  counts <- test_counts(run_id, p$ws, label = "base")
  if (!isTRUE(counts$ran)) {
    log_event(run_id, "gate_ws: test command broken at base (no counts line; logs/base.test.out.txt)")
    # Ruling G (review round 1, I3): the test output was never gated, so the briefing does not name its files.
    return(step_out("harness_error", note = paste(
      "The task's test command did not run on the starting code (no line with the test counts), so the relay cannot",
      "tell whether a round breaks tests. Its output is in the run's logs folder, named in logs/driver.log; open it in",
      "your own terminal, not through Claude. Continuing this run cannot clear it: the brief, with its test command, and",
      "the starting commit stay fixed for the whole run. Start a new run with a corrected brief instead.")))
  }
  fp <- outside_fingerprints(run_id)
  update_state(run_id, base_counts = list(passed = counts$passed, failed = counts$failed),
               fingerprints = fingerprint_record(fp), outside_chain = chain_of(fp$stop))   # the chain starts here (F1)
  step_out("pass")
}

# The closing summary (run_summary(), profile.R) is written by conclude() for every end of a run, not here: at this step the
# state still says `running`, and a run that ends otherwise would have none.
step_done <- function(run_id, st) step_out("pass")

# --- briefings ----------------------------------------------------------------------------------------------------------

# The hits of the last gate.tsv row's gate run, from logs\gate_hits.tsv (same time and step): only their number of files
# and their shape names reach a briefing (briefing_body()). NULL when they cannot be read.
last_gate_hits <- function(run_id) {
  p <- run_paths(run_id)
  if (!file.exists(p$gate_tsv) || !file.exists(native_file(p$logs, "gate_hits.tsv"))) return(NULL)
  tryCatch({
    g <- utils::read.delim(p$gate_tsv, quote = "", comment.char = "", colClasses = "character", na.strings = character())
    last <- g[nrow(g), ]
    h <- utils::read.delim(native_file(p$logs, "gate_hits.tsv"), quote = "", comment.char = "", colClasses = "character",
                           na.strings = character())
    h <- h[h$time == last$time & h$step == last$step, , drop = FALSE]
    data.frame(file = h$file, shape = h$shape, stringsAsFactors = FALSE)
  }, error = function(e) NULL)
}

# Did the last gate run not pass? (ruling T11.17: briefings after a gate stop give counts only.)
last_gate_failed <- function(run_id) {
  if (!file.exists(run_paths(run_id)$gate_tsv)) return(FALSE)
  tryCatch({
    g <- utils::read.delim(run_paths(run_id)$gate_tsv, quote = "", comment.char = "", colClasses = "character")
    !identical(g$result[nrow(g)], "pass")
  }, error = function(e) FALSE)
}

# The body of a `carl` briefing: the reviewer's own `## Briefing for Carl` section and its cause; when the section is
# empty, the briefing says so and points to the review file.
carl_briefing <- function(run_id, st, review_file) {
  if (!is.character(review_file) || length(review_file) != 1L || is.na(review_file)) review_file <- last_review_file(run_id, st)
  if (is.null(review_file) || !file.exists(review_file)) {
    return(list(body = c("The reviewer routed a question to you, but its review file is not recorded.",
                         "The run's logs folder holds the reviews (logs/*.review.md)."), cause = "relay"))
  }
  parsed <- parse_review(read_lines_lenient(review_file))
  where <- paste0("The full review: ", slash_path(review_file), ".")
  if (is.na(parsed$briefing)) {
    return(list(body = c("The reviewer routed a question to you, but its review has no briefing section for you (or it is empty).",
                         paste0("Read the review itself, with its findings: ", slash_path(review_file), ".")),
                cause = parsed$cause))
  }
  list(body = c("## The reviewer's briefing", "", "Written by the Opus reviewer:", "",
                strsplit(parsed$briefing, "\n", fixed = TRUE)[[1]], "", where),
       cause = parsed$cause)
}

FINAL_GATE_NOTE <- "The relay's last check withheld or could not check the changes; counts only."

# The body, cause and flags of the briefing for the run's current end (status and stop kind) and the outcome `out` of
# the last step. `final_gate_ok` is FALSE when the snapshot and tree gate before a done or takeover_failed briefing did
# not pass (a hit, an error or an R error): the briefing then gives counts only and says so. `snapshot_ok` is FALSE when
# that snapshot itself did not complete: the done, takeover_failed and handover bodies then treat the count of files
# changed after the last review as unknown (dry-run fix 4, round 1, M1).
briefing_parts <- function(run_id, st, kind, out, final_gate_ok = TRUE, snapshot_ok = TRUE) {
  names_out <- as.character(out$names)
  # run_control (or no comparison) means packet\, the reviews and the gate evidence in state may be Qwen's: neither brief.md
  # nor any packet\ file is named, counts only (final review, Fable F2). out$untrusted_brief: a handover (Task 12 round 1, M5).
  suspect <- any(names_out %in% UNTRUSTED_RUN_NAMES)
  untrusted <- suspect || isTRUE(out$untrusted_brief)
  after_gate <- isTRUE(out$after_gate) || suspect || !isTRUE(final_gate_ok) ||
    (kind %in% c("gate", "harness") && last_gate_failed(run_id))
  if (!isTRUE(final_gate_ok)) out$note <- c(out$note, FINAL_GATE_NOTE)
  extra <- c(if (!is.null(out$note)) c("", "## What the relay saw", "", out$note),
             if (length(names_out) && !identical(kind, "outside")) {
               ok <- names_out[names_out %in% names(OUTSIDE_GLOSS)]
               c("", "## Also changed outside the workspace", "",
                 paste0("While this round ran, something outside the workspace changed: ",
                        if (length(ok)) paste0(ok, " (", OUTSIDE_GLOSS[ok], ")", collapse = ", ") else "see logs/driver.log",
                        ". Check it in your own terminal before you let the run go on."))
             })
  body <- switch(kind,
    carl = return(c(carl_briefing(run_id, st, out$review_file), list(after_gate = FALSE, untrusted = untrusted))),
    gate = briefing_body(run_id, "gate", hits = last_gate_hits(run_id), after_gate = TRUE,
                         answer = if (is.character(out$answer_file) && is.character(out$answer_said))
                           list(file = out$answer_file, said = out$answer_said),
                         review = if (is.character(out$review_file) && is.character(out$review_said))
                           list(file = out$review_file, said = out$review_said)),
    refused = briefing_body(run_id, "refused"),
    outside = briefing_body(run_id, "outside", names = names_out),
    ceiling = briefing_body(run_id, "ceiling"),
    handover = briefing_body(run_id, "handover", after_gate = after_gate, snapshot_ok = snapshot_ok),
    harness = briefing_body(run_id, "harness", message = if (is.character(out$message) && length(out$message) == 1L) out$message,
                            after_gate = after_gate),
    takeover_failed = briefing_body(run_id, "takeover_failed",
                                    reason = if (is.character(out$reason)) out$reason else
                                      if (identical(st$step, "review_after_sonnet")) "not_approved" else "no_result",
                                    after_gate = after_gate, snapshot_ok = snapshot_ok),
    done = briefing_body(run_id, "done", unscannable = if (is.numeric(st$base_unscannable)) as.integer(st$base_unscannable) else NA_integer_,
                         after_gate = after_gate, snapshot_ok = snapshot_ok),
    stop("no briefing for kind ", kind, call. = FALSE))
  list(body = c(body, extra), cause = "relay", after_gate = after_gate, untrusted = untrusted)
}

# After a stop, a refusal, a handover or done: the briefing, then the ping. A failing briefing never loses the stop
# (ruling T11.18): a fixed line goes to the driver log, the ping still goes out and the status stays. Before a done,
# takeover_failed or handover briefing the review repo gets a snapshot and then a recorded gate run (ruling T11.17; the
# handover is `relay handover`, Task 12, ruling T12.z): the briefing lists changed files only for the HEAD that gate
# passed. That pair runs in its own tryCatch (review round 1, M7): when it does not pass, the briefing is still written,
# with counts only and a fixed sentence saying why. `out$after_gate = TRUE` forces counts only (a handover after a gate stop).
# The stop record also gets `answers`: what answers\ held before the briefing was written (answers_at_stop(), dry-run fix 6,
# round 2, I1); `continue` takes an answer as Carl's only when it is new or changed since (answer_is_carls()). It is taken
# here, after this driver run's last round and before Carl hears of the stop, and drive() clears the stop record when it
# next starts, so no Qwen round runs between this record and `continue` reading it. When it cannot be taken the record has
# no `answers` and no answer is taken as Carl's at that continue (fail closed).
conclude <- function(run_id, out) {
  at_stop <- tryCatch(answers_at_stop(run_id), error = function(e) NULL)
  st <- read_state(run_id)
  kind <- if (identical(st$status, "done")) "done" else st$stop$kind
  ping_kind <- switch(st$status, done = "done", handed_over = "handover", kind)
  final_gate_ok <- TRUE
  snapshot_ok <- TRUE   # FALSE when the final snapshot did not complete: HEAD may not hold the final clone (round 1, M1)
  if (kind %in% c("done", "takeover_failed", "handover")) {
    final_gate_ok <- tryCatch({
      snapshot_ok <- FALSE
      snapshot(run_id, kind)
      snapshot_ok <- TRUE
      identical(gated_review_tree(run_id, paste0(kind, "_tree"))$result, "pass")
    }, error = function(e) {
      driver_error_log(run_id, paste(kind, "snapshot and gate"), e)
      log_quiet(run_id, sprintf("briefing: the snapshot or gate before the %s briefing failed (message in logs/driver_errors.log)",
                                shown(kind, BRIEFING_KINDS)))
      FALSE
    })
  }
  # The run's measurement (Task 13) when the run has ended: done, handed over, refused or takeover_failed. After the final
  # snapshot, before the briefing, in its own tryCatch: a failure never loses the stop (ruling T11.18).
  if (st$status %in% c("done", "handed_over", "refused") || identical(kind, "takeover_failed")) {
    tryCatch(run_summary(run_id, status = if (identical(kind, "takeover_failed")) "takeover_failed" else st$status,
                         closing = if (kind %in% STOP_KINDS) kind),
             error = function(e) {
               driver_error_log(run_id, "summary", e)
               log_quiet(run_id, "summary: SUMMARY.md could not be written (message in logs/driver_errors.log)")
             })
  }
  path <- tryCatch({
    st <- read_state(run_id)
    b <- briefing_parts(run_id, st, kind, out, final_gate_ok, snapshot_ok)
    write_briefing(run_id, kind, b$body, cause = b$cause, after_gate = b$after_gate, untrusted_brief = b$untrusted)
  }, error = function(e) {
    driver_error_log(run_id, paste(kind, "briefing"), e)
    log_quiet(run_id, sprintf("briefing: the %s briefing could not be written (message in logs/driver_errors.log)",
                              shown(kind, BRIEFING_KINDS)))
    NULL
  })
  # The number the briefing actually got, from its file name (final review M6); none when it was not written.
  n <- if (is.character(path) && length(path) == 1L) as.integer(sub("^([0-9]+)-.*$", "\\1", basename(path)))
  tryCatch({
    s <- read_state(run_id)$stop
    if (is.list(s)) {
      s["briefing"] <- list(path)
      s["n"] <- list(n)
      if (!is.null(at_stop)) s["answers"] <- list(at_stop)
      update_state(run_id, stop = s)
    }
  }, error = function(e) {
    driver_error_log(run_id, "recording the briefing", e)
    log_quiet(run_id, "briefing: its path could not be recorded in the state (message in logs/driver_errors.log)")
  })
  tryCatch(ping(run_id, ping_kind), error = function(e) {
    driver_error_log(run_id, "ping", e)
    log_quiet(run_id, "ping: failed (message in logs/driver_errors.log)")
  })
  invisible(path)
}

# --- the loop -----------------------------------------------------------------------------------------------------------

# Run step st$step and return its outcome. An R error becomes harness_error: its message goes to
# logs\driver_errors.log, the driver log gets a fixed line. `snapshot_first`: a label (carl-<n>) for a snapshot() taken
# before the step (a review step or the takeover resumed after any stop: drive_loop()).
run_step <- function(run_id, st, snapshot_first = NULL) {
  out <- tryCatch({
    fn <- switch(st$step, gate_ws = step_gate_ws, plan = step_plan, plan_review = step_plan_review,
                 implement = step_implement, review = step_review, fix = step_fix, plan_revise = step_plan_revise,
                 sonnet = step_sonnet, review_after_sonnet = step_review_after_sonnet, done = step_done)
    if (is.null(fn)) stop("no executor for this step", call. = FALSE)
    if (!is.null(snapshot_first)) {
      snapshot(run_id, snapshot_first)
      log_event(run_id, sprintf("step %s: a new snapshot of the clone (%s) before the step, so Carl's edits count",
                                shown(st$step, DRIVER_STEPS), snapshot_first))
    }
    fn(run_id, st)
  }, error = function(e) {
    driver_error_log(run_id, paste("step", st$step), e)
    log_quiet(run_id, sprintf("step %s: an R error stopped the step (message in logs/driver_errors.log)", shown(st$step, DRIVER_STEPS)))
    step_out("harness_error")
  })
  if (!is.list(out) || !is.character(out$event) || length(out$event) != 1L || !out$event %in% DRIVER_EVENTS) {
    log_event(run_id, sprintf("step %s: the step returned no known event", shown(st$step, DRIVER_STEPS)))
    out <- step_out("harness_error")
  }
  out
}

# Write the fields where `new` differs from `old` (both whole states; `old` read after the step, ruling T11.1).
apply_state <- function(run_id, old, new) {
  fields <- setdiff(STATE_FIELDS, c("run_id", "updated"))
  changed <- fields[!vapply(fields, function(f) identical(old[[f]], new[[f]]), NA)]
  if (length(changed)) do.call(update_state, c(list(run_id), new[changed]))
  invisible(NULL)
}

# An R error outside a step (state I/O in the loop, conclude()'s first read): a fixed line in the driver log, the run
# stopped with kind harness at its current step where the state can still be written, and a `harness` ping, so Carl
# hears of it (review round 1, M10). No briefing: the state that would feed one may be what failed. The ping is
# `harness` only while the status was still `running` (or cannot be read): a run whose end or stop was already written
# is pinged with that end or stop kind instead, never told it hit a harness problem (Task 11 round 1, N2).
driver_failed <- function(run_id, e) {
  driver_error_log(run_id, "driver", e)
  log_quiet(run_id, "driver: an R error outside a step stopped the driver (message in logs/driver_errors.log)")
  kind <- tryCatch({
    st <- read_state(run_id)
    if (identical(st$status, "running")) {
      update_state(run_id, status = "stopped",
                   stop = list(kind = "harness", resume_step = st$step, briefing = NULL, n = NULL, what = NULL))
      "harness"
    } else {
      k <- switch(st$status, done = "done", handed_over = "handover", if (is.list(st$stop)) st$stop$kind)
      if (is.character(k) && length(k) == 1L && k %in% PING_KINDS) k else "harness"
    }
  }, error = function(e2) "harness")
  try(ping(run_id, kind), silent = TRUE)
  invisible(NULL)
}

# Run `run_id` until its status is no longer `running`: in one state write, record the driver's pid and create time,
# clear the last stop and (a run resumed after a plan-revision ceiling starts a new plan revision) count that revision;
# a review step or the takeover (step sonnet) resumed after any stop, or with no stop record, first takes a snapshot of
# the clone labelled carl-<n>, so that an edit made there while the run was stopped is reviewed and gated before any
# Claude call (final review I1, dry-run fix 4 and its round 1); then per
# step: add the active time (a run over its hours ceiling stops with `ceiling`, resuming the current step; never at
# `done`, an approved run), run the step, add the step's own active time, apply next_step() to the state read
# after the step and write the changes. A stop, refusal, handover or done ends with its briefing and ping (conclude()); a
# stop whose outcome names outside-world checks keeps them in its stop record (`names`, for a later handover: Task 12
# round 1, M5). The driver refuses to run (a fixed line in the driver log, no state change) while the state records
# another live process as the run's driver; a record naming this process or one of its ancestors (the launcher
# launch_detached() recorded) is taken over (Task 12 round 1, I1). Everything runs inside driver_failed()'s guard.
drive <- function(run_id) {
  tryCatch(drive_loop(run_id), error = function(e) driver_failed(run_id, e))
  invisible(tryCatch(read_state(run_id), error = function(e) NULL))
}

drive_loop <- function(run_id) {
  st <- read_state(run_id)
  if (!identical(st$status, "running")) {
    log_event(run_id, "driver: not started, the run is not running")
    return(invisible(NULL))
  }
  if (driver_running(st) && !recorded_driver_is_me(st)) {
    log_event(run_id, "driver: not started, another live process is recorded as this run's driver")
    return(invisible(NULL))
  }
  resumed_revision <- is.list(st$stop) && identical(st$stop$kind, "ceiling") && identical(st$stop$what, "revisions") &&
    identical(st$step, "plan_revise")
  # A review step or the takeover (Claude) resumed after any stop (or with no stop record, e.g. after `relay stop`) works
  # on a fresh snapshot of the clone first: any edit in the clone made while the run was stopped is reviewed and gated
  # (final review, Opus I1; dry-run fix 4 and its round 1, I1). The step then gates as always.
  n_stop <- suppressWarnings(as.integer(if (is.list(st$stop)) st$stop$n))
  carl_snapshot <- if (isTRUE(st$step %in% c("plan_review", "review", "sonnet", "review_after_sonnet"))) {
    sprintf("carl-%d", if (length(n_stop) == 1L && !is.na(n_stop)) n_stop else as.integer(st$briefing_count))
  }
  update_state(run_id, plan_revisions = as.integer(st$plan_revisions) + if (resumed_revision) 1L else 0L,
               driver_pid = Sys.getpid(), driver_created = self_created(), stop = NULL)
  log_event(run_id, sprintf("driver: started at step %s (pid %d)", shown(st$step, DRIVER_STEPS), Sys.getpid()))
  t_mark <- proc.time()[["elapsed"]]
  add_active <- function() {   # the active time since the last mark, added to the state as stored now
    now <- proc.time()[["elapsed"]]
    s <- update_state(run_id, active_seconds = as.numeric(read_state(run_id)$active_seconds) + (now - t_mark))
    t_mark <<- now
    s
  }
  repeat {
    st <- read_state(run_id)
    if (!identical(st$status, "running")) break
    st <- add_active()
    if (!identical(st$step, "done") && as.numeric(st$active_seconds) > driver_hours_cap_s(st)) {
      apply_state(run_id, st, stop_state(st, "ceiling", st$step, what = "hours"))
      log_event(run_id, sprintf("step %s: the active-time ceiling is reached", shown(st$step, DRIVER_STEPS)))
      conclude(run_id, step_out("ceiling"))
      break
    }
    out <- run_step(run_id, st, snapshot_first = carl_snapshot)
    carl_snapshot <- NULL                 # only before the first step of this driver run
    st <- add_active()                    # the step's own time; also the state as it is after the step (T11.1)
    answer_review <- isTRUE(out$answer_review)
    new <- tryCatch(next_step(st, out$event, answer = answer_review), error = function(e) {
      log_event(run_id, sprintf("step %s: the event %s has no transition; harness stop", shown(st$step, DRIVER_STEPS),
                                shown(out$event, DRIVER_EVENTS)))
      next_step(st, "harness_error")
    })
    if (identical(new$status, "stopped") && length(out$names)) new$stop$names <- as.character(out$names)
    if (identical(new$status, "stopped") && length(out$fields)) new$stop$fields <- as.character(out$fields)   # F1: put back
    # option A: a gate stop keeps the shas its hit named (stop$gate_shas), and they are appended to the run's
    # gate_shas_seen (unique, never cleared; the driver clears the stop at start, not this). Answer scans and the
    # review-to-Qwen scan carry no gate_shas, so a stop from them adds nothing.
    if (identical(new$status, "stopped") && length(out$gate_shas)) {
      new$stop$gate_shas <- as.character(out$gate_shas)
      new$gate_shas_seen <- union(as.character(st$gate_shas_seen), as.character(out$gate_shas))
    }
    apply_state(run_id, st, new)
    answer_revision <- answer_review && identical(st$step, "plan_review") && identical(new$status, "running") &&
      identical(new$step, "plan_revise")
    log_event(run_id, sprintf("step %s: %s -> %s%s", shown(st$step, DRIVER_STEPS), shown(out$event, DRIVER_EVENTS),
                              if (identical(new$status, "running")) shown(new$step, DRIVER_STEPS) else
                                paste(c(shown(new$status, RUN_STATUSES), if (!is.null(new$stop$kind)) shown(new$stop$kind, BRIEFING_KINDS)),
                                      collapse = " "),
                              if (answer_revision) paste0(" ", DRIVER_ANSWER_REVISION_NOTE) else ""))
    if (!identical(new$status, "running")) {
      conclude(run_id, out)
      break
    }
  }
  invisible(NULL)
}
