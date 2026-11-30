# Task 11: the driver's state machine next_step() (relay/R/driver.R), one test per row of the plan's transition table
# plus the counters, the ceilings and purity. next_step() does no I/O, so these tests build states in memory only.

# A state with the fields next_step() reads; `...` overrides them.
mk <- function(...) {
  st <- list(run_id = "toy-1", step = "gate_ws", status = "running", plan_stage = TRUE, plan_version = 0L, fix_round = 0L,
             plan_revisions = 0L, bonus = list(revise = 0L, hours = 0L), has_code = FALSE, stop = NULL)
  set <- list(...)
  for (k in names(set)) st[k] <- list(set[[k]])
  st
}

expect_stopped <- function(st, kind, resume) {
  expect_equal(st$status, "stopped")
  expect_equal(st$stop$kind, kind)
  expect_equal(st$stop$resume_step, resume)
  expect_equal(st$step, resume)                                       # a stopped run sits at its resume step
}

test_that("gate_ws: pass goes to plan with a plan stage, else to implement", {
  expect_equal(next_step(mk(plan_stage = TRUE), "pass")$step, "plan")
  expect_equal(next_step(mk(plan_stage = FALSE), "pass")$step, "implement")
  expect_equal(next_step(mk(plan_stage = TRUE), "pass")$status, "running")
})

test_that("gate_ws: refused ends the run as refused", {
  st <- next_step(mk(), "refused")
  expect_equal(st$status, "refused"); expect_equal(st$stop$kind, "refused"); expect_null(st$stop$resume_step)
})

test_that("plan: round_done goes to plan_review", {
  expect_equal(next_step(mk(step = "plan"), "round_done")$step, "plan_review")
})

test_that("plan_review: approved goes to implement, resets fix_round and raises plan_version", {
  st <- next_step(mk(step = "plan_review", fix_round = 2L, plan_version = 1L), "approved")
  expect_equal(st$step, "implement"); expect_equal(st$fix_round, 0L); expect_equal(st$plan_version, 2L)
  # second final review C2: the approving review is recorded, for its Minor points (also after an answer review)
  expect_equal(next_step(mk(step = "plan_review", last_review = "C:\\w\\logs\\plan-2.review.md"), "approved")$approved_plan_review,
               "C:\\w\\logs\\plan-2.review.md")
  expect_equal(next_step(mk(step = "plan_review", last_review = "C:\\w\\logs\\answer-1.review.md"), "approved", answer = TRUE)$approved_plan_review,
               "C:\\w\\logs\\answer-1.review.md")
  expect_null(next_step(mk(step = "review", has_code = TRUE, last_review = "x"), "approved")$approved_plan_review)   # a code review: not set
})

test_that("plan_review: revise_plan and needs_fixes go to plan_revise below the ceiling, raising plan_revisions", {
  for (ev in c("revise_plan", "needs_fixes")) {
    st <- next_step(mk(step = "plan_review", plan_revisions = 2L), ev)
    expect_equal(st$step, "plan_revise", info = ev); expect_equal(st$plan_revisions, 3L, info = ev)
    expect_equal(st$status, "running", info = ev)
  }
})

test_that("plan_review: revise_plan at the ceiling stops with ceiling (revisions), resuming plan_revise", {
  for (ev in c("revise_plan", "needs_fixes")) {
    st <- next_step(mk(step = "plan_review", plan_revisions = 3L), ev)
    expect_stopped(st, "ceiling", "plan_revise"); expect_equal(st$stop$what, "revisions")
    expect_equal(st$plan_revisions, 3L)                               # counted when the revision starts, not at the stop
  }
})

test_that("implement: round_done goes to review and sets has_code", {
  st <- next_step(mk(step = "implement"), "round_done")
  expect_equal(st$step, "review"); expect_true(st$has_code)
})

test_that("review: approved goes to done", {
  st <- next_step(mk(step = "review", has_code = TRUE), "approved")
  expect_equal(st$step, "done"); expect_equal(st$status, "running")    # step_done still runs
})

test_that("review: needs_fixes goes to fix below F, raising fix_round", {
  st <- next_step(mk(step = "review", fix_round = 0L), "needs_fixes")
  expect_equal(st$step, "fix"); expect_equal(st$fix_round, 1L)
  st <- next_step(mk(step = "review", fix_round = 1L), "needs_fixes")
  expect_equal(st$step, "fix"); expect_equal(st$fix_round, 2L)
})

test_that("a third fix round goes to sonnet", {
  st <- next_step(mk(step = "review", fix_round = 2L), "needs_fixes")
  expect_equal(st$step, "sonnet"); expect_equal(st$fix_round, 2L); expect_equal(st$status, "running")
})

test_that("review: revise_plan goes as for plan_review", {
  st <- next_step(mk(step = "review", plan_revisions = 0L), "revise_plan")
  expect_equal(st$step, "plan_revise"); expect_equal(st$plan_revisions, 1L)
  expect_stopped(next_step(mk(step = "review", plan_revisions = 3L), "revise_plan"), "ceiling", "plan_revise")
})

test_that("fix: round_done goes to review", {
  st <- next_step(mk(step = "fix", fix_round = 1L), "round_done")
  expect_equal(st$step, "review"); expect_equal(st$fix_round, 1L)
})

test_that("plan_revise: round_done goes to plan_review", {
  st <- next_step(mk(step = "plan_revise", plan_revisions = 1L), "round_done")
  expect_equal(st$step, "plan_review"); expect_equal(st$plan_revisions, 1L)
})

test_that("sonnet: round_done goes to review_after_sonnet", {
  expect_equal(next_step(mk(step = "sonnet"), "round_done")$step, "review_after_sonnet")
})

test_that("sonnet takeover_failed hands over", {
  st <- next_step(mk(step = "sonnet"), "takeover_failed")
  expect_equal(st$status, "handed_over"); expect_equal(st$stop$kind, "takeover_failed"); expect_null(st$stop$resume_step)
})

test_that("review_after_sonnet: approved goes to done", {
  expect_equal(next_step(mk(step = "review_after_sonnet"), "approved")$step, "done")
})

test_that("review_after_sonnet: needs_fixes or revise_plan hands over (takeover_failed)", {
  for (ev in c("needs_fixes", "revise_plan")) {
    st <- next_step(mk(step = "review_after_sonnet", fix_round = 2L), ev)
    expect_equal(st$status, "handed_over", info = ev); expect_equal(st$stop$kind, "takeover_failed", info = ev)
  }
})

test_that("needs_carl at review, plan_review and review_after_sonnet stops for Carl at the same step", {
  for (s in c("review", "plan_review", "review_after_sonnet")) expect_stopped(next_step(mk(step = s), "needs_carl"), "carl", s)
})

test_that("gate_hit at any step stops with gate, resuming the same step", {
  for (s in DRIVER_STEPS) expect_stopped(next_step(mk(step = s), "gate_hit"), "gate", s)
})

test_that("harness_error at any step stops with harness, resuming the same step", {
  for (s in DRIVER_STEPS) expect_stopped(next_step(mk(step = s), "harness_error"), "harness", s)
})

test_that("outside_stop resumes the step this round's success leads to, with its other changes", {
  expect_stopped(next_step(mk(step = "plan"), "outside_stop"), "outside", "plan_review")
  st <- next_step(mk(step = "implement"), "outside_stop")
  expect_stopped(st, "outside", "review"); expect_true(st$has_code)
  expect_stopped(next_step(mk(step = "fix", fix_round = 1L), "outside_stop"), "outside", "review")
  expect_stopped(next_step(mk(step = "plan_revise"), "outside_stop"), "outside", "plan_review")
  expect_stopped(next_step(mk(step = "sonnet"), "outside_stop"), "outside", "review_after_sonnet")
})

test_that("outside_before (found before a round or a Claude call started) resumes the same step at any step (final review F1)", {
  for (s in DRIVER_STEPS) {
    st <- next_step(mk(step = s), "outside_before")
    expect_stopped(st, "outside", s)
    expect_identical(st$has_code, mk(step = s)$has_code)
  }
})

test_that("done: pass ends the run as done", {
  st <- next_step(mk(step = "done"), "pass")
  expect_equal(st$status, "done"); expect_null(st$stop)
})

test_that("an event the step cannot have is an error, as is an unknown event or step", {
  expect_error(next_step(mk(step = "review"), "round_done"), "cannot happen")
  expect_error(next_step(mk(step = "review"), "outside_stop"), "cannot happen")
  expect_error(next_step(mk(step = "plan"), "approved"), "cannot happen")
  expect_error(next_step(mk(step = "review"), "maybe"), "unknown event")
  expect_error(next_step(mk(step = "nowhere"), "pass"), "not a driver step")
})

test_that("fix rounds restart after an approved plan revision", {
  st <- mk(step = "review", fix_round = 2, plan_revisions = 1)
  st <- next_step(st, "revise_plan"); st <- next_step(st, "round_done"); st <- next_step(st, "approved")
  expect_equal(st$fix_round, 0); expect_equal(st$step, "implement")
})

test_that("a fourth plan revision stops for Carl", {
  st <- mk(step = "plan_review")
  for (k in 1:3) {
    st <- next_step(st, "revise_plan"); expect_equal(st$step, "plan_revise"); expect_equal(st$plan_revisions, k)
    st <- next_step(st, "round_done")
  }
  st <- next_step(st, "revise_plan")
  expect_stopped(st, "ceiling", "plan_revise"); expect_equal(st$stop$what, "revisions")
})

test_that("trial fix 7: a plan revision that follows the review of Carl's answer at plan_review does not count against the ceiling", {
  for (ev in c("revise_plan", "needs_fixes")) {
    st <- next_step(mk(step = "plan_review", plan_revisions = 1L), ev, answer = TRUE)
    expect_equal(st$step, "plan_revise", info = ev); expect_equal(st$plan_revisions, 1L, info = ev)
    expect_equal(st$status, "running", info = ev)
    # also at the ceiling: it is no revision of Qwen's making
    st <- next_step(mk(step = "plan_review", plan_revisions = 3L), ev, answer = TRUE)
    expect_equal(st$step, "plan_revise", info = ev); expect_equal(st$plan_revisions, 3L, info = ev)
  }
  # an ordinary revision still counts; the answer flag changes nothing else
  expect_equal(next_step(mk(step = "plan_review", plan_revisions = 1L), "needs_fixes")$plan_revisions, 2L)
  expect_equal(next_step(mk(step = "plan_review"), "approved", answer = TRUE)$step, "implement")
  expect_stopped(next_step(mk(step = "plan_review"), "needs_carl", answer = TRUE), "carl", "plan_review")
  # only at plan_review: an answer review at the code review that routes to a revision counts as today
  expect_equal(next_step(mk(step = "review", plan_revisions = 0L), "revise_plan", answer = TRUE)$plan_revisions, 1L)
  expect_stopped(next_step(mk(step = "review", plan_revisions = 3L), "revise_plan", answer = TRUE), "ceiling", "plan_revise")
})

test_that("trial fix 7: answer revisions in between, the ceiling still stops at the fourth ordinary revision", {
  st <- mk(step = "plan_review")
  for (k in 1:3) {
    st <- next_step(st, "revise_plan"); expect_equal(st$plan_revisions, k)
    st <- next_step(st, "round_done")
    st <- next_step(st, "revise_plan", answer = TRUE); expect_equal(st$step, "plan_revise"); expect_equal(st$plan_revisions, k)
    st <- next_step(st, "round_done")
  }
  st <- next_step(st, "needs_fixes")
  expect_stopped(st, "ceiling", "plan_revise"); expect_equal(st$stop$what, "revisions"); expect_equal(st$plan_revisions, 3L)
})

test_that("a ceiling bonus allows one more plan revision", {
  st <- next_step(mk(step = "plan_review", plan_revisions = 3L, bonus = list(revise = 1L, hours = 0L)), "revise_plan")
  expect_equal(st$step, "plan_revise"); expect_equal(st$plan_revisions, 4L); expect_equal(st$status, "running")
  st <- next_step(next_step(st, "round_done"), "revise_plan")
  expect_stopped(st, "ceiling", "plan_revise")
})

test_that("two fix rounds per plan version, counted from the review", {
  st <- mk(step = "review", has_code = TRUE)
  st <- next_step(st, "needs_fixes"); expect_equal(st$step, "fix")
  st <- next_step(st, "round_done")
  st <- next_step(st, "needs_fixes"); expect_equal(st$step, "fix")
  st <- next_step(st, "round_done")
  st <- next_step(st, "needs_fixes"); expect_equal(st$step, "sonnet")
})

test_that("the hours ceiling is 10 h plus 4 h per granted bonus", {
  expect_equal(driver_hours_cap_s(mk()), 10 * 3600)
  expect_equal(driver_hours_cap_s(mk(bonus = list(revise = 0L, hours = 2L))), 18 * 3600)
  st <- stop_state(mk(step = "fix"), "ceiling", "fix", what = "hours")
  expect_stopped(st, "ceiling", "fix"); expect_equal(st$stop$what, "hours")
})

test_that("next_step does no I/O", {
  # RELAY_WORK and RELAY_STATE on a drive that does not exist: any read or write of a run folder would fail (T11.6)
  candidates <- rev(LETTERS[4:26])
  missing <- candidates[!dir.exists(paste0(candidates, ":/"))][1]
  expect_false(is.na(missing))
  withr::local_envvar(RELAY_WORK = paste0(missing, ":\\no\\such\\work"), RELAY_STATE = paste0(missing, ":\\no\\such\\state"),
                      RELAY_ROOT = paste0(missing, ":\\no\\such\\root"))
  for (s in DRIVER_STEPS) for (ev in DRIVER_EVENTS) {
    r <- tryCatch(next_step(mk(step = s), ev), error = function(e) e)
    if (inherits(r, "error")) expect_match(conditionMessage(r), "cannot happen", info = paste(s, ev))   # only refusals
    else expect_true(is.list(r), info = paste(s, ev))
  }
  expect_false(dir.exists(paste0(missing, ":\\no")))
})
