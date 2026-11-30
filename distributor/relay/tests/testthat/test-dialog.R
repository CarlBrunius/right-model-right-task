# Task 2: the dialog program (relay/R/dialog.R, relay/dialog/ask_carl.ps1). The dialog is always the fake
# (setup.R's global RELAY_FAKE_DIALOG points at relay/tests/fakes/fake_dialog.R): a test never shows a real
# box. A test that asserts on a dialog sets RELAY_FAKE_DIALOG_SCENARIO to its own scenario file.

# A toy run (its folder is the dialog's working directory) with a scenario file of its own, owned by the caller.
dialog_fixture <- function(env = parent.frame()) {
  fx <- drive_fixture(env = env)
  scen <- file.path(fx$d, "dialog.scn")
  withr::local_envvar(RELAY_FAKE_DIALOG_SCENARIO = scen, .local_envir = env)
  list(fx = fx, scen = scen)
}

test_that("ask_carl maps the fake's yes, no and exit2 to yes, no, error", {
  d <- dialog_fixture()
  write_lf("yes", d$scen)
  expect_identical(ask_carl(d$fx$id, "Title", "Text"), "yes")
  write_lf("no", d$scen)
  expect_identical(ask_carl(d$fx$id, "Title", "Text"), "no")
  write_lf("exit2", d$scen)
  expect_identical(ask_carl(d$fx$id, "Title", "Text"), "error")
  # a missing scenario file answers yes (the default)
  unlink(d$scen)
  expect_identical(ask_carl(d$fx$id, "Title", "Text"), "yes")
  expect_equal(n_calls(d$scen), 4L)
})

test_that("ask_carl passes the title and text to the dialog and logs neither", {
  d <- dialog_fixture()
  fx <- d$fx
  write_lf("yes", d$scen)
  ask_carl(fx$id, "DIALOG-TITLE-MARKER", "DIALOG-TEXT-MARKER")
  expect_identical(readLines(paste0(d$scen, ".text"), warn = FALSE),
                   c("DIALOG-TITLE-MARKER", "DIALOG-TEXT-MARKER"))
  # the driver log and the driver error log hold no part of the title or the text
  for (f in c(fx$p$driver_log, file.path(fx$p$logs, "driver_errors.log"))) {
    t <- log_text(f)
    expect_false(grepl("DIALOG-TITLE-MARKER", t, fixed = TRUE), info = f)
    expect_false(grepl("DIALOG-TEXT-MARKER", t, fixed = TRUE), info = f)
  }
})

test_that("a dialog that does not answer within the timeout is error", {
  d <- dialog_fixture()
  write_lf("hang", d$scen)
  withr::local_envvar(RELAY_DIALOG_TIMEOUT_S = "2")
  t0 <- proc.time()[["elapsed"]]
  expect_identical(ask_carl(d$fx$id, "Title", "Text"), "error")
  # the fake's 60 s sleep was killed at the timeout, not run to completion
  expect_lt(proc.time()[["elapsed"]] - t0, 30)
})

test_that("dialog_timeout_s reads RELAY_DIALOG_TIMEOUT_S if it is a positive number, else 1800", {
  expect_identical(dialog_timeout_s(), 1800)
  withr::with_envvar(c(RELAY_DIALOG_TIMEOUT_S = "45"), expect_identical(dialog_timeout_s(), 45))
  withr::with_envvar(c(RELAY_DIALOG_TIMEOUT_S = "0"), expect_identical(dialog_timeout_s(), 1800))
  withr::with_envvar(c(RELAY_DIALOG_TIMEOUT_S = "-5"), expect_identical(dialog_timeout_s(), 1800))
  withr::with_envvar(c(RELAY_DIALOG_TIMEOUT_S = "soon"), expect_identical(dialog_timeout_s(), 1800))
})

test_that("the dialog fake answers yes when there is no scenario", {
  d <- dialog_fixture()
  withr::local_envvar(RELAY_FAKE_DIALOG_SCENARIO = NA)
  expect_identical(ask_carl(d$fx$id, "Title", "Text"), "yes")
})

test_that("ask_carl fails closed on a missing or empty title or text (no dialog is started)", {
  d <- dialog_fixture()
  write_lf("yes", d$scen)
  cases <- list(
    list(title = "Title", text = ""),
    list(title = "", text = "Text"),
    list(title = NA_character_, text = "Text"),
    list(title = "Title", text = NA_character_),
    list(title = "Title", text = character(0)),
    list(title = character(0), text = "Text"),
    list(title = "Title", text = c("a", "b")),
    list(title = "Title", text = 42)
  )
  for (args in cases) expect_identical(ask_carl(d$fx$id, args$title, args$text), "error")
  expect_equal(n_calls(d$scen), 0L)   # none of them reached the dialog
  expect_false(file.exists(paste0(d$scen, ".text")))
})

test_that("the real script exits 1 without a box when the text is empty", {
  # Outside test mode and with no fake (the other programs' fakes are unset too: relay_program refuses a stray
  # fake outside test mode): the script's own guard must refuse an empty text before it shows a box (so this test
  # can never wait on Carl); a broken guard would hit the timeout and fail. Nothing but the dialog is started.
  withr::with_envvar(c(RELAY_FAKE_DIALOG = NA, RELAY_FAKE_OPENCODE = NA, RELAY_FAKE_CLAUDE = NA, RELAY_FAKE_TOAST = NA,
                       RELAY_FAKE_OCSTATS = NA, RELAY_TEST = NA, TESTTHAT = NA), {
    r <- run_prog("dialog", character(), wd = tempdir(),
                  env = child_env(extra = c(RELAY_DIALOG_TITLE = "t", RELAY_DIALOG_TEXT = "")),
                  timeout = 15)
    expect_false(r$timed_out)
    expect_identical(as.integer(r$status), 1L)
  })
})

test_that("the real dialog program is refused in test mode", {
  withr::local_envvar(RELAY_FAKE_DIALOG = NA)
  expect_error(relay_programs()$dialog, "RELAY_FAKE_DIALOG")
  expect_error(relay_program("dialog"), "RELAY_FAKE_DIALOG")
  expect_error(run_prog("dialog", character(), wd = tempdir()), "RELAY_FAKE_DIALOG")
  # outside test mode it resolves to the relay's own powershell command (nothing is started)
  withr::with_envvar(c(RELAY_TEST = NA, TESTTHAT = NA), {
    cmd <- real_program("dialog")
    expect_match(cmd[1], "powershell\\.exe$")
    expect_identical(cmd[2:3], c("-NoProfile", "-File"))
    expect_match(cmd[4], "ask_carl\\.ps1$")
  })
  # the script is ASCII only (Windows PowerShell 5.1 reads a BOM-less file in the ANSI code page)
  f <- file.path(relay_root(), "relay", "dialog", "ask_carl.ps1", fsep = "\\")
  expect_true(file.exists(f))
  expect_true(all(readBin(f, "raw", file.size(f)) < 128))
})
