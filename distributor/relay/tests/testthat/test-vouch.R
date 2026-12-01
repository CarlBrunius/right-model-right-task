# Task 5a: relay.R vouch (cmd_vouch() in commands.R) and its fake (relay/tests/fakes/fake_vouch.R). The command
# vouches, through the guard's own vouch script (the fake in test mode), exactly the hit files a vouch can clear,
# and prints one line of counts and no path. A private RELAY_WORK, RELAY_STATE and RELAY_ALLOW per test, as the
# drive tests use; the gate stop is made by gate_log() from a hand-made gate result, and the state by
# update_state().

# Run a command function: its exit status, what it printed (stdout) and what it said with message() (as
# test-commands.R's cmd_run()).
vouch_cmd_run <- function(expr) {
  msgs <- character()
  out <- utils::capture.output(res <- withCallingHandlers(expr, message = function(m) {
    msgs <<- c(msgs, conditionMessage(m))
    invokeRestart("muffleMessage")
  }))
  list(status = res, out = out, msg = paste(msgs, collapse = ""))
}

# The one line the command prints, with the test's counts (the spec's exact wording).
vouch_line <- function(k, n, a, m) {
  sprintf(paste0("vouch: %d of %d file(s) vouched; %d not added by the guard (you declined in its dialog, or an older ",
                 "version of the file was vouched at the same path: a known guard bug, fixed in the next task); ",
                 "%d hit(s) a vouch cannot clear (lines added in the diff, or a file name)"), k, n, a, m)
}

# A run under the test's own RELAY_WORK and RELAY_STATE, with local_gate_policy()'s private RELAY_ALLOW, and
# RELAY_FAKE_VOUCH_STATE_ALLOW pointed at the state allow list (the file the guard's vouch rows go to).
vouch_fixture <- function(env = parent.frame()) {
  # The temp folders must outlive the fixture: .local_envir = env keeps them (and the env vars) until the test ends
  # (a bare local_tempdir() inside the fixture would delete its folder when the fixture returns).
  withr::local_envvar(RELAY_WORK = withr::local_tempdir(.local_envir = env),
                      RELAY_STATE = withr::local_tempdir(.local_envir = env), .local_envir = env)
  local_gate_policy(env)
  id <- toy_run(workspace_source(env = env), env = env)
  state_allow <- file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME)
  withr::local_envvar(RELAY_FAKE_VOUCH_STATE_ALLOW = state_allow, .local_envir = env)
  list(id = id, p = run_paths(id), state_allow = state_allow)
}

# How many times the fake was called (its call count file).
fake_vouch_n <- function(fx) {
  f <- paste0(fx$state_allow, ".n")
  if (file.exists(f)) as.integer(readLines(f, n = 1L, warn = FALSE)[1]) else 0L
}

# The gate's rows (gate.tsv and gate_hits.tsv in the run's logs folder) for a hand-made hit list, and the state:
# stopped on a gate whose shas are `shas`.
vouch_gate_stop <- function(fx, hits, shas) {
  gate_log(fx$id, "review_code", "a", list(result = "hit", hits = hits, error = "", detail = ""))
  update_state(fx$id, status = "stopped", stop = list(kind = "gate", gate_shas = as.character(shas)))
}

test_that("relay.R vouch: refused unless stopped on a gate; vouches only hit files inside the run folder whose sha is in stop$gate_shas; counts a diff added-line hit as not clearable; prints no path", {
  fx <- vouch_fixture()
  p <- fx$p
  # refused: a running run, a carl stop and a done run, each with status 2 and no fake call
  r <- vouch_cmd_run(cmd_vouch(fx$id))
  expect_equal(r$status, 2L)
  expect_match(r$msg, "relay.R vouch works only on a run stopped by the send gate (status running, stop ?)", fixed = TRUE)
  expect_match(r$msg, "nothing was vouched", fixed = TRUE)
  update_state(fx$id, status = "stopped", stop = list(kind = "carl"))
  r <- vouch_cmd_run(cmd_vouch(fx$id))
  expect_equal(r$status, 2L)
  expect_match(r$msg, "(status stopped, stop carl)", fixed = TRUE)
  update_state(fx$id, status = "done", stop = NULL)
  r <- vouch_cmd_run(cmd_vouch(fx$id))
  expect_equal(r$status, 2L)
  expect_match(r$msg, "(status done, stop ?)", fixed = TRUE)
  expect_equal(fake_vouch_n(fx), 0L)
  # a gate stop on: (a) a packet file whose sha is in gate_shas (hit twice), (b) a tree hit (relative path) on a
  # CRLF file in the review folder whose LF-form sha is in gate_shas, (c) a file outside the run folder, (d) a file
  # in the run folder whose sha is not in gate_shas (a diff-section hit on DIFF.txt)
  dir.create(p$packet, showWarnings = FALSE)
  a <- native_file(p$packet, "VOUCH-PATH-MARKER-a.txt")
  write_lf("packet content a", a)
  b <- native_file(p$review, "VOUCH-PATH-MARKER-b.txt")
  writeBin(charToRaw("review content b\r\nline two\r\n"), b)
  outside <- file.path(withr::local_tempdir(), "VOUCH-PATH-MARKER-c.txt")
  write_lf("outside content c", outside)
  d <- native_file(p$packet, "DIFF.txt")
  write_lf("--- a/x\n+++ b/x\n+added line\n", d)
  lf_sha <- sha256_of_raw(crlf_to_lf(readBin(b, "raw", file.size(b))))
  hits <- data.frame(
    file = c(a, a, "VOUCH-PATH-MARKER-b.txt", outside, d),
    shape = c("xq", "xq", "xq", "xq", "xq"),
    stringsAsFactors = FALSE)
  vouch_gate_stop(fx, hits, shas = c(file_sha256(a), lf_sha))
  r <- vouch_cmd_run(cmd_vouch(fx$id))
  expect_equal(r$status, 0L)
  expect_equal(fake_vouch_n(fx), 2L)                                 # once for (a), once for (b)
  rows <- readLines(fx$state_allow, warn = FALSE, encoding = "UTF-8")
  shas_in_rows <- vapply(strsplit(rows[-1], "\t", fixed = TRUE), `[[`, "", 1L)
  expect_true(file_sha256(a) %in% shas_in_rows)                      # both vouches landed in the state allow list
  expect_true(file_sha256(b) %in% shas_in_rows)
  expect_identical(r$out, vouch_line(2, 2, 0, 2))                    # 2 of 2 ... 2 hit(s) a vouch cannot clear
  expect_false(grepl("VOUCH-PATH-MARKER", paste(r$out, r$msg, collapse = ""), fixed = TRUE))   # no path, ever
})

test_that("relay.R vouch on a hit file whose path was vouched at older content reports it as not added by the guard", {
  fx <- vouch_fixture()
  p <- fx$p
  dir.create(p$packet, showWarnings = FALSE)
  f <- native_file(p$packet, "VOUCH-PATH-MARKER-old.txt")
  write_lf("old content", f)
  vouch_in_test(NULL, f)                        # a vouch of the old content: its row is in the state allow list
  write_lf("new content", f)                    # the file changes
  hits <- data.frame(file = f, shape = "xq", stringsAsFactors = FALSE)
  vouch_gate_stop(fx, hits, shas = file_sha256(f))   # the gate stops on the new content
  r <- vouch_cmd_run(cmd_vouch(fx$id))
  expect_equal(r$status, 0L)
  expect_equal(fake_vouch_n(fx), 1L)            # the fake was called (and said Already vouched)
  expect_length(readLines(fx$state_allow, warn = FALSE, encoding = "UTF-8"), 2L)   # header + the old row: no new row
  expect_identical(r$out, vouch_line(0, 1, 1, 0))
  expect_false(grepl("VOUCH-PATH-MARKER", paste(r$out, r$msg, collapse = ""), fixed = TRUE))
})

test_that("relay.R vouch on a gate stop whose hits cannot be read is refused and vouches nothing", {
  fx <- vouch_fixture()
  update_state(fx$id, status = "stopped", stop = list(kind = "gate", gate_shas = strrep("a", 64)))   # no gate logs
  r <- vouch_cmd_run(cmd_vouch(fx$id))
  expect_equal(r$status, 2L)
  expect_match(r$msg, paste0("run ", fx$id, ": the gate's hits cannot be read; nothing was vouched"), fixed = TRUE)
  expect_identical(r$out, character())
  expect_equal(fake_vouch_n(fx), 0L)
})

test_that("fake_vouch appends a row with the file's sha to both allow lists and counts calls; a path already listed gives Already vouched and no row", {
  d <- withr::local_tempdir()
  relay_allow <- file.path(d, "gate-allow.tsv")
  write_lf("sha256\tpath\tadded", relay_allow)
  state_allow <- file.path(d, "state-allow.tsv")
  withr::local_envvar(RELAY_ALLOW = relay_allow, RELAY_FAKE_VOUCH_STATE_ALLOW = state_allow)
  f <- file.path(d, "vouch-me.txt")
  write_lf("vouch me", f)
  s <- file_sha256(f)
  r1 <- run_prog("vouch", f, wd = d)
  expect_equal(r1$status, 0L)
  expect_equal(trimws(r1$stdout), "Vouched: 1 file")
  rows <- readLines(state_allow, warn = FALSE, encoding = "UTF-8")
  expect_equal(rows[1], "sha256\tpath\tadded")                # created with the header line
  f1 <- strsplit(rows[2], "\t", fixed = TRUE)[[1]]
  expect_length(f1, 3L)
  expect_equal(f1[1], s)                                       # the row's sha is the file's sha
  expect_equal(tolower(normalizePath(f1[2], winslash = "/", mustWork = FALSE)), tolower(normalizePath(f, winslash = "/")))
  ra <- readLines(relay_allow, warn = FALSE, encoding = "UTF-8")
  expect_length(ra, 2L)
  expect_equal(strsplit(ra[2], "\t", fixed = TRUE)[[1]][1], s)  # ... and so is RELAY_ALLOW's new row
  expect_equal(readLines(paste0(state_allow, ".n"), n = 1L, warn = FALSE)[1], "1")
  r2 <- run_prog("vouch", f, wd = d)
  expect_equal(r2$status, 0L)
  expect_equal(trimws(r2$stdout), "Already vouched")
  expect_identical(readLines(state_allow, warn = FALSE, encoding = "UTF-8"), rows)   # no row added
  expect_identical(readLines(relay_allow, warn = FALSE, encoding = "UTF-8"), ra)
  expect_equal(readLines(paste0(state_allow, ".n"), n = 1L, warn = FALSE)[1], "2")
  # unset RELAY_FAKE_VOUCH_STATE_ALLOW: exit status 1, nothing written, not counted
  withr::local_envvar(RELAY_FAKE_VOUCH_STATE_ALLOW = NA)
  r3 <- run_prog("vouch", f, wd = d)
  expect_equal(r3$status, 1L)
  expect_identical(readLines(state_allow, warn = FALSE, encoding = "UTF-8"), rows)
  expect_equal(readLines(paste0(state_allow, ".n"), n = 1L, warn = FALSE)[1], "2")
})
