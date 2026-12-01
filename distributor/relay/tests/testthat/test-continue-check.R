# Task 5b: the outside check at `continue` (continue_outside_check() in commands.R) and the dialog for outside stops
# (resume_plan()'s outside branch). The dialog is always the fake (relay/tests/fakes/fake_dialog.R): a scenario file
# that answers with the test's mode and counts its calls (n_calls()); "no dialog" is asserted by the count staying 0,
# never by the absence of a stop alone. Vouches land through vouch_in_test() or, where a test says so, through
# cmd_vouch() and the fake vouch (RELAY_FAKE_VOUCH_STATE_ALLOW, the state allow list under the constant
# ALLOW_LIST_FILE_NAME). "state.json byte-identical" compares the file's bytes before and after. A test that
# creates another run uses a private RELAY_WORK (set before the fixture), so runs_gate_shas() sees only this
# test's runs. The helpers carry a cc_ prefix: the command tests' cmd_run(), mock_launch(), drive_here() and the
# drive tests' dialog_scenario() and gate_stop_run() are not loaded by this run's test filter, and the full suite
# must not see two definitions of them.

# Run a command function: its exit status, what it printed (stdout) and what it said with message() (as
# test-commands.R's cmd_run()).
cc_run <- function(expr) {
  msgs <- character()
  out <- utils::capture.output(res <- withCallingHandlers(expr, message = function(m) {
    msgs <<- c(msgs, conditionMessage(m))
    invokeRestart("muffleMessage")
  }))
  list(status = res, out = out, msg = paste(msgs, collapse = ""))
}

# launch_detached() replaced by a recorder (no process is started); `rec$ids` are the runs it was asked to start
# (as test-commands.R's mock_launch()).
cc_launch <- function(env = parent.frame()) {
  rec <- new.env()
  rec$ids <- character()
  mock_relay_fn("launch_detached", function(run_id) { rec$ids <- c(rec$ids, run_id); invisible(TRUE) }, env = env)
  rec
}

# The fixture's dialog scenario: it answers with `mode` (yes, no, exit2, hang) and counts its calls (as
# test-drive.R's dialog_scenario()).
cc_dialog <- function(fx, mode, env = parent.frame()) {
  scen <- file.path(fx$d, "dialog.scn")
  write_lf(mode, scen)
  withr::local_envvar(RELAY_FAKE_DIALOG_SCENARIO = scen, .local_envir = env)
  scen
}

# drive() in this process, as the driver would run it; the pid it records is this test process, which is not a driver
# that outlives the call, so the record is cleared (as test-commands.R's drive_here()).
cc_drive_here <- function(id) {
  drive(id)
  update_state(id, driver_pid = NULL, driver_created = NULL)
}

# A run stopped on a carl question at review, its packet holding REPORT.md (as test-commands.R's stopped_carl_fixture()).
cc_carl_stop <- function(env = parent.frame()) {
  fx <- drive_fixture(oc = c("edit R/f.R; report Implemented", "edit R/f.R; report Fixed"),
                      claude = c("ok:carl", "ok:fixes", "ok:approved"),
                      texts = list(carl = CARL, fixes = NEEDS_FIXES, approved = APPROVED), env = env)
  cc_drive_here(fx$id)
  stopifnot(identical(read_state(fx$id)$stop$kind, "carl"))
  fx
}

# The state.json's bytes, for the "byte-identical" checks.
cc_state_bytes <- function(fx) readBin(fx$p$state, "raw", file.size(fx$p$state))

# The fingerprints record with its run_state and run_control values dropped: the record is taken before continue's own
# state write (run_state: state.json itself) and, for an answered stop, before continue's answer handling writes the
# run_control fields answer_shas, carl_answers and pending_answer (RUN_CONTROL_FIELDS). Those two labels are one or
# two writes stale by construction; the rest of the record proves it was re-taken.
cc_drop_written <- function(r) { r$stop$run_state <- NULL; r$stop$run_control <- NULL; r }

# The one line cmd_vouch() prints, with the test's counts (the spec's exact wording, as test-vouch.R's vouch_line()).
cc_vouch_line <- function(k, n, a, m) {
  sprintf("vouch: %d of %d file(s) vouched; %d not added by the guard (you declined in its dialog, or an older version of the file was vouched at the same path: a known guard bug, fixed in the next task); %d hit(s) a vouch cannot clear (lines added in the diff, or a file name)", k, n, a, m)
}

# The pid of a process that has finished: ps reports it as not running (as test-commands.R's finished_pid()).
cc_dead_pid <- function() {
  done <- processx::process$new(file.path(R.home("bin"), "Rscript.exe"),
                                c("--vanilla", file.path(relay_root(), "relay", "tests", "fakes", "fake_sleep.R"), "0"))
  done$wait(30000)
  pid <- done$get_pid()
  stopifnot(!pid %in% ps::ps_pids())
  pid
}

# Another run (under the test's RELAY_WORK) and a file in its review folder whose sha is in its gate_shas_seen: a
# vouch of the file is a gate-stop row (a silent verdict) (as test-drive.R's gate_stop_run()).
cc_gate_stop_run <- function(env = parent.frame()) {
  other <- toy_run(workspace_source(env = env), env = env)
  hit <- file.path(run_paths(other)$review, "hit.txt")
  write_lf("hit content", hit)
  update_state(other, gate_shas_seen = file_sha256(hit))
  hit
}

# A private claude dir with a skills folder the test changes while the run is stopped (a claude_skills change).
cc_skills_dir <- function(env = parent.frame()) {
  cdir <- withr::local_tempdir(.local_envir = env)
  dir.create(file.path(cdir, "skills"), recursive = TRUE)
  write_lf("initial skill", file.path(cdir, "skills", "s.md"))
  withr::local_envvar(RELAY_CLAUDE_DIR = cdir, .local_envir = env)
  file.path(cdir, "skills", "s.md")
}

test_that("gate stop on a REPORT.md hit; relay.R vouch vouches packet\\REPORT.md; continue prints the acceptance line, no dialog, the driver starts, and the review runs without an outside stop", {
  withr::local_envvar(RELAY_WORK = withr::local_tempdir())
  fx <- drive_fixture(oc = "write R/f.R|1; report Done, see XQ12345.", claude = "ok:approved",
                      texts = list(approved = APPROVED))
  cc_drive_here(fx$id)
  st <- read_state(fx$id)
  stopifnot(identical(st$status, "stopped"), identical(st$stop$kind, "gate"), identical(st$step, "review"))
  expect_true(any(grepl("REPORT.md", last_gate_hits(fx$id)$file, fixed = TRUE)))   # the gate stopped on the packet's report
  dscen <- cc_dialog(fx, "no")                                 # a dialog would say no: the silent verdict must not ask one
  rec <- cc_launch()
  withr::local_envvar(RELAY_FAKE_VOUCH_STATE_ALLOW = file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME))
  v <- cc_run(cmd_vouch(fx$id))
  expect_equal(v$status, 0L, info = v$msg)
  expect_identical(v$out, cc_vouch_line(1, 1, 0, 0))
  expect_false(grepl("REPORT.md", paste(v$out, collapse = ""), fixed = TRUE))      # no path, ever
  r <- cc_run(cmd_continue(fx$id))
  expect_equal(r$status, 0L, info = r$msg)
  expect_match(paste(r$out, collapse = "\n"),
               "continue: accepted 1 new allow-list row(s) vouching the file(s) the gate stopped on (rows 2)", fixed = TRUE)
  expect_equal(n_calls(dscen), 0L)                              # no dialog: the silent verdict accepted without asking
  st <- read_state(fx$id)
  expect_equal(st$status, "running")
  expect_match(as.character(st$outside_warnings),
               "allow_list: 1 row(s) accepted (1 for a gate stop, 0 by your Yes); rows 2", fixed = TRUE)
  expect_false(any(grepl("REPORT.md", as.character(st$outside_warnings), fixed = TRUE)))
  expect_equal(st$outside_chain[["allow_list"]],
               allow_list_fp(file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME)))
  expect_equal(chain_changes(fx$id, outside_stop_tier(fx$id)), character())        # the chain is re-based
  expect_length(rec$ids, 1L)                                # the driver started
  cc_drive_here(fx$id)                                    # what the launched driver does
  expect_equal(read_state(fx$id)$status, "done")           # the review ran without an outside stop
  expect_equal(n_calls(dscen), 0L)
})

test_that("relay.R vouch on a hit file whose path was vouched at older content: continue then asks the dialog", {
  withr::local_envvar(RELAY_WORK = withr::local_tempdir())
  fx <- drive_fixture(oc = "write R/f.R|1; report Done, see XQ12345.", claude = "ok:approved",
                      texts = list(approved = APPROVED))
  cc_drive_here(fx$id)
  st <- read_state(fx$id)
  stopifnot(identical(st$stop$kind, "gate"), identical(st$step, "review"))
  dscen <- cc_dialog(fx, "no")
  withr::local_envvar(RELAY_FAKE_VOUCH_STATE_ALLOW = file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME))
  report <- file.path(fx$p$packet, "REPORT.md")
  vouch_in_test(fx, report)                                # the row, at the content the gate stopped on
  write_lf("New report, still see XQ12345.", report)       # the file changes
  st$stop$gate_shas <- unname(file_sha256(report))         # the gate stop now holds the new content's sha
  update_state(fx$id, stop = st$stop,
               gate_shas_seen = c(as.character(st$gate_shas_seen), unname(file_sha256(report))))
  v <- cc_run(cmd_vouch(fx$id))
  expect_equal(v$status, 0L, info = v$msg)
  expect_identical(v$out, cc_vouch_line(0, 1, 1, 0))       # the fake says Already vouched: no row added
  r <- cc_run(cmd_continue(fx$id))
  expect_equal(r$status, 2L, info = r$msg)
  expect_match(r$msg, "nothing was restarted: allow_list changed outside the workspace", fixed = TRUE)
  expect_equal(n_calls(dscen), 1L)                         # the dialog was asked exactly once
  txt <- readLines(paste0(dscen, ".text"), warn = FALSE)
  expect_true(any(grepl("allow_list (the data guard's allow list)", txt, fixed = TRUE)))
  expect_equal(read_state(fx$id)$status, "stopped")
  expect_equal(read_state(fx$id)$outside_chain[["allow_list"]], "absent")          # not re-based
  expect_false(grepl("REPORT.md", paste(c(r$out, r$msg), collapse = ""), fixed = TRUE))
})

test_that("the same row on a carl stop asks the dialog", {
  # A run that never stopped on a gate has no gate shas, so a row vouching its own packet\\REPORT.md is not a gate row.
  withr::local_envvar(RELAY_WORK = withr::local_tempdir())
  fx <- cc_carl_stop()
  vouch_in_test(fx, file.path(fx$p$packet, "REPORT.md"))
  write_lf("Take option A.", native_file(fx$p$answers, "answer-01.md"))
  dscen <- cc_dialog(fx, "no")
  rec <- cc_launch()
  r <- cc_run(cmd_continue(fx$id))
  expect_equal(r$status, 2L, info = r$msg)
  expect_equal(n_calls(dscen), 1L)                         # the dialog was asked
  expect_match(r$msg, "nothing was restarted: allow_list changed outside the workspace", fixed = TRUE)
  expect_length(rec$ids, 0L)
})

test_that("claude_skills changed while stopped: dialog yes -> outside_chain and fingerprints re-taken, the warning line, the driver starts; dialog no -> exit status 2 and state.json byte-identical", {
  check <- function(mode) {
    withr::local_envvar(RELAY_WORK = withr::local_tempdir())
    skill <- cc_skills_dir()
    fx <- cc_carl_stop()
    write_lf("changed skill", skill)                        # the change lands while the run is stopped
    write_lf("Take option A.", native_file(fx$p$answers, "answer-01.md"))
    dscen <- cc_dialog(fx, mode)
    rec <- cc_launch()
    before <- cc_state_bytes(fx)
    r <- cc_run(cmd_continue(fx$id))
    expect_equal(n_calls(dscen), 1L, info = mode)           # the check asked once
    txt <- readLines(paste0(dscen, ".text"), warn = FALSE)
    expect_equal(txt[1], sprintf("llm-relay run %s: continue", fx$id), info = mode)
    expect_true(any(grepl("claude_skills (your Claude Code skills folder)", txt, fixed = TRUE)), info = mode)
    if (identical(mode, "yes")) {
      expect_equal(r$status, 0L, info = r$msg)
      st <- read_state(fx$id)
      expect_equal(st$status, "running")
      expect_match(paste(r$out, collapse = "\n"), "continue: you confirmed the changes to claude_skills", fixed = TRUE)
      expect_match(as.character(st$outside_warnings), "confirmed by Carl at continue: claude_skills", fixed = TRUE)
      expect_match(log_text(fx$p$driver_log), "confirmed by Carl at continue: claude_skills", fixed = TRUE)
      expect_equal(chain_changes(fx$id, outside_stop_tier(fx$id)), character())     # the chain was re-taken
      expect_equal(cc_drop_written(st$fingerprints),
                   cc_drop_written(fingerprint_record(outside_fingerprints(fx$id))))
      expect_length(rec$ids, 1L)                                # the driver started
    } else {
      expect_equal(r$status, 2L, info = r$msg)
      expect_match(r$msg, "nothing was restarted: claude_skills changed outside the workspace", fixed = TRUE)
      expect_equal(cc_state_bytes(fx), before)                  # state.json byte-identical
      expect_length(rec$ids, 0L)
    }
  }
  check("yes")
  check("no")
})

test_that("a removed allow-list row while stopped asks the dialog; no -> refused", {
  withr::local_envvar(RELAY_WORK = withr::local_tempdir())
  fx <- drive_fixture(oc = c("edit R/f.R; report Implemented", "edit R/f.R; report Fixed"),
                      claude = c("ok:carl", "ok:fixes", "ok:approved"),
                      texts = list(carl = CARL, fixes = NEEDS_FIXES, approved = APPROVED))
  hit <- cc_gate_stop_run()
  vouch_in_test(fx, hit)                                     # the row is in the allow list when the run starts
  cc_drive_here(fx$id)
  stopifnot(identical(read_state(fx$id)$stop$kind, "carl"))
  write_lf(ALLOW_HEADER, file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME))   # the row removed while the run is stopped
  write_lf("Take option A.", native_file(fx$p$answers, "answer-01.md"))
  dscen <- cc_dialog(fx, "no")
  rec <- cc_launch()
  before <- cc_state_bytes(fx)
  r <- cc_run(cmd_continue(fx$id))
  expect_equal(r$status, 2L, info = r$msg)
  expect_equal(n_calls(dscen), 1L)
  expect_match(r$msg, "nothing was restarted: allow_list changed outside the workspace", fixed = TRUE)
  txt <- readLines(paste0(dscen, ".text"), warn = FALSE)
  expect_true(any(grepl("allow_list: a row was removed or edited", txt, fixed = TRUE)))
  expect_equal(cc_state_bytes(fx), before)                   # the refusal wrote nothing
  expect_length(rec$ids, 0L)
})

test_that("continue of an outside stop asks the dialog: yes -> as today; no -> refused, nothing written", {
  check <- function(mode) {
    withr::local_envvar(RELAY_WORK = withr::local_tempdir())
    skill <- cc_skills_dir()
    fx <- drive_fixture(oc = "edit R/f.R; report Implemented", claude = "ok:approved",
                        texts = list(approved = APPROVED))
    write_lf("changed skill", skill)                         # the outside change the stop is about
    update_state(fx$id, status = "stopped", step = "review",
                 stop = list(kind = "outside", resume_step = "review", briefing = NULL, n = 1L, what = NULL,
                             names = "claude_skills"))
    dscen <- cc_dialog(fx, mode)
    rec <- cc_launch()
    before <- cc_state_bytes(fx)
    r <- cc_run(cmd_continue(fx$id))
    expect_equal(n_calls(dscen), 1L, info = mode)            # the stop was asked about once
    txt <- readLines(paste0(dscen, ".text"), warn = FALSE)
    expect_true(any(grepl("claude_skills (your Claude Code skills folder)", txt, fixed = TRUE)), info = mode)
    expect_true(any(grepl("Has this been looked at, and should the run go on?", txt, fixed = TRUE)), info = mode)
    if (identical(mode, "yes")) {
      expect_equal(r$status, 0L, info = r$msg)
      st <- read_state(fx$id)
      expect_equal(st$status, "running")                     # as today: the record re-taken, the step resumed
      expect_equal(cc_drop_written(st$fingerprints),
                   cc_drop_written(fingerprint_record(outside_fingerprints(fx$id))))
      expect_equal(chain_changes(fx$id, outside_stop_tier(fx$id)), character())
      expect_length(rec$ids, 1L)
    } else {
      expect_equal(r$status, 2L, info = r$msg)
      expect_match(r$msg, "you did not confirm the outside change(s) in the dialog", fixed = TRUE)
      expect_equal(cc_state_bytes(fx), before)               # nothing written
      expect_length(rec$ids, 0L)
    }
  }
  check("yes")
  check("no")
})

test_that("a refusal comes before the --note file is written and before the answer scan", {
  withr::local_envvar(RELAY_WORK = withr::local_tempdir())
  fx <- cc_carl_stop()
  vouch_in_test(fx, file.path(fx$p$packet, "REPORT.md"))     # the row that makes continue ask the dialog
  dscen <- cc_dialog(fx, "no")
  scans <- 0L
  mock_relay_fn("scan_answer", function(run_id, file) {
    scans <<- scans + 1L
    list(result = "pass", hits = data.frame(file = character(), shape = character(), stringsAsFactors = FALSE),
         sha = file_sha256(file), error = "")
  })
  rec <- cc_launch()
  answer <- native_file(fx$p$answers, "answer-01.md")
  r <- cc_run(cmd_continue(fx$id, note = "Take option A."))
  expect_equal(r$status, 2L, info = r$msg)
  expect_match(r$msg, "nothing was restarted: allow_list changed outside the workspace", fixed = TRUE)
  expect_false(file.exists(answer))                          # the --note file was not written
  expect_equal(scans, 0L)                                    # the answer scan was not called
  expect_equal(n_calls(dscen), 1L)
  expect_length(rec$ids, 0L)
  expect_equal(read_state(fx$id)$status, "stopped")
})

test_that("outside_record, stopped_by_carl and a running run with a dead driver: no new check, today's behaviour", {
  # (a) outside_record: a carl stop whose chain record is gone: the check skips (one fixed driver-log line) and the
  # continue goes on as today
  {
    withr::local_envvar(RELAY_WORK = withr::local_tempdir())
    fx <- cc_carl_stop()
    update_state(fx$id, outside_chain = NULL)
    write_lf("Take option A.", native_file(fx$p$answers, "answer-01.md"))
    dscen <- cc_dialog(fx, "no")
    rec <- cc_launch()
    r <- cc_run(cmd_continue(fx$id))
    expect_equal(r$status, 0L, info = r$msg)
    expect_equal(n_calls(dscen), 0L)                                   # no dialog: the check was skipped, not run
    expect_length(rec$ids, 1L)
    expect_equal(read_state(fx$id)$status, "running")
    expect_match(log_text(fx$p$driver_log),
                 "continue: outside check skipped (the chain record or the fingerprints could not be read; the driver's own check decides)",
                 fixed = TRUE)
  }
  # (b) stopped_by_carl: no new check (the cut-round comparison is the run's own)
  {
    withr::local_envvar(RELAY_WORK = withr::local_tempdir())
    fx <- drive_fixture(oc = c("edit R/f.R; report Implemented", "edit R/f.R; report Fixed"),
                        claude = c("ok:carl", "ok:fixes", "ok:approved"),
                        texts = list(carl = CARL, fixes = NEEDS_FIXES, approved = APPROVED))
    update_state(fx$id, status = "stopped_by_carl", step = "fix",
                 fingerprints = fingerprint_record(outside_fingerprints(fx$id)))
    dscen <- cc_dialog(fx, "no")
    rec <- cc_launch()
    r <- cc_run(cmd_continue(fx$id))
    expect_equal(r$status, 0L, info = r$msg)
    expect_equal(n_calls(dscen), 0L)
    expect_length(rec$ids, 1L)
    expect_equal(read_state(fx$id)$status, "running")
  }
  # (c) a running run whose driver died: the driver_ended stop, as today, no dialog
  {
    withr::local_envvar(RELAY_WORK = withr::local_tempdir())
    fx <- drive_fixture(oc = c("edit R/f.R; report Implemented", "edit R/f.R; report Fixed"),
                        claude = c("ok:carl", "ok:fixes", "ok:approved"),
                        texts = list(carl = CARL, fixes = NEEDS_FIXES, approved = APPROVED))
    dead <- cc_dead_pid()
    update_state(fx$id, step = "fix", driver_pid = dead, driver_created = self_created(),
                 fingerprints = fingerprint_record(outside_fingerprints(fx$id)))
    dscen <- cc_dialog(fx, "no")
    rec <- cc_launch()
    r <- cc_run(cmd_continue(fx$id))
    expect_equal(r$status, 3L, info = r$msg)
    expect_equal(n_calls(dscen), 0L)
    expect_length(rec$ids, 0L)
    st <- read_state(fx$id)
    expect_equal(st$status, "stopped")
    expect_equal(st$stop$kind, "outside")
    expect_true("driver_ended" %in% st$stop$names)
  }
})

test_that("a harness stop naming outside labels asks the dialog once: yes -> outside_chain and fingerprints re-taken and the next round starts with no outside stop; no -> exit status 2 and state.json byte-identical", {
  # P1: the harness stop's record names the outside labels (as drive_loop() puts them on a harness stop whose round
  # also changed the outside world).
  check <- function(mode) {
    withr::local_envvar(RELAY_WORK = withr::local_tempdir())
    skill <- cc_skills_dir()
    fx <- drive_fixture(oc = "edit R/f.R; report Implemented", claude = c("error", "ok:approved"),
                        texts = list(approved = APPROVED))
    cc_drive_here(fx$id)
    st <- read_state(fx$id)
    stopifnot(identical(st$stop$kind, "harness"), identical(st$step, "review"), is.null(st$stop$names))
    write_lf("changed skill", skill)                         # the outside change while the run is stopped
    update_state(fx$id, stop = c(st$stop, list(names = "claude_skills")))
    dscen <- cc_dialog(fx, mode)
    rec <- cc_launch()
    before <- cc_state_bytes(fx)
    r <- cc_run(cmd_continue(fx$id))
    expect_equal(n_calls(dscen), 1L, info = mode)            # the dialog was asked once
    if (identical(mode, "yes")) {
      expect_equal(r$status, 0L, info = r$msg)
      st <- read_state(fx$id)
      expect_equal(st$status, "running")
      expect_match(paste(r$out, collapse = "\n"), "continue: you confirmed the changes to claude_skills", fixed = TRUE)
      expect_match(as.character(st$outside_warnings), "confirmed by Carl at continue: claude_skills", fixed = TRUE)
      expect_equal(chain_changes(fx$id, outside_stop_tier(fx$id)), character())     # the chain was re-taken
      expect_equal(cc_drop_written(st$fingerprints),
                   cc_drop_written(fingerprint_record(outside_fingerprints(fx$id))))
      expect_length(rec$ids, 1L)
      cc_drive_here(fx$id)
      expect_equal(read_state(fx$id)$status, "done")         # the next round starts with no outside stop
      expect_equal(n_calls(dscen), 1L)
    } else {
      expect_equal(r$status, 2L, info = r$msg)
      expect_match(r$msg, "nothing was restarted: claude_skills changed outside the workspace", fixed = TRUE)
      expect_equal(cc_state_bytes(fx), before)               # state.json byte-identical
      expect_length(rec$ids, 0L)
    }
  }
  check("yes")
  check("no")
})

test_that("a harness stop with nothing changed outside continues with no dialog (added at landing)", {
  withr::local_envvar(RELAY_WORK = withr::local_tempdir())
  cc_skills_dir()
  fx <- drive_fixture(oc = "edit R/f.R; report Implemented", claude = c("error", "ok:approved"),
                      texts = list(approved = APPROVED))
  cc_drive_here(fx$id)
  stopifnot(identical(read_state(fx$id)$stop$kind, "harness"))
  dscen <- cc_dialog(fx, "no")                  # a dialog, were one asked, would refuse
  rec <- cc_launch()
  r <- cc_run(cmd_continue(fx$id))
  expect_equal(r$status, 0L, info = r$msg)
  expect_equal(n_calls(dscen), 0L)              # no dialog
  expect_equal(read_state(fx$id)$status, "running")
  expect_length(rec$ids, 1L)
})

test_that("a stop record with no kind is not checked at continue (added at landing)", {
  expect_identical(continue_outside_check("no-such-run", list(status = "stopped", stop = list()))$fields, list())
  expect_identical(continue_outside_check("no-such-run", list(status = "stopped", stop = NULL))$fields, list())
})

test_that("a harness stop naming only allow_list, whose rows vouch a file another run's gate stopped on: accepted at continue with no dialog, and the next round starts with no outside stop", {
  # P1, A': a silent allow-list change under a harness stop is accepted without a dialog (a counting `no` scenario).
  withr::local_envvar(RELAY_WORK = withr::local_tempdir())
  fx <- drive_fixture(oc = "edit R/f.R; report Implemented", claude = c("error", "ok:approved"),
                      texts = list(approved = APPROVED))
  cc_drive_here(fx$id)
  st <- read_state(fx$id)
  stopifnot(identical(st$stop$kind, "harness"), identical(st$step, "review"), is.null(st$stop$names))
  hit <- cc_gate_stop_run()
  vouch_in_test(fx, hit)                                     # the silent row: another run's gate-stop file
  update_state(fx$id, stop = c(st$stop, list(names = "allow_list")))
  dscen <- cc_dialog(fx, "no")                               # a dialog would say no: the silent verdict must not ask one
  rec <- cc_launch()
  r <- cc_run(cmd_continue(fx$id))
  expect_equal(r$status, 0L, info = r$msg)
  expect_equal(n_calls(dscen), 0L)                           # no dialog
  expect_match(paste(r$out, collapse = "\n"),
               "continue: accepted 1 new allow-list row(s) vouching the file(s) the gate stopped on (rows 2)", fixed = TRUE)
  st <- read_state(fx$id)
  expect_equal(st$status, "running")
  expect_match(as.character(st$outside_warnings),
               "allow_list: 1 row(s) accepted (1 for a gate stop, 0 by your Yes); rows 2", fixed = TRUE)
  expect_false(any(grepl("hit.txt", as.character(st$outside_warnings), fixed = TRUE)))
  expect_equal(st$outside_chain[["allow_list"]],
               allow_list_fp(file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME)))
  expect_length(rec$ids, 1L)
  cc_drive_here(fx$id)
  expect_equal(read_state(fx$id)$status, "done")             # the next round starts with no outside stop
  expect_equal(n_calls(dscen), 0L)
})

test_that("an old-format allow_list record (bare md5) with an appended row asks the dialog", {
  withr::local_envvar(RELAY_WORK = withr::local_tempdir())
  fx <- cc_carl_stop()
  chain <- read_state(fx$id)$outside_chain
  chain$allow_list <- "1234567890abcdef1234567890abcdef"     # the pre-task-3 form
  update_state(fx$id, outside_chain = chain)
  d <- withr::local_tempdir()
  vouched <- file.path(d, "old-format-row.txt")
  write_lf("row content", vouched)
  vouch_in_test(fx, vouched)                                 # the appended row
  write_lf("Take option A.", native_file(fx$p$answers, "answer-01.md"))
  dscen <- cc_dialog(fx, "no")
  rec <- cc_launch()
  before <- cc_state_bytes(fx)
  r <- cc_run(cmd_continue(fx$id))
  expect_equal(r$status, 2L, info = r$msg)
  expect_equal(n_calls(dscen), 1L)                           # a bare-md5 old value is not ok: the verdict fails closed
  expect_match(r$msg, "nothing was restarted: allow_list changed outside the workspace", fixed = TRUE)
  txt <- readLines(paste0(dscen, ".text"), warn = FALSE)
  expect_true(any(grepl("allow_list: a row was removed or edited", txt, fixed = TRUE)))
  expect_equal(cc_state_bytes(fx), before)
  expect_length(rec$ids, 0L)
})

test_that("the continue output and the warning name no vouched path", {
  withr::local_envvar(RELAY_WORK = withr::local_tempdir())
  fx <- cc_carl_stop()
  d <- withr::local_tempdir()
  vouched <- file.path(d, "VOUCH-PATH-MARKER.txt")           # the vouched path holds the marker
  write_lf("outside vouch content", vouched)
  vouch_in_test(fx, vouched)                                 # an outside row: the verdict asks the dialog
  write_lf("Take option A.", native_file(fx$p$answers, "answer-01.md"))
  dscen <- cc_dialog(fx, "yes")
  rec <- cc_launch()
  r <- cc_run(cmd_continue(fx$id))
  expect_equal(r$status, 0L, info = r$msg)
  expect_equal(n_calls(dscen), 1L)
  st <- read_state(fx$id)
  expect_equal(st$status, "running")
  expect_match(paste(r$out, collapse = "\n"), "continue: you confirmed the changes to allow_list", fixed = TRUE)
  expect_match(as.character(st$outside_warnings), "confirmed by Carl at continue: allow_list", fixed = TRUE)
  txt <- readLines(paste0(dscen, ".text"), warn = FALSE)
  expect_true(any(grepl("VOUCH-PATH-MARKER", txt, fixed = TRUE)))        # the box did show the path ...
  expect_false(any(grepl("VOUCH-PATH-MARKER", r$out, fixed = TRUE)))     # ... and the printed output does not
  expect_false(any(grepl("VOUCH-PATH-MARKER", as.character(st$outside_warnings), fixed = TRUE)))
  for (f in c(fx$p$driver_log, native_file(fx$p$logs, "driver_errors.log"))) {
    expect_false(grepl("VOUCH-PATH-MARKER", log_text(f), fixed = TRUE), info = f)
  }
  expect_length(rec$ids, 1L)
})
