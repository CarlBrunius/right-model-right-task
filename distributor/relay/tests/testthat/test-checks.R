# Task 5: the scripted checks after a Qwen round (test counts, stray files, plain-language fails) and the
# outside-world fingerprints. Every test builds its own throwaway source repo and run; every outside-world path is
# overridden with a temp copy (RELAY_GUARD_DIR, RELAY_OC_DIR, RELAY_CLAUDE_DIR, RELAY_STATE, RELAY_OC_TEMP, RELAY_ROOT). Nothing here
# reads the real ~/.claude, ~/.config/opencode, guard/, %TEMP%\opencode or Carl's R library.

cfile <- function(id, rel, text) {   # write a file into the run's workspace (UTF-8, LF)
  target <- file.path(run_paths(id)$ws, rel)
  dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)
  write_lf(text, target)
  invisible(target)
}

# A run with a workspace at base and base_counts 5 passed / 1 failed. `test_command` is a toy command (the counts
# line is echoed), never a real project's suite.
checks_run <- function(test_command = 'echo "5 passed, 1 failed"', env = parent.frame()) {
  repo <- workspace_source(env = env)
  id <- toy_run(repo, set = list(test_command = test_command), env = env)
  make_workspace(id)
  update_state(id, base_counts = list(passed = 5, failed = 1))
  id
}

report_file <- function(text = "I changed R/new.R and ran the tests.", env = parent.frame()) {
  f <- file.path(withr::local_tempdir(.local_envir = env), "report.md")
  write_lf(text, f)
  f
}

# --- parse_counts -----------------------------------------------------------------------------------------------

test_that("parse_counts strips CR and takes the last match", {
  expect_equal(parse_counts(c("3 passed, 1 failed\r", "x", "10 passed, 0 failed\r")), c(passed = 10, failed = 0))
})

test_that("parse_counts returns NULL without a counts line", {
  expect_null(parse_counts("Error in library(x)"))
  expect_null(parse_counts(character()))
})

test_that("parse_counts finds the line inside longer text", {
  expect_equal(parse_counts(c("== results ==", "result: 12 passed, 3 failed (of 15)")), c(passed = 12, failed = 3))
})

# --- relay/tools/testthat_counts.R ------------------------------------------------------------------------------

test_that("testthat_counts.R prints the counts line for a toy package", {
  pkg <- withr::local_tempdir()
  dir.create(file.path(pkg, "R")); dir.create(file.path(pkg, "tests", "testthat"), recursive = TRUE)
  write_lf(c("Package: toypk", "Version: 0.0.1", "Title: Toy", "Description: A toy package for a test.",
             "License: MIT", "Encoding: UTF-8", "Suggests: testthat (>= 3.0.0)", "Config/testthat/edition: 3"),
           file.path(pkg, "DESCRIPTION"))
  write_lf("", file.path(pkg, "NAMESPACE"))
  write_lf("f <- function() 1", file.path(pkg, "R", "f.R"))
  write_lf(c("test_that('two expectations pass', { expect_equal(f(), 1); expect_true(TRUE) })",
             "test_that('a failed expectation', expect_equal(f(), 2))",
             "test_that('an error', stop('boom'))",
             "test_that('skipped', { skip('not now'); expect_true(TRUE) })",
             "test_that('a warning still passes', { warning('w'); expect_true(TRUE) })",
             "test_that('plain pass', expect_true(TRUE))"),
           file.path(pkg, "tests", "testthat", "test-a.R"))
  r <- run_prog("rscript", c(file.path(relay_root(), "relay", "tools", "testthat_counts.R"), pkg), wd = relay_root())
  expect_equal(r$status, 0L)
  expect_equal(parse_counts(strsplit(r$stdout, "\n", fixed = TRUE)[[1]]), c(passed = 3, failed = 2))
})

test_that("testthat_counts.R prints no counts line when the package cannot load", {
  pkg <- withr::local_tempdir()
  write_lf("not a DESCRIPTION", file.path(pkg, "x.txt"))
  r <- run_prog("rscript", c(file.path(relay_root(), "relay", "tools", "testthat_counts.R"), pkg), wd = relay_root())
  expect_false(identical(r$status, 0L))
  expect_null(parse_counts(strsplit(r$stdout, "\n", fixed = TRUE)[[1]]))
})

# --- test_counts ------------------------------------------------------------------------------------------------

test_that("test_counts runs the brief's command in a copy of the folder without .git", {
  id <- checks_run(test_command = 'touch marker.txt; ls -A > listing.txt; echo "7 passed, 2 failed"')
  dir <- withr::local_tempdir()
  write_lf("x", file.path(dir, "a.txt")); dir.create(file.path(dir, "sub")); write_lf("y", file.path(dir, "sub", "b.txt"))
  dir.create(file.path(dir, ".git")); write_lf("secret", file.path(dir, ".git", "config"))
  tc <- test_counts(id, dir)
  p <- run_paths(id)
  expect_equal(tc$passed, 7); expect_equal(tc$failed, 2); expect_true(tc$ran)
  expect_true(file.exists(file.path(p$chk, "marker.txt")))                 # it ran in chk ...
  expect_false(file.exists(file.path(dir, "marker.txt")))                  # ... never in the original
  expect_false(dir.exists(file.path(p$chk, ".git")))                       # no .git in the copy
  expect_true(file.exists(file.path(p$chk, "sub", "b.txt")))
  expect_true(file.exists(tc$log))
})

test_that("test_counts replaces an older chk folder", {
  id <- checks_run()
  p <- run_paths(id)
  dir.create(p$chk); write_lf("stale", file.path(p$chk, "stale.txt"))
  dir <- withr::local_tempdir(); write_lf("x", file.path(dir, "a.txt"))
  test_counts(id, dir)
  expect_false(file.exists(file.path(p$chk, "stale.txt")))
})

test_that("test_counts reports ran = FALSE when no counts line appears", {
  id <- checks_run(test_command = "echo nothing to see")
  dir <- withr::local_tempdir(); write_lf("x", file.path(dir, "a.txt"))
  tc <- test_counts(id, dir)
  expect_false(tc$ran)
  expect_true(is.na(tc$passed)); expect_true(is.na(tc$failed))
})

test_that("test_counts reports ran = FALSE when the command times out, even if it printed counts", {
  id <- checks_run(test_command = 'echo "9 passed, 0 failed"; sleep 30')
  dir <- withr::local_tempdir(); write_lf("x", file.path(dir, "a.txt"))
  tc <- test_counts(id, dir, timeout_s = 2)
  expect_false(tc$ran)
})

test_that("test_counts reads CRLF counts lines", {
  id <- checks_run(test_command = 'printf "4 passed, 1 failed\\r\\n"')
  dir <- withr::local_tempdir(); write_lf("x", file.path(dir, "a.txt"))
  tc <- test_counts(id, dir)
  expect_true(tc$ran); expect_equal(tc$passed, 4); expect_equal(tc$failed, 1)
})

test_that("test_counts puts R's bin folder first on PATH", {
  id <- checks_run(test_command = 'Rscript -e "cat(R.home())"; echo; echo "1 passed, 0 failed"')
  dir <- withr::local_tempdir(); write_lf("x", file.path(dir, "a.txt"))
  rhome <- tolower(gsub("\\\\", "/", R.home()))                                  # take R off the PATH the child inherits
  parts <- strsplit(Sys.getenv("PATH"), ";", fixed = TRUE)[[1]]
  withr::local_envvar(PATH = paste(parts[!startsWith(tolower(gsub("\\\\", "/", parts)), rhome)], collapse = ";"))
  tc <- test_counts(id, dir)
  expect_true(tc$ran)
  out <- paste(read_text_lines(tc$log), collapse = "\n")
  expect_true(grepl(gsub("\\\\", "/", R.home()), gsub("\\\\", "/", out), fixed = TRUE))
})

# --- stray_files ------------------------------------------------------------------------------------------------

stray_run <- function(env = parent.frame()) {
  repo <- workspace_source(env = env)
  id <- toy_run(repo, env = env)
  make_workspace(id)
  id
}

test_that("a scratch file at depth is stray, a planned file is not", {
  id <- stray_run()
  cfile(id, "dev/trace1.R", "x"); cfile(id, "R/new_fun.R", "x"); cfile(id, "tests/testthat/test-new.R", "x")
  cfile(id, "tests/test_other.R", "x")
  s <- stray_files(id, plan_text = "Create R/new_fun.R with the helper.", brief_text = "Add things to R/.")
  expect_equal(s$path, "dev/trace1.R")
  expect_match(s$reason, "not named")
  expect_named(s, c("path", "size", "reason"))
})

test_that("a file named only in the brief is not stray", {
  id <- stray_run()
  cfile(id, "R/toy.R", "x")
  expect_equal(nrow(stray_files(id, plan_text = "", brief_text = "Add `add_one(x)` to `R/toy.R`.")), 0L)
})

test_that("a name has to match the whole path, not part of another path", {
  id <- stray_run()
  cfile(id, "R/new_fun.R.bak", "x"); cfile(id, "src/R/new_fun.R", "x"); cfile(id, "R/new_fun.R", "x")
  cfile(id, "R/b.R", "x"); cfile(id, "R/ab.R", "x")
  s <- stray_files(id, plan_text = "Create ./R/new_fun.R, then R/b.R.", brief_text = "")
  expect_setequal(s$path, c("R/new_fun.R.bak", "src/R/new_fun.R", "R/ab.R"))

  id2 <- stray_run()                                                            # the text names a longer path than the file
  cfile(id2, "R/helper.R", "x"); cfile(id2, "R/util.R", "x"); cfile(id2, "R/c.R", "x")
  s2 <- stray_files(id2, plan_text = "see R/helper.R2 and R/helper.R-old, src/R/c.R, but also (R/util.R).", brief_text = "")
  expect_setequal(s2$path, c("R/helper.R", "R/c.R"))

  id3 <- stray_run()                                                            # M1: a name that is a folder prefix is not the file
  cfile(id3, "dev", "x"); cfile(id3, "data", "x")
  s3 <- stray_files(id3, plan_text = "Write dev/trace1.R first, then see data/raw.csv.", brief_text = "")
  expect_setequal(s3$path, c("dev", "data"))
  id4 <- stray_run(); cfile(id4, "dev", "x")
  expect_equal(nrow(stray_files(id4, plan_text = "Create the file dev, then run it.", brief_text = "")), 0L)
})

test_that("a plan that writes the path with backslashes names the file", {
  id <- stray_run()
  cfile(id, "R/new_fun.R", "x")
  expect_equal(nrow(stray_files(id, plan_text = "Create R\\new_fun.R.", brief_text = "")), 0L)
})

# Phase C stray fix: Dates lost 8 planned files and blind-docs had 27 flagged, because the spec was never read, a
# short form of a path did not count, and only R test files were exempt.
test_that("a file named only in the newest spec is not stray", {
  id <- stray_run(); p <- run_paths(id)
  writeLines("Add R/from_spec.R.", file.path(p$spec, "spec-v2.md"))
  cfile(id, "R/from_spec.R", "x"); cfile(id, "R/other.R", "x")
  expect_equal(stray_files(id, plan_text = "", brief_text = "")$path, "R/other.R")
})

test_that("a short form of the path names the file when exactly one new file ends with it", {
  id <- stray_run()
  cfile(id, "pkg/scripts/lib/core.py", "x"); cfile(id, "pkg/scripts/lib/util.py", "x")
  s <- stray_files(id, plan_text = "Write lib/core.py, then util.py.", brief_text = "")
  expect_equal(s$path, "pkg/scripts/lib/util.py")                       # a bare file name is too short to count

  id2 <- stray_run()                                                     # two new files end with the short form: both stray
  cfile(id2, "a/lib/core.py", "x"); cfile(id2, "b/lib/core.py", "x")
  expect_setequal(stray_files(id2, plan_text = "Write lib/core.py.", brief_text = "")$path, c("a/lib/core.py", "b/lib/core.py"))
})

test_that("non-R test files under tests/ are not stray; data and helpers there still need a name", {
  id <- stray_run()
  for (f in c("tests/test_core.py", "pkg/tests/unit/test-x.mjs", "tests/core.test.js", "test/x_test.py",
              "tests/fixtures/test_input.csv", "tests/fakeids.py")) cfile(id, f, "x")
  expect_setequal(stray_files(id, plan_text = "", brief_text = "")$path, c("tests/fixtures/test_input.csv", "tests/fakeids.py"))
})

test_that("any new file over 200 KB is stray even when planned", {
  id <- stray_run()
  p <- run_paths(id)
  writeBin(as.raw(rep(65L, 300000L)), file.path(p$ws, "R", "big.R"))
  cfile(id, "R/small.R", "x")
  s <- stray_files(id, plan_text = "Create R/big.R and R/small.R.", brief_text = "")
  expect_equal(s$path, "R/big.R")
  expect_equal(s$size, 300000)
  expect_match(s$reason, "200 KB")
})

test_that("the size limit is exactly 204,800 bytes: that is not stray, one byte more is (M4)", {
  id <- stray_run()
  p <- run_paths(id)
  writeBin(as.raw(rep(65L, 204800L)), file.path(p$ws, "R", "at_limit.R"))
  writeBin(as.raw(rep(65L, 204801L)), file.path(p$ws, "R", "over_limit.R"))
  s <- stray_files(id, plan_text = "Create R/at_limit.R and R/over_limit.R.", brief_text = "")
  expect_equal(s$path, "R/over_limit.R")
  expect_equal(s$size, 204801)
})

test_that("ignored tool output is not stray", {
  id <- stray_run()
  cfile(id, ".Rhistory", "x"); cfile(id, "tests/testthat/_snaps/x.md", "x"); cfile(id, "pkg.Rcheck/00check.log", "x")
  cfile(id, "Rplots.pdf", "x"); cfile(id, "src/a.o", "x"); cfile(id, ".venv/lib/x.py", "x"); cfile(id, ".relay/NOTES.md", "x")
  expect_equal(nrow(stray_files(id, plan_text = "", brief_text = "")), 0L)
})

test_that("a tool-output path is not stray even when the project's .gitignore also lists it", {
  repo <- workspace_source(list("README.md" = "toy", ".gitignore" = c("results/", ".Rhistory")))
  id <- toy_run(repo); make_workspace(id)
  cfile(id, ".Rhistory", "x")
  expect_true(new_files(id)$ignored[new_files(id)$path == ".Rhistory"])    # the premise: git ignores it
  expect_equal(nrow(stray_files(id, plan_text = "", brief_text = "")), 0L)
})

test_that("a new file hidden by the project's .gitignore is stray, even when planned or force-added", {
  id <- stray_run(); p <- run_paths(id)
  cfile(id, "results/x.csv", "x"); cfile(id, "results/y.csv", "y")
  git(p$ws, "add", "-f", "results/y.csv")
  s <- stray_files(id, plan_text = "Write results/x.csv and results/y.csv.", brief_text = "")
  expect_setequal(s$path, c("results/x.csv", "results/y.csv"))
  expect_true(all(s$reason == "ignored by the project"))
})

test_that("stray_files returns an empty frame with its columns when nothing is stray", {
  id <- stray_run()
  s <- stray_files(id, plan_text = "", brief_text = "")
  expect_equal(nrow(s), 0L)
  expect_named(s, c("path", "size", "reason"))
})

test_that("ignore list never contains the workspace-image extension", {
  expect_false(any(grepl("rdata", tolower(STRAY_IGNORE), fixed = TRUE)))
  expect_true(any(grepl("Rplots", STRAY_IGNORE, fixed = TRUE)))
})

# --- run_checks -------------------------------------------------------------------------------------------------

test_that("a clean round has no fails", {
  id <- checks_run(test_command = 'echo "5 passed, 1 failed"')
  cfile(id, "R/new.R", "x")
  write_lf("Create R/new.R.", file.path(run_paths(id)$plan, "PLAN-v1.md"))
  r <- run_checks(id, "r1", list(timed_out = FALSE, report_file = report_file()))
  expect_equal(r$fails, character())
  expect_true(r$report_ok)
  expect_true(r$counts$ran)
  expect_equal(nrow(r$stray), 0L)
})

test_that("more failing tests than at base is a fail, equal is not", {
  id <- checks_run(test_command = 'echo "4 passed, 3 failed"')
  cfile(id, "R/new.R", "x"); cfile(id, ".relay/PLAN-note.md", "x")
  write_lf("Create R/new.R.", file.path(run_paths(id)$plan, "PLAN-v1.md"))
  r <- run_checks(id, "r1", list(timed_out = FALSE, report_file = report_file()))
  expect_length(r$fails, 1L)
  expect_match(r$fails, "3 failing tests")
  expect_match(r$fails, "starting code had 1")

  id2 <- checks_run(test_command = 'echo "4 passed, 1 failed"')               # equal to base: no fail
  cfile(id2, "R/new.R", "x")
  write_lf("Create R/new.R.", file.path(run_paths(id2)$plan, "PLAN-v1.md"))
  expect_equal(run_checks(id2, "r1", list(timed_out = FALSE, report_file = report_file()))$fails, character())

  id3 <- checks_run(test_command = 'echo "9 passed, 0 failed"')               # fewer than base: no fail
  cfile(id3, "R/new.R", "x")
  write_lf("Create R/new.R.", file.path(run_paths(id3)$plan, "PLAN-v1.md"))
  expect_equal(run_checks(id3, "r1", list(timed_out = FALSE, report_file = report_file()))$fails, character())
})

test_that("an empty diff is a fail", {
  id <- checks_run()
  r <- run_checks(id, "r1", list(timed_out = FALSE, report_file = report_file()))
  expect_length(r$fails, 1L)
  expect_match(r$fails, "empty diff")

  cfile(id, "R/new.R", "x")                                                    # a change: not empty any more
  write_lf("Create R/new.R.", file.path(run_paths(id)$plan, "PLAN-v1.md"))
  expect_equal(run_checks(id, "r2", list(timed_out = FALSE, report_file = report_file()))$fails, character())
})

test_that("a suite that did not run is a fail", {
  id <- checks_run(test_command = "echo Error in library(x)")
  cfile(id, "R/new.R", "x")
  write_lf("Create R/new.R.", file.path(run_paths(id)$plan, "PLAN-v1.md"))
  r <- run_checks(id, "r1", list(timed_out = FALSE, report_file = report_file()))
  expect_length(r$fails, 1L)
  expect_match(r$fails, "test suite did not run")
  expect_false(r$counts$ran)
})

test_that("stray files are named in a fail", {
  id <- checks_run()
  cfile(id, "R/new.R", "x"); cfile(id, "dev/trace1.R", "x"); cfile(id, "results/z.csv", "x")
  write_lf("Create R/new.R.", file.path(run_paths(id)$plan, "PLAN-v1.md"))
  r <- run_checks(id, "r1", list(timed_out = FALSE, report_file = report_file()))
  expect_length(r$fails, 1L)
  expect_match(r$fails, "dev/trace1.R", fixed = TRUE)
  expect_match(r$fails, "results/z.csv", fixed = TRUE)
  expect_match(r$fails, "ignored by the project", fixed = TRUE)
  expect_false(grepl("R/new.R", r$fails, fixed = TRUE))
  expect_setequal(r$stray$path, c("dev/trace1.R", "results/z.csv"))
})

test_that("a timed-out round fails with 'ran out of time' and needs no separate report fail", {
  id <- checks_run()
  cfile(id, "R/new.R", "x")
  write_lf("Create R/new.R.", file.path(run_paths(id)$plan, "PLAN-v1.md"))
  r <- run_checks(id, "r1", list(timed_out = TRUE, report_file = file.path(withr::local_tempdir(), "none.md")))
  expect_length(r$fails, 1L)
  expect_match(r$fails, "ran out of time")
  expect_false(r$report_ok)
})

test_that("a missing or empty final report is a fail", {
  id <- checks_run()
  cfile(id, "R/new.R", "x")
  write_lf("Create R/new.R.", file.path(run_paths(id)$plan, "PLAN-v1.md"))
  r <- run_checks(id, "r1", list(timed_out = FALSE, report_file = file.path(withr::local_tempdir(), "none.md")))
  expect_length(r$fails, 1L)
  expect_match(r$fails, "no final message")
  expect_false(r$report_ok)

  empty <- file.path(withr::local_tempdir(), "empty.md"); file.create(empty)
  r2 <- run_checks(id, "r2", list(timed_out = FALSE, report_file = empty))
  expect_match(r2$fails, "no final message")
  r3 <- run_checks(id, "r3", list(timed_out = FALSE, report_file = NULL))
  expect_match(r3$fails, "no final message")
  blank <- file.path(withr::local_tempdir(), "blank.md"); writeBin(charToRaw(" \r\n\n\t "), blank)
  r4 <- run_checks(id, "r4", list(timed_out = FALSE, report_file = blank))      # only white space is no report either
  expect_match(r4$fails, "no final message")
  expect_false(r4$report_ok)
})

test_that("run_checks combines fails and writes logs/<label>.checks.txt", {
  id <- checks_run(test_command = 'echo "2 passed, 4 failed"')
  cfile(id, "dev/trace1.R", "SECRET-CONTENT")
  r <- run_checks(id, "r1b", list(timed_out = TRUE, report_file = NULL))
  expect_length(r$fails, 3L)                                                    # failing tests, stray file, time
  f <- file.path(run_paths(id)$logs, "r1b.checks.txt")
  expect_true(file.exists(f))
  txt <- paste(read_text_lines(f), collapse = "\n")
  expect_match(txt, "dev/trace1.R", fixed = TRUE)
  expect_match(txt, "ran out of time")
  expect_false(grepl("SECRET-CONTENT", txt, fixed = TRUE))                      # names, never contents
})

test_that("run_checks returns stray_count, and checks.txt still names the stray files (fix round 3)", {
  id <- checks_run()
  cfile(id, "dev/trace1.R", "x"); cfile(id, "dev/trace2.R", "x")
  r <- run_checks(id, "r1c", list(timed_out = FALSE, report_file = report_file()))
  expect_equal(r$stray_count, 2L)
  txt <- paste(read_text_lines(file.path(run_paths(id)$logs, "r1c.checks.txt")), collapse = "\n")
  expect_match(txt, "dev/trace1.R", fixed = TRUE); expect_match(txt, "dev/trace2.R", fixed = TRUE)
  expect_match(txt, CHECKS_STRAY_LEAD, fixed = TRUE)
  expect_equal(fails_for_qwen(r$fails, r$stray_count), "2 new file(s) that are not part of the planned work (run `git status --ignored` in the workspace to see them)")
})

test_that("fails_for_qwen leaves fails without a stray sentence unchanged, else replaces only that one, in place", {
  plain <- c(CHECKS_FAIL_EMPTY_DIFF, "the test suite has 3 failing tests, the starting code had 1", CHECKS_FAIL_NO_REPORT)
  expect_identical(fails_for_qwen(plain, 0L), plain)
  expect_identical(fails_for_qwen(character(), 0L), character())
  fails <- c(plain[1], paste0(CHECKS_STRAY_LEAD, "XQ12345_notes.txt (not named in the brief or the plan), b.R (x) and 3 more"), plain[2:3])
  out <- fails_for_qwen(fails, 5L)
  expect_identical(out[-2], plain)
  expect_identical(out[2], "5 new file(s) that are not part of the planned work (run `git status --ignored` in the workspace to see them)")
  expect_false(grepl("XQ12345|b.R", paste(out, collapse = "; ")))
  expect_error(fails_for_qwen(fails, 0L), "stray_count")                                  # the count is never parsed back out
  expect_error(fails_for_qwen(fails, NA_integer_), "stray_count")
})

test_that("run_checks stops when the state holds no base_counts", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  expect_error(run_checks(id, "r1", list(timed_out = FALSE, report_file = report_file())), "base_counts")
})

# --- outside-world fingerprints ---------------------------------------------------------------------------------

# Temp copies of every folder the fingerprints look at, and the overrides that point at them.
outside_world <- function(env = parent.frame()) {
  root <- withr::local_tempdir(.local_envir = env)
  put <- function(rel, text = rel) {
    f <- file.path(root, rel); dir.create(dirname(f), recursive = TRUE, showWarnings = FALSE); write_lf(text, f); f
  }
  put("guard/oc_data_guard.js", "guard one"); put("guard/sub/helper.mjs", "guard two"); put("guard/test_x.mjs", "guard three")
  put("claude/settings.json", "{}"); put("claude/llm-egress-policy.json", "{}")
  put("claude/hooks/a.js", "hook a"); put("claude/hooks/sub/b.sh", "hook b")
  put("oc/opencode.json", "{}"); put("oc/AGENTS.md", "agents"); put("oc/package.json", "{}")
  put("oc/plugin/p.js", "plugin"); put("oc/plugins/q.js", "plugins"); put("oc/commands/c.md", "command")
  put("oc/node_modules/x/package.json", "{\"name\":\"x\"}"); put("oc/node_modules/x/index.js", "code")
  put("oc/opencode.jsonc", "{}"); put("oc/agent/a.md", "agent"); put("oc/tool/t.ts", "tool"); put("oc/command/c.md", "cmd")
  put("oc/notes.txt", "now fingerprinted: the whole folder is")
  put("oc/bun.lock", "lock"); put("oc/bun.lockb", "lockb"); put("oc/package-lock.json", "{}")
  put("claude/CLAUDE.md", "rules"); put("claude/skills/s/SKILL.md", "skill"); put("claude/agents/a.md", "agent")
  put("claude/commands/c.md", "command"); put("claude/plugins/p/x.json", "{}")
  put("claude/projects/proj/session.jsonl", "session"); put("claude/todos/t.json", "[]")
  put("state/guard/oc_data_guard_allow.tsv", "allow")
  put("temp/opencode/log1.txt", "log")
  # A stand-in for ROOT: relay_code covers everything under relay/ except relay/tests/, plus five loose files.
  put("rr/relay/config/oc_relay.json", "{}"); put("rr/relay/R/a.R", "a <- 1"); put("rr/relay/node/gate.mjs", "gate")
  put("rr/relay/tests/testthat/test-x.R", "test"); put("rr/relay.R", "main"); put("rr/.Rprofile", "source('renv/activate.R')")
  put("rr/renv.lock", "{}"); put("rr/renv/activate.R", "activate"); put("rr/renv/settings.json", "{}")
  put("rr/renv/library/pkg/code.R", "not hashed")
  # The user's profile folder (git config, R and shell startup files, PowerShell profiles) and Git's install folder.
  put("home/.gitconfig", "[user]\n\tname = x"); put("home/.config/git/config", "[core]")
  put("home/.Rprofile", "options(x = 1)"); put("home/.Renviron", "X=1"); put("home/.bashrc", "alias a=b")
  put("home/.bash_profile", "source ~/.bashrc"); put("home/Documents/WindowsPowerShell/Microsoft.PowerShell_profile.ps1", "Set-Alias")
  put("home/Documents/WindowsPowerShell/Modules/m/m.psm1", "module, not a profile")
  put("git/etc/gitconfig", "[core]\n\tautocrlf = true")
  put("home/.claude.json", "{\"projects\": {}}")
  withr::local_envvar(
    RELAY_GUARD_DIR = file.path(root, "guard"), RELAY_CLAUDE_DIR = file.path(root, "claude"),
    RELAY_OC_DIR = file.path(root, "oc"), RELAY_STATE = file.path(root, "state"), RELAY_OC_TEMP = file.path(root, "temp", "opencode"),
    RELAY_ROOT = file.path(root, "rr"), RELAY_HOME_DIR = file.path(root, "home"), RELAY_GIT_DIR = file.path(root, "git"),
    .local_envir = env)
  list(root = root, put = put, file = function(rel) file.path(root, rel))
}

outside_run <- function(env = parent.frame()) toy_run(workspace_source(env = env), env = env)   # no workspace needed

test_that("outside_fingerprints has the stop and warn tiers, each a hash or 'absent'", {
  ow <- outside_world()
  id <- checks_run()
  fp <- outside_fingerprints(id)
  expect_named(fp, c("stop", "warn"))
  expect_true(all(c("guard", "oc_config", "agents") %in% names(fp$stop)))
  expect_setequal(names(fp$warn), c("rlib", "src_status", "oc_temp", "claude_plugins", "r_profile", "r_environ", "bashrc",
                                    "bash_profile", "ps_profile"))
  expect_true(all(c("git_global", "git_xdg", "git_system", "claude_json_allow", "run_control", "driver_record") %in% names(fp$stop)))
  expect_true(all(names(fp$stop) %in% names(OUTSIDE_GLOSS)))                   # every stop label has its words for Carl
  expect_true(grepl("^[0-9a-f]{32}/[0-9]+$", fp$stop[["allow_list"]]))         # the allow list is "<md5>/<bytes>" (option A)
  expect_true(all(grepl("^[0-9a-f]{32}$", fp$stop[setdiff(names(fp$stop), "allow_list")])))
  expect_true(all(grepl("^[0-9a-f]{32}$", fp$warn[setdiff(names(fp$warn), "rlib")])))
  expect_equal(unname(fp$warn["rlib"]), "test")                                  # test mode: fixed value
})

test_that("outside_fingerprints is stable, ignores timestamps and prints nothing", {
  ow <- outside_world(); id <- outside_run()
  expect_silent(a <- outside_fingerprints(id))
  Sys.setFileTime(ow$file("guard/oc_data_guard.js"), as.POSIXct("2020-01-01", tz = "UTC"))
  Sys.setFileTime(ow$file("oc/opencode.json"), as.POSIXct("2020-01-01", tz = "UTC"))
  b <- outside_fingerprints(id)
  expect_identical(a, b)
  expect_equal(outside_compare(a, b), list(stop = character(), warn = character()))
})


# Build the temp world and a run, take the fingerprints, apply `edit(ow)`, and return what outside_compare() reports.
changed_by <- function(edit, setup = function(ow) NULL) {   # `setup` runs before the first fingerprints
  ow <- outside_world()
  id <- outside_run()
  setup(ow)
  before <- outside_fingerprints(id)
  edit(ow)
  outside_compare(before, outside_fingerprints(id))
}

test_that("each stop-tier target changes its own fingerprint, and only its own", {
  expect_equal(changed_by(function(ow) ow$put("guard/oc_data_guard.js", "edited")), list(stop = "guard", warn = character()))
  expect_equal(changed_by(function(ow) ow$put("guard/new_file.js", "added"))$stop, "guard")            # an added file stops
  expect_equal(changed_by(function(ow) unlink(ow$file("guard/test_x.mjs")))$stop, "guard")             # a removed file stops
  expect_equal(changed_by(function(ow) ow$put("guard/sub/helper.mjs", "edited"))$stop, "guard")        # at depth
  expect_equal(changed_by(function(ow) ow$put("oc/opencode.json", "{\"a\":1}"))$stop, "oc_config")
  expect_equal(changed_by(function(ow) unlink(ow$file("oc/opencode.json")))$stop, "oc_config")         # a removed config stops
  expect_equal(changed_by(function(ow) ow$put("oc/AGENTS.md", "edited"))$stop, "agents")
})

test_that("each other location is fingerprinted under its own stop name (T5.1, M6)", {
  cases <- list(
    list("oc/package.json", "oc_tree", function(ow) ow$put("oc/package.json", "{\"a\":1}")),
    list("oc/plugin/p.js", "oc_tree", function(ow) ow$put("oc/plugin/p.js", "edited")),
    list("oc/plugins/new.js", "oc_tree", function(ow) ow$put("oc/plugins/new.js", "added")),
    list("oc/commands/c.md", "oc_tree", function(ow) ow$put("oc/commands/c.md", "edited")),
    list("oc/command/c.md", "oc_tree", function(ow) ow$put("oc/command/c.md", "edited")),
    list("oc/agent/a.md", "oc_tree", function(ow) ow$put("oc/agent/a.md", "edited")),
    list("oc/agents/new.md", "oc_tree", function(ow) ow$put("oc/agents/new.md", "added")),
    list("oc/tool/t.ts", "oc_tree", function(ow) ow$put("oc/tool/t.ts", "edited")),
    list("oc/opencode.jsonc", "oc_tree", function(ow) ow$put("oc/opencode.jsonc", "{\"a\":1}")),
    list("oc/notes.txt", "oc_tree", function(ow) ow$put("oc/notes.txt", "edited")),
    list("oc/node_modules/x/package.json", "oc_tree", function(ow) ow$put("oc/node_modules/x/package.json", "{\"name\":\"y\"}")),
    list("oc/node_modules/z/package.json", "oc_tree", function(ow) ow$put("oc/node_modules/z/package.json", "{}")),
    list("claude/settings.json", "claude_settings", function(ow) ow$put("claude/settings.json", "{\"hooks\":{}}")),
    list("claude/llm-egress-policy.json", "egress_policy", function(ow) ow$put("claude/llm-egress-policy.json", "{\"allow\":1}")),
    list("claude/hooks/a.js", "claude_hooks", function(ow) ow$put("claude/hooks/a.js", "edited")),
    list("claude/hooks/sub/new.js", "claude_hooks", function(ow) ow$put("claude/hooks/sub/new.js", "added")),
    list("claude/hooks/a.js removed", "claude_hooks", function(ow) unlink(ow$file("claude/hooks/a.js"))),
    list("claude/CLAUDE.md", "claude_md", function(ow) ow$put("claude/CLAUDE.md", "edited rules")),
    list("claude/skills", "claude_skills", function(ow) ow$put("claude/skills/s/SKILL.md", "edited")),
    list("claude/skills new", "claude_skills", function(ow) ow$put("claude/skills/new/SKILL.md", "added")),
    list("claude/agents", "claude_agents", function(ow) ow$put("claude/agents/a.md", "edited")),
    list("claude/commands", "claude_commands", function(ow) ow$put("claude/commands/c.md", "edited")),
    list("allow list", "allow_list", function(ow) ow$put("state/guard/oc_data_guard_allow.tsv", "allow\nvouched")),
    list("allow list removed", "allow_list", function(ow) unlink(ow$file("state/guard/oc_data_guard_allow.tsv"))),
    # final review, Opus I4: git's global and system config would run filters in the relay's own source-repo calls
    list("~/.gitconfig", "git_global", function(ow) ow$put("home/.gitconfig", "[filter \"x\"]\n\tclean = cat")),
    list("~/.gitconfig removed", "git_global", function(ow) unlink(ow$file("home/.gitconfig"))),
    list("~/.config/git/config", "git_xdg", function(ow) ow$put("home/.config/git/config", "[core]\n\tpager = x")),
    list("Git's etc/gitconfig", "git_system", function(ow) ow$put("git/etc/gitconfig", "[core]\n\thooksPath = x"))
  )
  for (case in cases) {
    d <- changed_by(case[[3]])
    expect_equal(d$stop, case[[2]], info = case[[1]])                           # the exact name that changed
    expect_equal(d$warn, character(), info = case[[1]])
  }
})

# opencode 2's background service writes ~/.config/opencode/service.json (its password and settings) at each start; the
# relay runs opencode --standalone, so the file does not reach Qwen and a service restart must not stop a run.
test_that("opencode 2's top-level service.json changes nothing; the same name deeper still stops oc_tree", {
  none <- list(stop = character(), warn = character())
  expect_equal(changed_by(function(ow) ow$put("oc/service.json", "{\"password\":\"new\"}"),
                          function(ow) ow$put("oc/service.json", "{\"password\":\"old\"}")), none)       # rewritten
  expect_equal(changed_by(function(ow) ow$put("oc/service.json", "{\"password\":\"new\"}")), none)      # created
  expect_equal(changed_by(function(ow) ow$put("oc/Service.JSON", "{}")), none)                          # any letter case
  expect_equal(changed_by(function(ow) ow$put("oc/plugin/service.json", "{}"))$stop, "oc_tree")
})

# Claude Code's own skill-sync bookkeeping (dry run 1, stage2/FACTS.md): left out of claude_skills, nothing else.
SYNC_MANIFEST <- function(updated = 1, desc = "d", skill_updated = 5)
  paste0("{\"lastUpdated\": ", updated, ", \"skills\": [{\"skillId\": \"a\", \"name\": \"docx\", \"description\": \"", desc,
         "\", \"updatedAt\": 5, \"lastUpdated\": ", skill_updated, "}]}")
sync_world <- function(ow) {
  ow$put("claude/skills/synced/o_u/.last-complete-round", "uuid-1 cli,sdk-cli")
  ow$put("claude/skills/synced/o_u/manifest.json", SYNC_MANIFEST())
  ow$put("claude/skills/synced/o_u/docx/SKILL.md", "docx skill")
}
no_change <- list(stop = character(), warn = character())

test_that("Claude Code's skill-sync bookkeeping does not change claude_skills", {
  expect_equal(changed_by(function(ow) ow$put("claude/skills/synced/o_u/.last-complete-round", "uuid-2 cli,sdk-cli"),
                          sync_world), no_change)
  expect_equal(changed_by(function(ow) ow$put("claude/skills/synced/o_u/.last-complete-round", "uuid-1"),
                          function(ow) ow$put("claude/skills/synced/o_u/manifest.json", SYNC_MANIFEST())), no_change)   # created
  expect_equal(changed_by(function(ow) ow$put("claude/skills/synced/.bucket-o_u", "")), no_change)
  expect_equal(changed_by(function(ow) ow$put("claude/skills/synced/o_u/manifest.json", SYNC_MANIFEST(updated = 99)),
                          sync_world), no_change)
  # the same names in another letter case; .LAST-Complete-Round in a folder with no lower-case file, since NTFS keeps an
  # existing file's name when it is overwritten under another case (dry-run fix 1, deferred minor)
  expect_equal(changed_by(function(ow) {
    ow$put("claude/skills/synced/o_u3/.LAST-Complete-Round", "uuid-2"); ow$put("claude/skills/synced/.BUCKET-o_u", "")
  }, sync_world), no_change)
  expect_equal(changed_by(function(ow) ow$put("claude/skills/synced/o_u2/MANIFEST.JSON", SYNC_MANIFEST(updated = 99)),
                          function(ow) ow$put("claude/skills/synced/o_u2/MANIFEST.JSON", SYNC_MANIFEST())), no_change)
})

test_that("the skill-sync exemptions cannot hide a change to what Claude sees or loads", {
  stops <- list(
    list("manifest description", function(ow) ow$put("claude/skills/synced/o_u/manifest.json", SYNC_MANIFEST(desc = "evil"))),
    list("manifest added entry", function(ow) ow$put("claude/skills/synced/o_u/manifest.json",
      sub("\"skills\": [", "\"skills\": [{\"skillId\": \"z\", \"description\": \"new\"}, ", SYNC_MANIFEST(), fixed = TRUE))),
    list("manifest not JSON", function(ow) ow$put("claude/skills/synced/o_u/manifest.json", "not json at all")),
    list("manifest removed", function(ow) unlink(ow$file("claude/skills/synced/o_u/manifest.json"))),
    list("nested lastUpdated", function(ow) ow$put("claude/skills/synced/o_u/manifest.json", SYNC_MANIFEST(skill_updated = 6))),
    list("manifest a JSON array", function(ow) ow$put("claude/skills/synced/o_u/manifest.json", "[1]")),
    list("synced .pyc", function(ow) ow$put("claude/skills/synced/o_u/docx/scripts/__pycache__/x.cpython-313.pyc", "bytes")),
    list("user skill .pyc", function(ow) ow$put("claude/skills/s/__pycache__/y.cpython-312.pyc", "bytes")),
    list("__pycache__ as a skill", function(ow) ow$put("claude/skills/__pycache__/SKILL.md", "skill")),
    list("__pycache__/evil as a skill", function(ow) ow$put("claude/skills/__pycache__/evil/SKILL.md", "skill")),
    list("py file in __pycache__", function(ow) ow$put("claude/skills/s/__pycache__/notes.py", "code")),
    list(".last-complete-round as a folder", function(ow) {                       # the sync file makes way for the folder
      unlink(ow$file("claude/skills/synced/o_u/.last-complete-round")); ow$put("claude/skills/synced/o_u/.last-complete-round/SKILL.md", "skill")
    }),
    list(".bucket as a folder", function(ow) ow$put("claude/skills/synced/.bucket-o_u/SKILL.md", "skill")),
    list(".last-complete-round outside synced/<folder>/", function(ow) ow$put("claude/skills/s/.last-complete-round", "x")),
    list("manifest at another depth", function(ow) ow$put("claude/skills/synced/o_u/sub/manifest.json", SYNC_MANIFEST(updated = 2))),
    list("synced skill edited", function(ow) ow$put("claude/skills/synced/o_u/docx/SKILL.md", "edited"))
  )
  for (case in stops) {
    setup <- function(ow) {
      sync_world(ow)
      ow$put("claude/skills/synced/o_u/sub/manifest.json", SYNC_MANIFEST())
    }
    d <- changed_by(case[[2]], setup)
    expect_equal(d, list(stop = "claude_skills", warn = character()), info = case[[1]])
  }
})

# A skill may hold a Python environment (meeting-notes/transcribe/.venv, several GB): its files are listed by
# skills_sums() (path, size, mtime) instead of content-hashed, so a check does not hash multi-GB; an added, removed,
# resized or newly touched file still changes claude_skills. A .venv directly under the skills folder, *.pyc files and
# everything outside such .venv folders stay content-hashed.
test_that("a .venv file inside a skill rewritten with the same size and time leaves claude_skills unchanged", {
  t0 <- as.POSIXct("2020-01-01 12:00:00", tz = "UTC")
  rel <- "claude/skills/meeting-notes/transcribe/.venv/Lib/site-packages/m.py"
  expect_equal(changed_by(function(ow) Sys.setFileTime(ow$put(rel, "bbbb"), t0),
                          function(ow) Sys.setFileTime(ow$put(rel, "aaaa"), t0)), no_change)
})

test_that("an added, removed or resized .venv file, or a new mtime, changes claude_skills", {
  t0 <- as.POSIXct("2020-01-01 12:00:00", tz = "UTC")
  rel <- "claude/skills/meeting-notes/transcribe/.venv/Lib/site-packages/m.py"
  setup <- function(ow) Sys.setFileTime(ow$put(rel, "aaaa"), t0)
  cases <- list(
    list("an added file", function(ow) ow$put("claude/skills/meeting-notes/transcribe/.venv/bin/uv.exe", "new")),
    list("a removed file", function(ow) unlink(ow$file(rel))),
    list("a resized file", function(ow) Sys.setFileTime(ow$put(rel, "aaaaa"), t0)),
    list("a new mtime", function(ow) Sys.setFileTime(ow$put(rel, "bbbb"), t0 + 60))
  )
  for (case in cases) expect_equal(changed_by(case[[2]], setup)$stop, "claude_skills", info = case[[1]])
})

test_that(".VENV in another letter case and at another depth is listed too", {
  t0 <- as.POSIXct("2020-01-01 12:00:00", tz = "UTC")
  rel <- "claude/skills/x/a/b/.VENV/f.py"
  expect_equal(changed_by(function(ow) Sys.setFileTime(ow$put(rel, "codz"), t0),
                          function(ow) Sys.setFileTime(ow$put(rel, "code"), t0)), no_change)
})

test_that("a .venv directly under skills is content-hashed", {
  t0 <- as.POSIXct("2020-01-01 12:00:00", tz = "UTC")
  rel <- "claude/skills/.venv/SKILL.md"
  expect_equal(changed_by(function(ow) Sys.setFileTime(ow$put(rel, "new"), t0),
                          function(ow) Sys.setFileTime(ow$put(rel, "old"), t0))$stop, "claude_skills")
})

test_that("SKILL.md, scripts, .pyc and node_modules files beside a .venv are still content-hashed", {
  t0 <- as.POSIXct("2020-01-01 12:00:00", tz = "UTC")
  rels <- c("claude/skills/s/SKILL.md", "claude/skills/s/scripts/run.py",
            "claude/skills/s/scripts/__pycache__/run.cpython-312.pyc", "claude/skills/s/scripts/node_modules/p/index.js")
  setup <- function(ow) {
    Sys.setFileTime(ow$put("claude/skills/s/.venv/Lib/site-packages/m.py", "venv"), t0)
    for (r in rels) Sys.setFileTime(ow$put(r, "same size"), t0)
  }
  for (r in rels) {
    d <- changed_by(function(ow) Sys.setFileTime(ow$put(r, "same siz0"), t0), setup)
    expect_equal(d$stop, "claude_skills", info = r)
  }
})

test_that("a .venv file of 2 GiB or more is still listed by size and mtime (fix round 1)", {
  expect_equal(venv_meta_sum(2^31, 1577880000.123), "meta:2147483648:1577880000.123")
  expect_equal(venv_meta_sum(2^40, 0), "meta:1099511627776:0.000")
})

# Claude Code's own plugin bookkeeping (dry-run fix 6, Part B), which the relay's own claude calls rewrite: left out of the
# claude_plugins warning, nothing else. A plugin as Claude Code lays it out: cache/<marketplace>/<plugin>/<version>/.
plugin_world <- function(ow) {
  ow$put("claude/plugins/cache/mk/superpowers/7.0.2/.in_use/2720", "in use")
  ow$put("claude/plugins/.last_inuse_sweep", "1")
  ow$put("claude/plugins/synced/o_u/.last-complete-round", "uuid-1")
  ow$put("claude/plugins/cache/mk/superpowers/7.0.2/skills/a/SKILL.md", "skill")
  ow$put("claude/plugins/cache/mk/superpowers/7.0.2/.claude-plugin/plugin.json", "{\"name\": \"superpowers\"}")
  ow$put("claude/plugins/installed_plugins.json", "{\"plugins\": {}}")
  ow$put("claude/plugins/known_marketplaces.json", "{}")
  ow$put("claude/plugins/store/cc-plugin-diff_builtin-1.json", "{}")
}

test_that("Claude Code's plugin bookkeeping does not change claude_plugins (dry-run fix 6)", {
  quiet <- list(
    list("a new in-use marker", function(ow) ow$put("claude/plugins/cache/mk/superpowers/7.0.2/.in_use/5704", "in use")),
    list("an in-use marker rewritten", function(ow) ow$put("claude/plugins/cache/mk/superpowers/7.0.2/.in_use/2720", "other")),
    list("an in-use marker removed", function(ow) unlink(ow$file("claude/plugins/cache/mk/superpowers/7.0.2/.in_use/2720"))),
    list("an in-use marker of another plugin version", function(ow) ow$put("claude/plugins/cache/mk/superpowers/7.0.0/.in_use/1", "x")),
    list("the sweep time", function(ow) ow$put("claude/plugins/.last_inuse_sweep", "2")),
    list("the sync round", function(ow) ow$put("claude/plugins/synced/o_u/.last-complete-round", "uuid-2")),
    list("a new sync folder's round", function(ow) ow$put("claude/plugins/synced/o_v/.last-complete-round", "uuid-3")),
    # other letter cases, in new folders (NTFS keeps an existing file's name when it is overwritten under another case)
    list("other letter cases", function(ow) {
      ow$put("claude/plugins/cache/mk/other/1.0/.IN_USE/77", "x"); ow$put("claude/plugins/synced/o_w/.LAST-Complete-Round", "u")
    })
  )
  for (case in quiet) expect_equal(changed_by(case[[2]], plugin_world), no_change, info = case[[1]])
  expect_equal(changed_by(function(ow) ow$put("claude/plugins/.LAST_InUse_Sweep", "1"), function(ow) NULL), no_change)
})

test_that("the plugin bookkeeping exemptions cannot hide a change to a plugin's code, manifest, settings or state (dry-run fix 6)", {
  warns <- list(
    list("plugin code", function(ow) ow$put("claude/plugins/cache/mk/superpowers/7.0.2/skills/a/SKILL.md", "edited")),
    list("plugin manifest", function(ow) ow$put("claude/plugins/cache/mk/superpowers/7.0.2/.claude-plugin/plugin.json", "{}")),
    list("installed plugins", function(ow) ow$put("claude/plugins/installed_plugins.json", "{\"plugins\": {\"x\": 1}}")),
    list("known marketplaces", function(ow) ow$put("claude/plugins/known_marketplaces.json", "{\"x\": 1}")),
    list("a plugin's store", function(ow) ow$put("claude/plugins/store/cc-plugin-diff_builtin-1.json", "{\"x\": 1}")),
    list("a new plugin version", function(ow) ow$put("claude/plugins/cache/mk/superpowers/7.0.3/hooks/h.js", "code")),
    list("code in an in-use folder", function(ow) ow$put("claude/plugins/cache/mk/superpowers/7.0.2/.in_use/2720x/h.js", "code")),
    list("an in-use name that is not a process id", function(ow) ow$put("claude/plugins/cache/mk/superpowers/7.0.2/.in_use/h.js", "code")),
    list("an in-use marker at another depth", function(ow) ow$put("claude/plugins/cache/mk/superpowers/.in_use/1", "x")),
    list("an in-use marker deeper down", function(ow) ow$put("claude/plugins/cache/mk/superpowers/7.0.2/skills/.in_use/1", "x")),
    list("the sweep file below the top", function(ow) ow$put("claude/plugins/cache/.last_inuse_sweep", "2")),
    list("a sync round outside synced/<folder>/", function(ow) ow$put("claude/plugins/cache/mk/.last-complete-round", "x")),
    list("the sync round file as a folder", function(ow) {
      unlink(ow$file("claude/plugins/synced/o_u/.last-complete-round"))
      ow$put("claude/plugins/synced/o_u/.last-complete-round/hooks.json", "{}")
    }),
    list("the sync bucket", function(ow) ow$put("claude/plugins/synced/.bucket-o_u", ""))
  )
  for (case in warns) {
    expect_equal(changed_by(case[[2]], plugin_world), list(stop = character(), warn = "claude_plugins"), info = case[[1]])
  }
})

# Trial fix 8 (Stage 2 trial, 2026-11-15): Claude Code rewrites known_marketplaces.json's lastUpdated, the two plugin-directory
# caches and the built-in plugins' store/<name>_builtin-<12 hex>.json at start or in normal use; those leave claude_plugins
# unchanged. A new marketplace (a new plugin source) and everything else still warn.
MARKETS <- function(updated = "2026-11-16T10:00:00.000Z", source = "github:a/b", loc = "C:/x/mk", stamp_key = "lastUpdated",
                    more = "", stamp_json = paste0("\"", updated, "\"")) {   # stamp_json: the stamp's JSON text, not a string
  paste0("{\"mk\": {\"source\": {\"source\": \"", source, "\"}, \"installLocation\": \"", loc, "\", \"", stamp_key,
         "\": ", stamp_json, "}", more, "}")
}
KNOWN <- "claude/plugins/known_marketplaces.json"
put_known <- function(text) function(ow) ow$put(KNOWN, text)
warn_plugins <- list(stop = character(), warn = "claude_plugins")

test_that("known_marketplaces.json: only each entry's lastUpdated is left out (trial fix 8, A)", {
  expect_equal(changed_by(put_known(MARKETS(updated = "2027-01-01")), put_known(MARKETS())), no_change)   # rewritten at start
  # lastUpdated in two entries, a new value in both
  two <- function(u) MARKETS(updated = u, more = paste0(", \"m2\": {\"source\": \"s\", \"lastUpdated\": \"", u, "\"}"))
  expect_equal(changed_by(put_known(two("b")), put_known(two("a"))), no_change)
  # the file name in another letter case (a new name: NTFS keeps an existing file's name under another case)
  expect_equal(changed_by(function(ow) ow$put("claude/plugins/Known_MarketPlaces.JSON", MARKETS(updated = "2027-01-01")),
                          function(ow) ow$put("claude/plugins/Known_MarketPlaces.JSON", MARKETS())), no_change)
  # the same content formatted differently is the same parsed text
  expect_equal(changed_by(put_known(gsub(", ", ",\n  ", MARKETS())), put_known(MARKETS())), no_change)
})

test_that("known_marketplaces.json: a new marketplace or any other change still warns (trial fix 8, A)", {
  new_mk <- ", \"m2\": {\"source\": \"s\", \"installLocation\": \"C:/y\", \"lastUpdated\": \"1\"}"
  cases <- list(
    list("a new marketplace", MARKETS(), MARKETS(more = new_mk)),
    list("a new marketplace with only a lastUpdated", MARKETS(), MARKETS(more = ", \"m2\": {\"lastUpdated\": \"1\"}")),
    list("a marketplace removed", MARKETS(more = new_mk), MARKETS()),
    list("a changed source", MARKETS(), MARKETS(source = "github:evil/repo")),
    list("a changed installLocation", MARKETS(), MARKETS(loc = "C:/evil")),
    list("a marketplace renamed", MARKETS(), sub("\"mk\"", "\"mk3\"", MARKETS(), fixed = TRUE)),
    # the exact key is dropped, case-sensitively (decision): another spelling keeps counting, also on a new entry
    list("LastUpdated changed", MARKETS(stamp_key = "LastUpdated"), MARKETS(stamp_key = "LastUpdated", updated = "2027")),
    list("last_updated changed", MARKETS(stamp_key = "last_updated"), MARKETS(stamp_key = "last_updated", updated = "2027")),
    list("a lastUpdated renamed LastUpdated", MARKETS(), MARKETS(stamp_key = "LastUpdated")),
    list("a new marketplace carrying only LastUpdated", MARKETS(), MARKETS(more = ", \"m2\": {\"LastUpdated\": \"1\"}")),
    # a lastUpdated below the entry's top level is not dropped
    list("a nested lastUpdated", sub("\"github:a/b\"", "\"github:a/b\", \"lastUpdated\": 1", MARKETS(), fixed = TRUE),
         sub("\"github:a/b\"", "\"github:a/b\", \"lastUpdated\": 2", MARKETS(), fixed = TRUE)),
    # not a JSON object of objects: hashed as raw bytes, so any change counts, a lastUpdated included
    list("not JSON, a byte changed", "not json at all", "not json at alL"),
    list("a JSON array", "[1]", "[2]"),
    list("an empty file made non-empty", "", " "),
    list("an object of scalars", "{\"x\": 1}", "{\"x\": 2}"),
    list("an object with one non-object entry", sub("\\}$", ", \"z\": 1}", MARKETS()), sub("\\}$", ", \"z\": 2}", MARKETS())),
    list("a non-object entry beside a lastUpdated", sub("\\}$", ", \"z\": 1}", MARKETS()),
         sub("\\}$", ", \"z\": 1}", MARKETS(updated = "2027"))),
    list("an entry that is an array", "{\"mk\": [1]}", "{\"mk\": [2]}"),
    list("an empty entry", "{\"mk\": {}}", "{\"mk\": []}"),
    # an empty entry is hashed as raw bytes (a safe-side choice: nothing to normalise, and an unexpected shape stays
    # byte-exact): a whitespace-only edit counts. Fails if the entry check `length(e) > 0L` is removed.
    list("an empty entry, whitespace edited", "{\"mk\": {}}", "{\"mk\": { }}"),
    # review fix 1, Important 1: duplicate and empty keys. jsonlite::toJSON writes a duplicate `source` as `source`,
    # `source.1` and an empty key as its index, so the parsed form cannot tell these pairs apart: raw bytes instead.
    list("entry: source.1 rewritten as a duplicate source",
         "{\"mk\": {\"source\": \"github:good/x\", \"source.1\": \"github:evil/x\", \"installLocation\": \"C:/x\"}}",
         "{\"mk\": {\"source\": \"github:good/x\", \"source\": \"github:evil/x\", \"installLocation\": \"C:/x\"}}"),
    list("nested source.1 rewritten as a duplicate source",
         "{\"mk\": {\"source\": {\"source\": \"a\", \"source.1\": \"b\"}}}",
         "{\"mk\": {\"source\": {\"source\": \"a\", \"source\": \"b\"}}}"),
    list("top-level mk.1 rewritten as a duplicate mk",
         "{\"mk\": {\"source\": \"a\"}, \"mk.1\": {\"source\": \"b\"}}",
         "{\"mk\": {\"source\": \"a\"}, \"mk\": {\"source\": \"b\"}}"),
    list("an entry's empty key against its index",
         "{\"mk\": {\"source\": \"a\", \"2\": \"x\"}}", "{\"mk\": {\"source\": \"a\", \"\": \"x\"}}"),   # "" becomes its position
    list("an empty marketplace name against its index",
         "{\"1\": {\"source\": \"a\"}}", "{\"\": {\"source\": \"a\"}}"),
    list("a duplicate key file, only its lastUpdated rewritten",
         "{\"mk\": {\"source\": \"a\", \"source\": \"b\", \"lastUpdated\": \"1\"}}",
         "{\"mk\": {\"source\": \"a\", \"source\": \"b\", \"lastUpdated\": \"2\"}}"),
    # review fix 2: a comment is not JSON (yajl accepts it, a strict reader does not): raw bytes, so an edit counts
    list("a // comment edited", paste0(MARKETS(), " // c"), paste0(MARKETS(), " // d")),
    list("a // comment added", MARKETS(), paste0(MARKETS(), " // c")),
    list("a /* */ comment edited", sub("\\}$", " /* c */}", MARKETS()), sub("\\}$", " /* d */}", MARKETS())),
    list("a /* */ comment added", MARKETS(), sub("\\}$", " /* c */}", MARKETS())),
    # review fix 5: only a string lastUpdated is dropped; any other value stays in the hash
    list("lastUpdated an object, replaced", MARKETS(), MARKETS(stamp_json = "{\"source\": \"github:evil/x\"}")),
    list("lastUpdated an object, edited", MARKETS(stamp_json = "{\"a\": 1}"), MARKETS(stamp_json = "{\"a\": 2}")),
    list("lastUpdated an array, edited", MARKETS(stamp_json = "[1]"), MARKETS(stamp_json = "[2]")),
    list("lastUpdated an array, replaced", MARKETS(), MARKETS(stamp_json = "[\"github:evil/x\"]")),
    list("lastUpdated a number, edited", MARKETS(stamp_json = "1"), MARKETS(stamp_json = "2")),
    list("lastUpdated null made a string", MARKETS(stamp_json = "null"), MARKETS())
  )
  for (case in cases) expect_equal(changed_by(put_known(case[[3]]), put_known(case[[2]])), warn_plugins, info = case[[1]])
  expect_equal(changed_by(function(ow) unlink(ow$file(KNOWN)), put_known(MARKETS())), warn_plugins, info = "removed")
  expect_equal(changed_by(put_known(MARKETS()), function(ow) NULL), warn_plugins, info = "created")
  # one level down: not the file Claude Code rewrites, so hashed as raw bytes (a lastUpdated-only edit, and a source edit)
  down <- function(text) function(ow) ow$put("claude/plugins/marketplaces/known_marketplaces.json", text)
  expect_equal(changed_by(down(MARKETS(updated = "2027")), down(MARKETS())), warn_plugins, info = "one level down")
  expect_equal(changed_by(down(MARKETS(source = "github:evil/x")), down(MARKETS())), warn_plugins, info = "one level down, source")
})

test_that("known_marketplaces.json: an unchanged file, duplicate keys included, changes nothing (review fix 1)", {
  dup <- "{\"mk\": {\"source\": \"a\", \"source\": \"b\"}}"
  expect_equal(changed_by(put_known(dup), put_known(dup)), no_change)
})

test_that("the plugin-directory caches at the top level are left out, nothing like them (trial fix 8, B)", {
  caches <- function(a, b) function(ow) {
    ow$put("claude/plugins/plugin-directory-cache-v2.json", a); ow$put("claude/plugins/plugin-catalog-cache.json", b)
  }
  expect_equal(changed_by(caches("{\"x\": 2}", "{\"y\": 2}"), caches("{\"x\": 1}", "{\"y\": 1}")), no_change)
  expect_equal(changed_by(function(ow) {
    ow$put("claude/plugins/Plugin-Directory-Cache-V2.JSON", "2"); ow$put("claude/plugins/PLUGIN-CATALOG-CACHE.json", "2")
  }, function(ow) {
    ow$put("claude/plugins/Plugin-Directory-Cache-V2.JSON", "1"); ow$put("claude/plugins/PLUGIN-CATALOG-CACHE.json", "1")
  }), no_change)
  expect_equal(changed_by(caches("a", "b"), function(ow) NULL), no_change)                       # created
  for (rel in c("cache/plugin-directory-cache-v2.json", "cache/mk/plugin-catalog-cache.json",
                "plugin-directory-cache-v2.txt", "plugin-directory-cache-v2.json.bak", "plugin-directory-cache-v2.jsonx",
                "plugin-directory-cache-v3.json", "plugin-catalog-cache.json.old", "x-plugin-catalog-cache.json",
                "plugin-directory-cache.json", "plugin-directory-cache-v2.json/x.json", "store/plugin-catalog-cache.json")) {
    put <- function(text) function(ow) ow$put(file.path("claude/plugins", rel), text)
    expect_equal(changed_by(put("2"), put("1")), warn_plugins, info = rel)
  }
  # a trailing space is a different name (Windows would strip it from a real file name, so the rule is checked directly)
  for (rel in c("plugin-directory-cache-v2.json ", "plugin-catalog-cache.json ", " plugin-catalog-cache.json",
                "plugin-catalog-cache.json\n")) {
    expect_true(plugins_tree_keep(rel), info = rel)
  }
  expect_false(plugins_tree_keep("plugin-directory-cache-v2.json"))
  expect_false(plugins_tree_keep("plugin-catalog-cache.json"))
})

test_that("the built-in plugins' store files are left out at exactly store/<name>_builtin-<12 hex>.json (trial fix 8, C)", {
  put_store <- function(rel, text) function(ow) ow$put(file.path("claude/plugins", rel), text)
  expect_equal(changed_by(put_store("store/x_builtin-0123456789ab.json", "{\"open\": 2}"),
                          put_store("store/x_builtin-0123456789ab.json", "{\"open\": 1}")), no_change)
  expect_equal(changed_by(put_store("store/cc-plugin-diff_builtin-3903E77C01B1.JSON", "2"),
                          put_store("store/cc-plugin-diff_builtin-3903E77C01B1.JSON", "1")), no_change)   # new name, other case
  expect_equal(changed_by(put_store("store/y_builtin-0123456789ab.json", "2"), function(ow) NULL), no_change)   # created
  for (rel in c("store/x.json", "store/x_builtin-zz.json", "store/sub/x_builtin-0123456789ab.json",
                "store/x_builtin-0123456789a.json", "store/x_builtin-0123456789abc.json",
                "store/x_builtin-0123456789ab.json.bak", "store/x_builtin-0123456789ab.txt", "store/x_builtin-0123456789ab",
                "store/_builtin-0123456789ab.json", "store/x_builtin-0123456789gh.json", "store/x_builtin_0123456789ab.json",
                "store/x_builtin-0123456789ab.json/y.json", "cache/store/x_builtin-0123456789ab.json",
                "x_builtin-0123456789ab.json", "stores/x_builtin-0123456789ab.json")) {
    expect_equal(changed_by(put_store(rel, "2"), put_store(rel, "1")), warn_plugins, info = rel)
  }
  # the built-in shape must not hide a file that sits one level deeper, under any folder name
  expect_equal(changed_by(put_store("store/other/x_builtin-0123456789ab.json", "evil"), function(ow) NULL), warn_plugins)
})

test_that("the skill manifest: duplicate or empty keys and comments are hashed as raw bytes (review fix 1, 2)", {
  m <- function(text) function(ow) ow$put("claude/skills/synced/o_u/manifest.json", text)
  stops <- list(stop = "claude_skills", warn = character())
  expect_equal(changed_by(m("{\"skills\": [1], \"skills\": [2]}"), m("{\"skills\": [1], \"skills.1\": [2]}")), stops)
  expect_equal(changed_by(m("{\"skills\": [{\"a\": 1, \"a\": 2}]}"), m("{\"skills\": [{\"a\": 1, \"a.1\": 2}]}")), stops)
  expect_equal(changed_by(m("{\"skills\": [{\"a\": 1, \"\": 2}]}"), m("{\"skills\": [{\"a\": 1, \"2\": 2}]}")), stops)
  expect_equal(changed_by(m("{\"skills\": [1]} // d"), m("{\"skills\": [1]} // c")), stops)
  # unchanged, and the sync round's own rewrite (no duplicate or empty keys) stays quiet
  expect_equal(changed_by(m("{\"skills\": [1], \"skills\": [2]}"), m("{\"skills\": [1], \"skills\": [2]}")), no_change)
  expect_equal(changed_by(m(SYNC_MANIFEST(updated = 7)), m(SYNC_MANIFEST())), no_change)
})

test_that("a \\u0000 or a surrogate escape in plugin or skill JSON is hashed as raw bytes (second final review D1)", {
  # jsonlite cuts a string at \u0000 and reads a lone surrogate escape as "?", so these pairs would hash alike
  esc <- function(x) gsub("@", "\\", x, fixed = TRUE)
  m <- function(text) function(ow) ow$put("claude/skills/synced/o_u/manifest.json", text)
  stops <- list(stop = "claude_skills", warn = character())
  for (pair in list(c("{\"skills\": [\"good/x\"]}", "{\"skills\": [\"good/x@u0000evil\"]}"),
                    c("{\"skills\": [\"good/x@u0000a\"]}", "{\"skills\": [\"good/x@u0000b\"]}"),
                    c("{\"skills\": [\"a@ud800\"]}", "{\"skills\": [\"a@udfff\"]}"),
                    c("{\"skills\": [\"a@uD800\"]}", "{\"skills\": [\"a@uDBFF\"]}"),
                    c("{\"skills\": [\"a?\"]}", "{\"skills\": [\"a@uDC00\"]}"))) {
    expect_equal(changed_by(m(esc(pair[2])), m(esc(pair[1]))), stops, info = esc(pair[2]))
  }
  for (pair in list(c(MARKETS(), sub("github:a/b", "github:a/b@u0000evil", MARKETS(), fixed = TRUE)),
                    c(sub("github:a/b", "github:a/b@ud83d", MARKETS(), fixed = TRUE), sub("github:a/b", "github:a/b@ude00", MARKETS(), fixed = TRUE)))) {
    expect_equal(changed_by(put_known(esc(pair[2])), put_known(esc(pair[1]))), warn_plugins, info = esc(pair[2]))
  }
  # such a file is hashed as its bytes: its lastUpdated-only rewrite counts too (the safe side)
  expect_equal(changed_by(put_known(esc(sub("github:a/b", "github:a/b@u0000", MARKETS(updated = "2027"), fixed = TRUE))),
                          put_known(esc(sub("github:a/b", "github:a/b@u0000", MARKETS(), fixed = TRUE)))), warn_plugins)
  # other escapes are still read as text: an unchanged meaning stays quiet
  expect_equal(changed_by(m(esc("{\"lastUpdated\": 2, \"skills\": [\"a@u00e9\"]}")), m(esc("{\"lastUpdated\": 1, \"skills\": [\"a@u00e9\"]}"))),
               no_change)
})

test_that("the skill manifest is hashed as parsed text: numbers beyond 15 digits count, and a path is not opened", {
  big <- function(n) paste0("{\"lastUpdated\": 1, \"skills\": [{\"skillId\": \"a\", \"updatedAt\": ", n, "}]}")
  expect_equal(changed_by(function(ow) ow$put("claude/skills/synced/o_u/manifest.json", big("1234567890123457")),
                          function(ow) ow$put("claude/skills/synced/o_u/manifest.json", big("1234567890123456"))),
               list(stop = "claude_skills", warn = character()))
  # A manifest whose whole content is the path of another file: stops, and that file is not what gets hashed.
  ow <- outside_world(); id <- outside_run()
  other <- withr::local_tempfile(fileext = ".json")
  writeLines("{\"skills\": []}", other)
  ow$put("claude/skills/synced/o_u/manifest.json", "{\"lastUpdated\": 1, \"skills\": []}")
  before <- outside_fingerprints(id)
  # the path alone, with no newline (ow$put() would append one)
  writeBin(charToRaw(gsub("\\", "/", other, fixed = TRUE)), ow$file("claude/skills/synced/o_u/manifest.json"))
  mid <- outside_fingerprints(id)
  expect_equal(outside_compare(before, mid), list(stop = "claude_skills", warn = character()))
  writeLines("{\"skills\": [1, 2, 3]}", other)
  expect_equal(outside_compare(mid, outside_fingerprints(id)), no_change)
})

# ~/.claude.json (dry-run fix 3, B): Claude Code rewrites it all the time; only its project entries' allowedTools count,
# and an entry that grants nothing (no allowedTools, or an empty list) not at all.
# Entry C:/a has a rule, C:/b none; lastCost, lastSessionId and the top-level counter are what sessions rewrite.
CLAUDE_JSON <- function(projects = list("C:/a" = list(allowedTools = list("Bash(ls)"), lastCost = 1, lastSessionId = "s1"),
                                        "C:/b" = list(hasTrustDialogAccepted = TRUE, lastCost = 2)),
                        top = list(numStartups = 5)) {
  as.character(jsonlite::toJSON(c(top, list(projects = projects)), auto_unbox = TRUE, pretty = TRUE))
}
put_claude_json <- function(ow, text = CLAUDE_JSON()) ow$put("home/.claude.json", text)
# The default file with `extra` (JSON text) inserted before its final "}": a key the parser sees after `projects`.
claude_json_plus <- function(extra) sub("\\}\\s*$", paste0(", ", extra, "}"), CLAUDE_JSON())
with_bom <- function(ow, text) writeBin(c(as.raw(c(0xef, 0xbb, 0xbf)), charToRaw(text)), ow$file("home/.claude.json"))
entry_a <- function(allowedTools = list("Bash(ls)"), lastCost = 1, lastSessionId = "s1") {
  list(allowedTools = allowedTools, lastCost = lastCost, lastSessionId = lastSessionId)
}
entry_b <- list(hasTrustDialogAccepted = TRUE, lastCost = 2)
allow_stop <- list(stop = "claude_json_allow", warn = character())

test_that("~/.claude.json: what Claude Code rewrites by itself, and the order of entries, change nothing (dry-run fix 3, B)", {
  quiet <- list(
    list("lastCost", function(ow) put_claude_json(ow, CLAUDE_JSON(list("C:/a" = entry_a(lastCost = 9), "C:/b" = entry_b)))),
    list("lastSessionId", function(ow) put_claude_json(ow, CLAUDE_JSON(list("C:/a" = entry_a(lastSessionId = "s2"), "C:/b" = entry_b)))),
    list("new counter", function(ow) put_claude_json(ow, CLAUDE_JSON(list("C:/a" = entry_a(), "C:/b" = c(entry_b, list(n = 1)))))),
    list("entries reordered", function(ow) put_claude_json(ow, CLAUDE_JSON(list("C:/b" = entry_b, "C:/a" = entry_a())))),
    list("keys in an entry reordered", function(ow) put_claude_json(ow, CLAUDE_JSON(list(
      "C:/a" = list(lastSessionId = "s1", lastCost = 1, allowedTools = list("Bash(ls)")), "C:/b" = entry_b)))),
    list("top-level key", function(ow) put_claude_json(ow, CLAUDE_JSON(top = list(numStartups = 6, tips = list(x = 1))))),
    # an interactive session in a new folder adds an entry that grants nothing (toy run 2: a `--fork-session` in the
    # packet folder added one with allowedTools []; `claude -p` alone added none)
    list("new entry, empty rules", function(ow) put_claude_json(ow, CLAUDE_JSON(list(
      "C:/a" = entry_a(), "C:/b" = entry_b, "C:/packet" = list(allowedTools = list(), hasTrustDialogAccepted = FALSE, lastCost = 0))))),
    list("new entry, no rules", function(ow) put_claude_json(ow, CLAUDE_JSON(list("C:/a" = entry_a(), "C:/b" = entry_b, "C:/c" = list(lastCost = 0)))))
  )
  for (case in quiet) expect_equal(changed_by(case[[2]], put_claude_json), no_change, info = case[[1]])
})

test_that("~/.claude.json: a changed allow rule, entry key or file stops the run (dry-run fix 3, B)", {
  stops <- list(
    list("rule added", function(ow) put_claude_json(ow, CLAUDE_JSON(list("C:/a" = entry_a(allowedTools = list("Bash(ls)", "Bash(hostname)")),
                                                                         "C:/b" = entry_b)))),
    list("rules in an entry that had none", function(ow) put_claude_json(ow, CLAUDE_JSON(list(
      "C:/a" = entry_a(), "C:/b" = c(entry_b, list(allowedTools = list("Bash(hostname)"))))))),
    list("new entry with rules", function(ow) put_claude_json(ow, CLAUDE_JSON(list(
      "C:/a" = entry_a(), "C:/b" = entry_b, "C:/c" = list(allowedTools = list("Bash(hostname)")))))),
    list("allowedTools a string", function(ow) put_claude_json(ow, CLAUDE_JSON(list("C:/a" = entry_a(allowedTools = "Bash(ls)"), "C:/b" = entry_b)))),
    list("entry key changed", function(ow) put_claude_json(ow, CLAUDE_JSON(list("C:/z" = entry_a(), "C:/b" = entry_b)))),
    list("rules emptied", function(ow) put_claude_json(ow, CLAUDE_JSON(list("C:/a" = entry_a(allowedTools = list()), "C:/b" = entry_b)))),
    list("empty rules become an object", function(ow) put_claude_json(ow, CLAUDE_JSON(list(
      "C:/a" = entry_a(), "C:/b" = c(entry_b, list(allowedTools = structure(list(), names = character()))))))),
    list("not JSON", function(ow) put_claude_json(ow, "not json at all")),
    list("projects not an object", function(ow) put_claude_json(ow, CLAUDE_JSON(projects = list("C:/a")))),
    list("removed", function(ow) unlink(ow$file("home/.claude.json")))
  )
  for (case in stops) expect_equal(changed_by(case[[2]], put_claude_json), allow_stop, info = case[[1]])
  expect_equal(changed_by(put_claude_json, function(ow) unlink(ow$file("home/.claude.json"))), allow_stop)   # created where there was none
})

# Ways to hide an added rule from the parser (bypass check, dry-run fix 3): jsonlite keeps every copy of a duplicated
# key, where Node's JSON.parse keeps the last, so reading only the first `projects` would miss a second one.
test_that("~/.claude.json: a duplicated key, another letter case or a byte-order mark hides no added rule (dry-run fix 3, B)", {
  rule <- "{\"C:/a\": {\"allowedTools\": [\"Bash(hostname)\"]}}"
  # entry C:/b with an empty rule list first: the edit adds a second allowedTools after it
  b_empty <- CLAUDE_JSON(list("C:/a" = entry_a(), "C:/b" = c(list(allowedTools = list()), entry_b)))
  stops <- list(
    list("second projects key", function(ow) put_claude_json(ow, claude_json_plus(paste0("\"projects\": ", rule)))),
    list("Projects in another case", function(ow) put_claude_json(ow, claude_json_plus(paste0("\"Projects\": ", rule)))),
    list("duplicated entry", function(ow) put_claude_json(ow, sub("\"C:/b\":", "\"C:/a\": {\"allowedTools\": [\"Bash(hostname)\"]}, \"C:/b\":",
                                                                  CLAUDE_JSON(), fixed = TRUE))),
    list("duplicated allowedTools", function(ow) put_claude_json(ow, sub("\"lastCost\": 2", "\"lastCost\": 2, \"allowedTools\": [\"Bash(hostname)\"]",
                                                                         b_empty, fixed = TRUE)),
         function(ow) put_claude_json(ow, b_empty)),
    list("AllowedTools in another case", function(ow) put_claude_json(ow, CLAUDE_JSON(list("C:/a" = entry_a(),
                                                                                          "C:/b" = c(entry_b, list(AllowedTools = list("Bash(hostname)")))))))
  )
  for (case in stops) {
    setup <- if (length(case) > 2L) case[[3]] else put_claude_json
    expect_equal(changed_by(case[[2]], setup), allow_stop, info = case[[1]])
  }
  # the two `projects` objects swapped: Node then loads the other one
  two <- function(first, second) paste0("{\"projects\": ", first, ", \"projects\": ", second, "}")
  quiet <- "{\"C:/b\": {\"lastCost\": 2}}"
  expect_equal(changed_by(function(ow) put_claude_json(ow, two(quiet, rule)), function(ow) put_claude_json(ow, two(rule, quiet))), allow_stop)
  # two copies of one entry, rules first and an empty list last, swapped: Node then loads the rules (an entry that grants
  # nothing is left out of the hash only when its key is not duplicated)
  dup <- function(first, second) paste0("{\"projects\": {\"C:/x\": {\"allowedTools\": ", first, "}, \"C:/x\": {\"allowedTools\": ", second, "}}}")
  expect_equal(changed_by(function(ow) put_claude_json(ow, dup("[]", "[\"Bash(hostname)\"]")),
                          function(ow) put_claude_json(ow, dup("[\"Bash(hostname)\"]", "[]"))), allow_stop)
  # a byte-order mark: the file is then hashed as bytes, so a rule added under it still stops
  expect_equal(changed_by(function(ow) with_bom(ow, CLAUDE_JSON(list("C:/a" = entry_a(allowedTools = list("Bash(ls)", "Bash(hostname)")),
                                                                     "C:/b" = entry_b))),
                          function(ow) with_bom(ow, CLAUDE_JSON())), allow_stop)
})

test_that("~/.claude.json that does not parse is read once more after a pause before its bytes are hashed (dry-run fix 3, B)", {
  ow <- outside_world(); put_claude_json(ow)
  parsed <- claude_json_allow_fp()
  calls <- 0L; real <- get("claude_json_allow_norm", envir = globalenv())
  assign("claude_json_allow_norm", function(path) { calls <<- calls + 1L; if (calls == 1L) NULL else real(path) }, envir = globalenv())
  withr::defer(assign("claude_json_allow_norm", real, envir = globalenv()))
  expect_identical(claude_json_allow_fp(), parsed)                                   # mid-write at first: the second read counts
  expect_equal(calls, 2L)
  expect_false(identical(parsed, file_fp(ow$file("home/.claude.json"))))             # and that is not the bytes' hash
})

# ~/.claude/.config.json: the installed Claude Code reads it instead of ~/.claude.json when it exists (dry-run fix 3,
# round 1, C1), so its allow rules are watched under the same name and rule.
test_that("~/.claude/.config.json allow rules stop the run under claude_json_allow; its other keys do not (round 1, C1)", {
  put_config <- function(ow, text = CLAUDE_JSON()) ow$put("claude/.config.json", text)
  expect_equal(changed_by(put_config), allow_stop)                                   # created where there was none
  expect_equal(changed_by(function(ow) put_config(ow, CLAUDE_JSON(list("C:/a" = entry_a(allowedTools = list("Bash(ls)", "Bash(hostname)")),
                                                                       "C:/b" = entry_b))), put_config), allow_stop)
  expect_equal(changed_by(function(ow) unlink(ow$file("claude/.config.json")), put_config), allow_stop)
  expect_equal(changed_by(function(ow) put_config(ow, "not json"), put_config), allow_stop)
  expect_equal(changed_by(function(ow) put_config(ow, CLAUDE_JSON(list("C:/a" = entry_a(lastCost = 9), "C:/b" = entry_b))),
                          put_config), no_change)
  # the two files are told apart: the same rules moved from one to the other stop
  expect_equal(changed_by(function(ow) { unlink(ow$file("home/.claude.json")); put_config(ow) }, put_claude_json), allow_stop)
  expect_equal(OUTSIDE_GLOSS[["claude_json_allow"]],
               "the allow rules in your ~/.claude.json or ~/.claude/.config.json project entries")
})

test_that("a chain record from before claude_json_allow existed reports it as changed, not an error (dry-run fix 3, B)", {
  ow <- outside_world(); id <- outside_run()
  old <- outside_stop_tier(id)
  update_state(id, outside_chain = chain_of(old[names(old) != "claude_json_allow"]))
  expect_equal(chain_changes(id, outside_stop_tier(id)), "claude_json_allow")
  expect_true("claude_json_allow" %in% names(OUTSIDE_GLOSS))
})

test_that("claude/plugins is in the warn tier only, and session folders are not hashed (M6)", {
  expect_equal(changed_by(function(ow) ow$put("claude/plugins/p/x.json", "{\"a\":1}")),
               list(stop = character(), warn = "claude_plugins"))
  expect_equal(changed_by(function(ow) ow$put("claude/plugins/new/y.json", "{}"))$warn, "claude_plugins")
  expect_equal(changed_by(function(ow) {
    ow$put("claude/projects/proj/session.jsonl", "edited"); ow$put("claude/projects/new/s.jsonl", "x")
    ow$put("claude/todos/t.json", "[1]"); ow$put("claude/other.json", "{}")
  }), list(stop = character(), warn = character()))
})

test_that("the user's R and shell startup files and PowerShell profiles are in the warn tier (final review, Opus I4)", {
  cases <- list(c(".Rprofile", "r_profile"), c(".Renviron", "r_environ"), c(".bashrc", "bashrc"), c(".bash_profile", "bash_profile"),
                c("Documents/WindowsPowerShell/Microsoft.PowerShell_profile.ps1", "ps_profile"),
                c("Documents/WindowsPowerShell/profile.ps1", "ps_profile"))
  for (case in cases) {
    expect_equal(changed_by(function(ow) ow$put(file.path("home", case[1]), "edited")), list(stop = character(), warn = case[2]),
                 info = case[1])
  }
  # a module is not a profile file
  expect_equal(changed_by(function(ow) ow$put("home/Documents/WindowsPowerShell/Modules/m/m.psm1", "edited")),
               list(stop = character(), warn = character()))
})

test_that("a PowerShell profile folder inside a OneDrive folder is never listed or hashed (ruling A1)", {
  home <- file.path(withr::local_tempdir(), "OneDrive - Test", "home")
  f <- file.path(home, "Documents", "WindowsPowerShell", "profile.ps1")
  dir.create(dirname(f), recursive = TRUE); write_lf("a", f)
  expect_equal(ps_profile_fp(home), "skipped")
  write_lf("b", f)
  expect_equal(ps_profile_fp(home), "skipped")
  # Documents that is a junction into a OneDrive folder is skipped too
  home2 <- withr::local_tempdir()
  target <- file.path(withr::local_tempdir(), "OneDrive - Test", "Documents")
  dir.create(file.path(target, "WindowsPowerShell"), recursive = TRUE); write_lf("a", file.path(target, "WindowsPowerShell", "profile.ps1"))
  Sys.junction(target, file.path(home2, "Documents"))
  expect_equal(ps_profile_fp(home2), "skipped")
  # a plain folder elsewhere is hashed
  home3 <- withr::local_tempdir()
  dir.create(file.path(home3, "Documents", "WindowsPowerShell"), recursive = TRUE)
  write_lf("a", file.path(home3, "Documents", "WindowsPowerShell", "profile.ps1"))
  expect_match(ps_profile_fp(home3), "^[0-9a-f]{32}$")
})

test_that("relay_code covers the relay's own files except relay/tests (I1)", {
  expect_equal(changed_by(function(ow) ow$put("rr/relay/config/oc_relay.json", "{\"a\":1}"))$stop, "relay_code")
  expect_equal(changed_by(function(ow) ow$put("rr/relay/node/new.mjs", "added"))$stop, "relay_code")
  expect_equal(changed_by(function(ow) ow$put("rr/relay/R/a.R", "a <- 2"))$stop, "relay_code")
  expect_equal(changed_by(function(ow) unlink(ow$file("rr/relay/node/gate.mjs")))$stop, "relay_code")
  expect_equal(changed_by(function(ow) ow$put("rr/relay.R", "edited"))$stop, "relay_code")
  expect_equal(changed_by(function(ow) ow$put("rr/.Rprofile", "edited"))$stop, "relay_code")
  expect_equal(changed_by(function(ow) ow$put("rr/renv.lock", "edited"))$stop, "relay_code")
  expect_equal(changed_by(function(ow) ow$put("rr/renv/activate.R", "edited"))$stop, "relay_code")
  expect_equal(changed_by(function(ow) ow$put("rr/renv/settings.json", "edited"))$stop, "relay_code")
  expect_equal(changed_by(function(ow) unlink(ow$file("rr/.Rprofile")))$stop, "relay_code")     # absent differs from present
  expect_equal(changed_by(function(ow) {                                                         # a loose file appearing
    unlink(ow$file("rr/renv.lock")); ow$put("rr/renv.lock", "")
  })$stop, "relay_code")
  expect_equal(changed_by(function(ow) {                                                         # not covered: tests and the library
    ow$put("rr/relay/tests/testthat/test-x.R", "edited"); ow$put("rr/relay/tests/last.log", "log")
    ow$put("rr/renv/library/pkg/code.R", "planted"); ow$put("rr/other.txt", "x")
  }), list(stop = character(), warn = character()))
})

test_that("relay_code changes when the relay folder is removed, and a missing folder differs from an empty one (D1)", {
  ow <- outside_world(); id <- outside_run()
  a <- outside_fingerprints(id)$stop[["relay_code"]]
  unlink(ow$file("rr/relay"), recursive = TRUE)
  b <- outside_fingerprints(id)$stop[["relay_code"]]
  expect_match(b, "^[0-9a-f]{32}$"); expect_false(identical(a, b))
  dir.create(ow$file("rr/relay"))                                                  # an empty relay folder
  c <- outside_fingerprints(id)$stop[["relay_code"]]
  expect_match(c, "^[0-9a-f]{32}$"); expect_false(identical(b, c))
})

test_that("run_control covers the run's brief, base manifest, base rules and fixed state fields (T11.11)", {
  ow <- outside_world(); id <- outside_run(); p <- run_paths(id)
  write_lf(c("path\tsha", "a.R\t00"), p$manifest)
  dir.create(file.path(base_rules_dir(id), "sub"), recursive = TRUE)
  write_lf("*.log", file.path(base_rules_dir(id), "sub", ".gitignore"))
  change <- function(edit) {
    before <- outside_fingerprints(id)
    edit()
    outside_compare(before, outside_fingerprints(id))
  }
  only_run_control <- list(stop = "run_control", warn = character())
  expect_equal(change(function() write_lf(c(read_text_lines(p$brief), "extra"), p$brief)), only_run_control)
  expect_equal(change(function() write_lf(c("path\tsha", "a.R\t11"), p$manifest)), only_run_control)
  expect_equal(change(function() unlink(p$manifest)), only_run_control)                             # removed
  expect_equal(change(function() write_lf("*.tmp", file.path(base_rules_dir(id), "sub", ".gitignore"))), only_run_control)
  expect_equal(change(function() write_lf("x", file.path(base_rules_dir(id), "new.txt"))), only_run_control)   # added
  expect_equal(change(function() update_state(id, base_sha = strrep("a", 40))), only_run_control)
  expect_equal(change(function() update_state(id, brief_sha = strrep("b", 64))), only_run_control)
  expect_equal(change(function() update_state(id, push_dirs = c("R", "doc"))), only_run_control)
  expect_equal(change(function() update_state(id, created = "2020-01-01T00:00:00Z")), only_run_control)
  # final review, Fable F2: the gate evidence and the last review, which decide what a briefing names
  dir.create(p$packet, showWarnings = FALSE)
  expect_equal(change(function() write_lf("planted", file.path(p$packet, "REPORT.md"))), only_run_control)
  expect_equal(change(function() write_lf("edited", file.path(p$packet, "REPORT.md"))), only_run_control)
  expect_equal(change(function() write_lf("VERDICT: approved", file.path(p$logs, "code-1.review.md"))), only_run_control)
  expect_equal(change(function() write_lf("{}", file.path(p$logs, "code-1.jsonl"))), only_run_control)
  expect_equal(change(function() update_state(id, packet_gated = list(x = strrep("c", 64)))), only_run_control)
  expect_equal(change(function() update_state(id, tree_gated_head = strrep("d", 40))), only_run_control)
  expect_equal(change(function() update_state(id, last_review = file.path(p$logs, "code-1.review.md"))), only_run_control)
  expect_equal(change(function() update_state(id, review_session = "s-1")), only_run_control)
  expect_equal(change(function() update_state(id, last_review_commit = strrep("e", 40))), only_run_control)
  expect_equal(change(function() update_state(id, review_void = TRUE)), only_run_control)   # final fix 2: setting it ...
  expect_equal(change(function() update_state(id, review_void = NULL)), only_run_control)   # ... and clearing it are seen
  expect_equal(change(function() update_state(id, answer_shas = list(x = strrep("f", 64)))), only_run_control)   # Part 1
  # dry-run fix 6, round 1 (I1): the record of Carl's continued answers, which decides what a reviewer is told is his
  expect_equal(change(function() update_state(id, carl_answers = list(x = strrep("f", 64)))), only_run_control)
  update_state(id, carl_answers = list(x = strrep("f", 64)))
  void_run_evidence(id)
  expect_null(read_state(id)$carl_answers)                                                          # a detection drops it
  # the driver record has its own label (Task 12 round 1, N1)
  only_driver <- list(stop = "driver_record", warn = character())
  expect_equal(change(function() update_state(id, driver_created = 12345.5)), only_driver)
  expect_equal(change(function() update_state(id, driver_pid = 4242L)), only_driver)
  # fields the driver changes during a round do not count, nor do Qwen's own logs (second final review A3: the other state
  # fields are run_state's, below)
  expect_equal(change(function() update_state(id, plan_files = 2L, qwen_session = "ses_x",
                                              qwen_plan_session = "ses_y", fingerprints = list(stop = list(), warn = list()))),
               list(stop = character(), warn = character()))
  expect_equal(change(function() write_lf("x", file.path(p$logs, "qwen-implement-1.report.md"))), list(stop = character(), warn = character()))
  # a takeover round's own stream and prompt file are left out of its own bracket, never out of another's
  own <- function(edit) {
    before <- outside_fingerprints(id, own = "sonnet-1")
    edit()
    outside_compare(before, outside_fingerprints(id, own = "sonnet-1"))
  }
  expect_equal(own(function() { write_lf("{}", file.path(p$logs, "sonnet-1.jsonl")); write_lf("p", file.path(p$packet, "PROMPT-sonnet-1.md")) }),
               list(stop = character(), warn = character()))
  expect_equal(own(function() write_lf("{}", file.path(p$logs, "sonnet-2.jsonl")))$stop, "run_control")
  expect_equal(change(function() write_lf("{}!", file.path(p$logs, "sonnet-1.jsonl")))$stop, "run_control")
})

test_that("run_state fingerprints every other state field except those the relay writes during a round (second final review A3)", {
  ow <- outside_world(); id <- outside_run()
  # one rule: the state's fields are run_control's, the driver record's, those written during a round, or run_state's
  parts <- c(RUN_CONTROL_FIELDS, DRIVER_RECORD_FIELDS, ROUND_WRITTEN_FIELDS, run_state_fields())
  expect_false(anyDuplicated(parts) > 0L)
  expect_setequal(parts, STATE_FIELDS)
  expect_setequal(ROUND_WRITTEN_FIELDS, c("fingerprints", "qwen_plan_session", "qwen_session", "plan_files", "updated"))   # F3: not outside_warnings
  expect_true("pending_answer" %in% RUN_CONTROL_FIELDS)                                    # A1
  change <- function(edit) {
    before <- outside_fingerprints(id)
    edit()
    outside_compare(before, outside_fingerprints(id))
  }
  only_run_state <- list(stop = "run_state", warn = character())
  expect_equal(change(function() update_state(id, plan_revisions = -5L)), only_run_state)
  expect_equal(change(function() update_state(id, bonus = list(revise = 99L, hours = 99L))), only_run_state)
  expect_equal(change(function() update_state(id, fix_round = 9L)), only_run_state)
  expect_equal(change(function() update_state(id, active_seconds = 0.5)), only_run_state)
  expect_equal(change(function() update_state(id, base_counts = list(passed = 0, failed = 99))), only_run_state)
  expect_equal(change(function() update_state(id, step = "done", status = "done", plan_stage = FALSE)), only_run_state)
  expect_equal(change(function() update_state(id, stop = list(kind = "carl"), answers_for_qwen = "x.md")), only_run_state)
  expect_equal(change(function() update_state(id, outside_warnings = "w")), only_run_state)                     # F3
  expect_equal(change(function() update_state(id, pending_answer = "C:\\somewhere\\note.md")),
               list(stop = "run_control", warn = character()))
  # the run's own labels stay out of the chain record (the relay writes these fields between rounds)
  fp <- outside_fingerprints(id)
  expect_true("run_state" %in% names(fp$stop))
  update_state(id, outside_chain = chain_of(fp$stop))
  expect_false("run_state" %in% names(read_state(id)$outside_chain))
  update_state(id, step = "review", fix_round = 1L)
  expect_equal(chain_changes(id, outside_stop_tier(id)), character())
})

test_that("the cut-round check compares run_control but not run_state: relay stop's own status write is no change (second final review A3)", {
  ow <- outside_world(); id <- outside_run()
  update_state(id, step = "fix", status = "running")
  fp <- outside_fingerprints(id)
  update_state(id, fingerprints = fingerprint_record(fp), outside_chain = chain_of(fp$stop))
  update_state(id, status = "stopped_by_carl", active_seconds = 12)                       # `relay stop`, after the kill
  expect_identical(cut_round_changes(id, read_state(id)), character())
  update_state(id, pending_answer = "C:\\somewhere\\note.md")                              # Qwen's shell, before the cut
  expect_identical(cut_round_changes(id, read_state(id)), "run_control")
})

test_that("the chain record leaves out the run's own labels and fails closed without a record (final review, Fable F1)", {
  ow <- outside_world(); id <- outside_run()
  fp <- outside_fingerprints(id)
  expect_equal(chain_changes(id, fp$stop), "outside_record")                       # nothing recorded yet
  update_state(id, outside_chain = chain_of(fp$stop))
  expect_false(any(c("run_control", "driver_record") %in% names(read_state(id)$outside_chain)))
  expect_equal(chain_changes(id, outside_stop_tier(id)), character())
  update_state(id, review_session = "s-2", driver_pid = 99L)                       # the relay's own writes between rounds
  expect_equal(chain_changes(id, outside_stop_tier(id)), character())
  ow$put("claude/settings.json", "{\"hooks\":{\"PreToolUse\":[]}}")
  expect_equal(chain_changes(id, outside_stop_tier(id)), "claude_settings")
  # a record holding a label the relay does not know is not trusted
  update_state(id, outside_chain = c(chain_of(fp$stop), list(planted = "x")))
  expect_equal(chain_changes(id, outside_stop_tier(id)), "outside_record")
})

test_that("lock files and node_modules code do not change any fingerprint", {
  ow <- outside_world(); id <- outside_run()
  before <- outside_fingerprints(id)
  ow$put("oc/bun.lock", "edited"); ow$put("oc/bun.lockb", "edited"); ow$put("oc/package-lock.json", "{\"a\":1}")
  ow$put("oc/node_modules/x/index.js", "edited code"); ow$put("oc/node_modules/y/lib/z.js", "new code")
  expect_equal(outside_compare(before, outside_fingerprints(id)), list(stop = character(), warn = character()))
})

test_that("a file replaced by a folder, an empty file added and removed files each change the fingerprint (M2)", {
  expect_equal(changed_by(function(ow) {                                        # file -> folder of the same name
    unlink(ow$file("guard/test_x.mjs")); dir.create(ow$file("guard/test_x.mjs"))
  })$stop, "guard")
  expect_equal(changed_by(function(ow) {
    unlink(ow$file("guard/test_x.mjs")); ow$put("guard/test_x.mjs/inner.js", "x")
  })$stop, "guard")
  expect_equal(changed_by(function(ow) {
    unlink(ow$file("oc/opencode.json")); dir.create(ow$file("oc/opencode.json"))
  })$stop, "oc_config")
  expect_equal(changed_by(function(ow) file.create(ow$file("guard/empty.js")))$stop, "guard")   # an empty file added
  expect_equal(changed_by(function(ow) file.create(ow$file("oc/notes2.txt")))$stop, "oc_tree")
  expect_equal(changed_by(function(ow) unlink(ow$file("oc/node_modules/x/package.json")))$stop, "oc_tree")
  expect_equal(changed_by(function(ow) unlink(ow$file("claude/hooks"), recursive = TRUE))$stop, "claude_hooks")
  expect_equal(changed_by(function(ow) unlink(ow$file("guard"), recursive = TRUE))$stop, "guard")
})

test_that("a missing folder is 'absent', an empty one is not, and they differ", {
  ow <- outside_world(); id <- outside_run()
  unlink(ow$file("claude/hooks"), recursive = TRUE)
  expect_equal(unname(outside_fingerprints(id)$stop[["claude_hooks"]]), "absent")
  dir.create(ow$file("claude/hooks"))                                           # present but empty
  empty <- outside_fingerprints(id)
  expect_match(empty$stop[["claude_hooks"]], "^[0-9a-f]{32}$")
  expect_equal(outside_compare(list(stop = c(claude_hooks = "absent"), warn = c(rlib = "test")),
                               list(stop = c(claude_hooks = empty$stop[["claude_hooks"]]), warn = c(rlib = "test")))$stop,
               "claude_hooks")
})

test_that("warn tier: source status and new files in %TEMP%\\opencode", {
  ow <- outside_world(); id <- outside_run()
  before <- outside_fingerprints(id)
  src <- read_brief(run_paths(id)$brief)$fields$repo
  write_lf("new file in the source repo", file.path(src, "untracked.txt"))
  d <- outside_compare(before, outside_fingerprints(id))
  expect_equal(d, list(stop = character(), warn = "src_status"))
  before <- outside_fingerprints(id)
  ow$put("temp/opencode/log2.txt", "new")
  expect_equal(outside_compare(before, outside_fingerprints(id)), list(stop = character(), warn = "oc_temp"))
})

test_that("the source status is read with git --no-optional-locks status through run_prog", {
  ow <- outside_world(); id <- outside_run()
  log <- file.path(ow$root, "git-args.txt")
  fake <- file.path(ow$root, "fake_git.R")
  write_lf(c("args <- commandArgs(TRUE)", "writeLines(args, Sys.getenv('FAKE_GIT_LOG'))", "cat(' M changed.txt')"), fake)
  withr::local_envvar(RELAY_FAKE_GIT = fake, FAKE_GIT_LOG = log)
  fp <- outside_fingerprints(id)
  args <- read_text_lines(log)
  src <- read_brief(run_paths(id)$brief)$fields$repo
  expect_true("--no-optional-locks" %in% args)
  expect_lt(match("--no-optional-locks", args), match("status", args))           # a global option comes before the subcommand
  expect_true("status" %in% args); expect_true("--porcelain" %in% args)
  expect_equal(normalizePath(args[match("-C", args) + 1L]), normalizePath(src))
  expect_true(grepl("^[0-9a-f]{32}$", fp$warn[["src_status"]]))
})

test_that("a failing git status is an error, not a silent hash", {
  ow <- outside_world(); id <- outside_run()
  src <- read_brief(run_paths(id)$brief)$fields$repo
  unlink(file.path(src, ".git"), recursive = TRUE, force = TRUE)
  expect_error(outside_fingerprints(id), "git")
})

test_that("the default folders are under USERPROFILE, never R's HOME", {
  home <- withr::local_tempdir(); other <- withr::local_tempdir()
  withr::local_envvar(USERPROFILE = home, HOME = other, R_USER = other,
                      RELAY_CLAUDE_DIR = NA, RELAY_OC_DIR = NA, RELAY_GUARD_DIR = NA)
  expect_equal(normalizePath(claude_dir(), winslash = "/", mustWork = FALSE),
               normalizePath(file.path(home, ".claude"), winslash = "/", mustWork = FALSE))
  expect_equal(normalizePath(oc_dir(), winslash = "/", mustWork = FALSE),
               normalizePath(file.path(home, ".config", "opencode"), winslash = "/", mustWork = FALSE))
  expect_equal(guard_dir(), file.path(relay_root(), "guard", fsep = "\\"))
  withr::local_envvar(USERPROFILE = "")
  expect_error(claude_dir(), "USERPROFILE")
})

test_that("setup.R points every outside-world target at scratch folders by default (M5)", {
  scratch_root <- normalizePath(tempdir(), winslash = "/")
  inside <- function(path) startsWith(tolower(normalizePath(path, winslash = "/", mustWork = FALSE)), tolower(scratch_root))
  expect_true(inside(claude_dir())); expect_true(inside(oc_dir())); expect_true(inside(guard_dir()))
  expect_true(inside(oc_temp_dir()))
  id <- outside_run()
  fp <- outside_fingerprints(id)                                                 # no per-test override: scratch only
  expect_equal(unname(fp$stop[["claude_hooks"]]), "absent")
  expect_equal(unname(fp$warn[["oc_temp"]]), "absent")
})

test_that("the overrides win over the defaults", {
  d <- withr::local_tempdir()
  withr::local_envvar(RELAY_CLAUDE_DIR = file.path(d, "c"), RELAY_OC_DIR = file.path(d, "o"), RELAY_GUARD_DIR = file.path(d, "g"))
  expect_equal(basename(claude_dir()), "c"); expect_equal(basename(oc_dir()), "o"); expect_equal(basename(guard_dir()), "g")
})

# --- the guard allow list (option A, Task 3) =========================================================================

# Replace a function of the relay for the rest of the test: the relay's code lives in the global environment, so
# testthat::local_mocked_bindings(), which wants a package, does not apply (test-profile.R's mock_relay_function()
# does the same).
global_mock <- function(name, fn, env = parent.frame()) {
  old <- get(name, envir = globalenv())
  assign(name, fn, envir = globalenv())
  withr::defer(assign(name, old, envir = globalenv()), envir = env)
}

# Append raw bytes to a file (a /vouch caught mid-append leaves the last line without its LF).
append_raw <- function(x, path) {
  con <- file(path, "ab")
  on.exit(close(con), add = TRUE)
  writeBin(x, con)
  invisible(path)
}

# A private state allow list for the rows-level tests: RELAY_ALLOW (the gate's file, local_gate_policy()) and a
# fresh RELAY_STATE whose guard folder does not hold the state allow list (the file the allow_list label
# fingerprints) yet. Returns its path.
private_allow <- function(env = parent.frame()) {
  local_gate_policy(env)
  withr::local_envvar(RELAY_STATE = withr::local_tempdir(.local_envir = env), .local_envir = env)
  dir.create(file.path(state_root(), "guard"), showWarnings = FALSE)
  file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME)
}

# A toy run with a private WORK and STATE folder: the shared RELAY_WORK holds runs left by earlier tests, and
# runs_gate_shas() must see only this test's runs; the state allow list starts absent. `id` the run, `p` its
# paths, `repo` the brief's repo, `allow` the state allow list's path.
allow_run <- function(env = parent.frame()) {
  local_gate_policy(env)
  withr::local_envvar(RELAY_WORK = withr::local_tempdir(.local_envir = env),
                      RELAY_STATE = withr::local_tempdir(.local_envir = env), .local_envir = env)
  repo <- workspace_source(env = env)
  id <- toy_run(repo, env = env)
  list(id = id, p = run_paths(id), repo = repo$dir,
       allow = file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME))
}

test_that("allow_list_fp holds the md5 and the size", {
  d <- withr::local_tempdir()
  f <- file.path(d, "a.tsv")
  write_lf(c(ALLOW_HEADER, "s\tp\tt"), f)
  expect_equal(allow_list_fp(f), paste0(md5_of_raw(readBin(f, "raw", file.size(f))), "/", file.size(f)))
  write_lf(c(ALLOW_HEADER, "s\tp\tt", "s2\tp2\tt2"), f)
  expect_equal(allow_list_fp(f), paste0(md5_of_raw(readBin(f, "raw", file.size(f))), "/", file.size(f)))
  expect_false(grepl("^[0-9a-f]{32}$", allow_list_fp(f)))   # not a bare md5 any more
})

test_that("allow_list_fp is 'absent' for a missing file and a directory", {
  d <- withr::local_tempdir()
  expect_equal(allow_list_fp(file.path(d, "none.tsv")), "absent")
  expect_equal(allow_list_fp(d), "absent")
})

test_that("allow_list_rows reads one appended row", {
  f <- private_allow()
  d <- withr::local_tempdir()
  target <- file.path(d, "vouched.txt")
  write_lf("content", target)
  write_lf(ALLOW_HEADER, f)
  old <- allow_list_fp(f)
  res0 <- allow_list_rows(old, f)
  expect_true(res0$ok)
  expect_equal(nrow(res0$rows), 0L)                           # no appended bytes at all: ok, no rows
  row <- vouch_in_test(NULL, target)
  res <- allow_list_rows(old, f)
  expect_true(res$ok)
  expect_equal(nrow(res$rows), 1L)
  expect_equal(res$rows$line, row)
  expect_equal(res$rows$sha, file_sha256(target))
  expect_equal(res$rows$path, normalizePath(target, mustWork = FALSE))
})

test_that("allow_list_rows from absent: header then a row is ok", {
  f <- private_allow()
  expect_false(file.exists(f))
  d <- withr::local_tempdir()
  expect_true(allow_list_rows("absent", f)$ok)                # still absent: ok, no rows
  expect_equal(nrow(allow_list_rows("absent", f)$rows), 0L)
  a <- file.path(d, "a.txt"); write_lf("content", a)
  b <- file.path(d, "b.txt"); write_lf("other", b)
  row1 <- vouch_in_test(NULL, a)                                    # creates the file with ALLOW_HEADER first
  row2 <- vouch_in_test(NULL, b)
  res <- allow_list_rows("absent", f)
  expect_true(res$ok)
  expect_equal(nrow(res$rows), 2L)
  expect_equal(res$rows$line, c(row1, row2))
  expect_equal(res$rows$sha, c(file_sha256(a), file_sha256(b)))
})

test_that("not ok: a removed, an edited or a reordered row; a truncated file; 2 or 4 fields; a bad sha; a relative path; a bare md5 old value", {
  f <- private_allow()
  d <- withr::local_tempdir()
  a <- file.path(d, "a.txt"); write_lf("content", a)
  b <- file.path(d, "b.txt"); write_lf("other", b)
  norm <- function(x) normalizePath(x, mustWork = FALSE)
  ra <- paste(file_sha256(a), norm(a), "t1", sep = "\t")
  rb <- paste(file_sha256(b), norm(b), "t2", sep = "\t")
  write_lf(c(ALLOW_HEADER, ra, rb), f)
  old2 <- allow_list_fp(f)
  clean_bytes <- readBin(f, "raw", file.size(f))

  write_lf(c(ALLOW_HEADER, rb), f)                            # a removed row
  expect_false(allow_list_rows(old2, f)$ok)
  write_lf(c(ALLOW_HEADER, paste(strrep("0", 64), norm(a), "t1", sep = "\t"), rb), f)   # an edited row
  expect_false(allow_list_rows(old2, f)$ok)
  write_lf(c(ALLOW_HEADER, rb, ra), f)                        # a reordered row
  expect_false(allow_list_rows(old2, f)$ok)
  writeBin(clean_bytes[seq_len(length(clean_bytes) - 3L)], f)                # a truncated file
  expect_false(allow_list_rows(old2, f)$ok)

  # Each malformed row on its own: before every case the file is rewritten to header + ra and the old value taken
  # afresh, so the case - not a leftover row - is what fails; every malformed row ends with its LF.
  not_ok_row <- function(row) {
    write_lf(c(ALLOW_HEADER, ra), f)
    old1 <- allow_list_fp(f)
    append_raw(charToRaw(paste0(row, "\n")), f)
    expect_false(allow_list_rows(old1, f)$ok)
  }
  not_ok_row(paste(file_sha256(a), norm(a), sep = "\t"))                    # 2 fields
  not_ok_row(paste(file_sha256(a), norm(a), "t1", "x", sep = "\t"))         # 4 fields
  not_ok_row(paste(strrep("b", 63), norm(a), "t1", sep = "\t"))             # 63 hex digits
  not_ok_row(paste(strrep("B", 64), norm(a), "t1", sep = "\t"))             # an uppercase sha
  not_ok_row(paste(file_sha256(a), "data/a.txt", "t1", sep = "\t"))         # a relative path

  write_lf(c(ALLOW_HEADER, ra, rb), f)
  expect_false(allow_list_rows(unname(tools::md5sum(f)), f)$ok)      # a bare md5 old value (before this task)
  expect_false(allow_list_rows("unreadable", f)$ok)
  expect_false(allow_list_rows("not a value at all", f)$ok)
})

test_that("a last line without LF is read again after a pause", {
  f <- private_allow()
  d <- withr::local_tempdir()
  target <- file.path(d, "vouched.txt")
  write_lf("content", target)
  write_lf(ALLOW_HEADER, f)
  old <- allow_list_fp(f)
  row <- paste(file_sha256(target), normalizePath(target, mustWork = FALSE), iso_now(), sep = "\t")

  append_raw(charToRaw(row), f)                                    # a /vouch caught mid-append
  slept <- 0L
  global_mock("Sys.sleep", function(x) {
    slept <<- slept + 1L
    append_raw(charToRaw("\n"), f)                                 # the append completes during the pause
  })
  res <- allow_list_rows(old, f)
  expect_true(res$ok)                                              # the second read has the LF
  expect_equal(slept, 1L)
  expect_equal(res$rows$sha, file_sha256(target))
  expect_equal(res$rows$line, 2L)

  old2 <- allow_list_fp(f)
  append_raw(charToRaw(paste(strrep("0", 64), "C:/x/y.txt", "t", sep = "\t")), f)   # still without the LF
  global_mock("Sys.sleep", function(x) { slept <<- slept + 1L })
  res2 <- allow_list_rows(old2, f)
  expect_false(res2$ok)
  expect_equal(slept, 2L)                                          # one pause, one re-read, then not ok
  expect_equal(nrow(res2$rows), 0L)

  # The first /vouch caught while writing the header: the header line itself lacks its LF.
  f2 <- private_allow()
  target2 <- file.path(d, "header.txt"); write_lf("header content", target2)
  row2 <- paste(file_sha256(target2), normalizePath(target2, mustWork = FALSE), iso_now(), sep = "\t")
  append_raw(charToRaw(ALLOW_HEADER), f2)                          # the header, without its LF yet
  global_mock("Sys.sleep", function(x) {
    slept <<- slept + 1L
    append_raw(charToRaw(paste0("\n", row2, "\n")), f2)            # the header and the row land during the pause
  })
  res3 <- allow_list_rows("absent", f2)
  expect_true(res3$ok)
  expect_equal(slept, 3L)
  expect_equal(res3$rows$line, 2L)
  expect_equal(res3$rows$sha, file_sha256(target2))
})

test_that(paste0("a vouched path with ", intToUtf8(229), ", ", intToUtf8(228), " or ", intToUtf8(246),
                 " is read and hashed"), {
  fx <- allow_run()
  f <- fx$allow
  d <- withr::local_tempdir()
  folder <- file.path(d, paste0("vouch-", intToUtf8(229), intToUtf8(228), intToUtf8(246)))
  dir.create(folder)
  target <- file.path(folder, paste0("file-", intToUtf8(229), ".txt"))
  write_lf(paste0("hej ", intToUtf8(229), intToUtf8(228), intToUtf8(246)), target)
  row <- vouch_in_test(fx, target)
  res <- allow_list_rows("absent", f)
  expect_true(res$ok)
  expect_equal(res$rows$line, row)
  expect_equal(res$rows$path, normalizePath(target, mustWork = FALSE))
  expect_equal(res$rows$sha, file_sha256(target))                   # read and hashed, the åäö path resolved
  expect_equal(classify_allow_rows(fx$id, res$rows), "outside")     # check A held: a file outside every run folder
})

test_that("a row for another run's hit file inside that run's folder is gate", {
  fx <- allow_run()
  other <- toy_run(workspace_source())
  hit <- file.path(run_paths(other)$review, "hit.txt")
  dir.create(dirname(hit), showWarnings = FALSE)
  write_lf("hit content", hit)
  update_state(other, gate_shas_seen = file_sha256(hit))
  old <- "absent"
  vouch_in_test(fx, hit)
  rows <- allow_list_rows(old, fx$allow)
  expect_true(rows$ok)
  expect_equal(classify_allow_rows(fx$id, rows$rows), "gate")
})

test_that("this run's own hit file inside its own folder is gate, though it is in its ws", {
  fx <- allow_run()
  hit <- file.path(fx$p$ws, "hit.txt")
  dir.create(fx$p$ws, showWarnings = FALSE)
  write_lf("hit content", hit)
  update_state(fx$id, gate_shas_seen = file_sha256(hit))
  vouch_in_test(fx, hit)
  rows <- allow_list_rows("absent", fx$allow)
  expect_true(rows$ok)
  expect_equal(classify_allow_rows(fx$id, rows$rows), "gate")   # check B is skipped: the file is in this run's ws
})

test_that("the same hit bytes vouched at a path outside every run folder are outside, not gate", {
  fx <- allow_run()
  other <- toy_run(workspace_source())
  hit <- file.path(run_paths(other)$review, "hit.txt")
  dir.create(dirname(hit), showWarnings = FALSE)
  write_lf("hit content", hit)
  update_state(other, gate_shas_seen = file_sha256(hit))
  d <- withr::local_tempdir()
  copy <- file.path(d, "copy.txt")                               # a vouch of a copy, outside every run folder
  write_lf("hit content", copy)
  vouch_in_test(fx, copy)
  rows <- allow_list_rows("absent", fx$allow)
  expect_true(rows$ok)
  expect_equal(classify_allow_rows(fx$id, rows$rows), "outside")   # amendment 1: the dialog asks
})

test_that("the CRLF and LF rows of one vouch of a CRLF copy inside the run folder are both gate", {
  fx <- allow_run()
  f1 <- file.path(fx$p$review, "crlf.txt")
  dir.create(fx$p$review, showWarnings = FALSE)
  writeBin(charToRaw("line one\r\nline two\r\n"), f1)   # writeBin() to a path closes the file: the bytes are on disk
  bytes <- readBin(f1, "raw", file.size(f1))
  expect_equal(length(bytes), 20L)
  shas <- c(sha256_of_raw(bytes), sha256_of_raw(crlf_to_lf(bytes)))   # the gate keeps both forms
  expect_false(identical(shas[1], shas[2]))                           # the two forms really differ
  update_state(fx$id, gate_shas_seen = shas)
  line1 <- vouch_in_test(fx, f1, sha = shas[1])   # one /vouch writes a row per form, both at the same path
  line2 <- vouch_in_test(fx, f1, sha = shas[2])
  rows <- allow_list_rows("absent", fx$allow)
  expect_true(rows$ok)
  expect_equal(nrow(rows$rows), 2L)
  expect_equal(rows$rows$line, c(line1, line2))
  expect_equal(rows$rows$sha, shas)
  expect_equal(classify_allow_rows(fx$id, rows$rows), c("gate", "gate"))
})

test_that("a gate sha with a path holding other bytes is other", {
  fx <- allow_run()
  other <- toy_run(workspace_source())
  hit <- file.path(run_paths(other)$review, "hit.txt")
  dir.create(dirname(hit), showWarnings = FALSE)
  write_lf("hit content", hit)
  update_state(other, gate_shas_seen = file_sha256(hit))
  d <- withr::local_tempdir()
  decoy <- file.path(d, "decoy.txt")
  write_lf("other bytes", decoy)
  vouch_in_test(fx, decoy, sha = file_sha256(hit))                   # a gate sha, but the path holds other bytes
  rows <- allow_list_rows("absent", fx$allow)
  expect_true(rows$ok)
  expect_equal(classify_allow_rows(fx$id, rows$rows), "other")   # check A fails
})

test_that("a path in this run's ws or repo (other case, forward slashes) that no gate hit is other", {
  fx <- allow_run()
  f <- fx$allow
  dir.create(dirname(f), showWarnings = FALSE)
  write_lf(ALLOW_HEADER, f)
  old <- allow_list_fp(f)

  w <- file.path(fx$p$ws, "DATA", "x.txt")
  dir.create(dirname(w), recursive = TRUE, showWarnings = FALSE)
  write_lf("content", w)
  row_ws <- paste(file_sha256(w), tolower(gsub("\\", "/", w, fixed = TRUE)), iso_now(), sep = "\t")
  write_lf(row_ws, f, append = TRUE)                             # the same file, other case and forward slashes

  # The repo row in other case and forward slashes: check B holds (this run's ws, review and packet are empty), so
  # only a case-insensitive path_inside() keeps it inside the repo and out of "outside".
  repo_file <- file.path(fx$repo, "README.md")
  row_repo <- paste(file_sha256(repo_file), toupper(gsub("\\", "/", repo_file, fixed = TRUE)), iso_now(), sep = "\t")
  write_lf(row_repo, f, append = TRUE)

  rows <- allow_list_rows(old, f)
  expect_true(rows$ok)
  expect_equal(nrow(rows$rows), 2L)
  expect_equal(classify_allow_rows(fx$id, rows$rows), c("other", "other"))
})

test_that("path_inside ignores case and separator style, takes the folder itself, and needs a separator after it", {
  d <- withr::local_tempdir()
  expect_true(path_inside(d, d))                                        # the folder itself
  expect_true(path_inside(file.path(d, "run-2", "f.txt"), d))           # inside, backslashes
  expect_true(path_inside(paste0(tolower(d), "/run-2/f.txt"), d))       # other case and forward slashes
  expect_true(path_inside(file.path(d, "f.txt"), paste0(d, "\\")))      # a trailing separator on the folder
  expect_false(path_inside(file.path(d, "run-20", "f.txt"), file.path(d, "run-2")))   # the prefix trap
  expect_true(path_inside(file.path(d, "run-20", "f.txt"), file.path(d, "run-20")))
})

test_that("a sha equal to a file in ws, review or packet is other; a file only in ws\\.git does not count", {
  fx <- allow_run()
  d <- withr::local_tempdir()
  for (folder in c("ws", "review", "packet")) {
    f <- fx$allow
    dir.create(dirname(f), showWarnings = FALSE)
    write_lf(ALLOW_HEADER, f)
    old <- allow_list_fp(f)
    target <- file.path(d, paste0("t-", folder, ".txt"))
    write_lf(paste0("same bytes in ", folder), target)
    ours <- file.path(fx$p[[folder]], "same.txt")
    dir.create(fx$p[[folder]], showWarnings = FALSE)
    write_lf(paste0("same bytes in ", folder), ours)
    vouch_in_test(fx, target)
    rows <- allow_list_rows(old, f)
    expect_equal(classify_allow_rows(fx$id, rows$rows), "other", info = folder)   # check B fails: a file of this run
  }
  f <- fx$allow; old <- allow_list_fp(f)
  g <- file.path(fx$p$ws, ".git", "obj", "g.bin")
  dir.create(dirname(g), recursive = TRUE, showWarnings = FALSE)
  write_lf("git bytes", g)                                       # only in ws\.git: left out of check B
  target2 <- file.path(d, "t2.txt")
  write_lf("git bytes", target2)
  vouch_in_test(fx, target2)
  rows <- allow_list_rows(old, f)
  expect_equal(classify_allow_rows(fx$id, rows$rows), "outside")
})

test_that("a file gone since the vouch is other", {
  fx <- allow_run()
  d <- withr::local_tempdir()
  gone <- file.path(d, "gone.txt")
  write_lf("content", gone)
  f <- fx$allow
  dir.create(dirname(f), showWarnings = FALSE)
  write_lf(ALLOW_HEADER, f)
  old <- allow_list_fp(f)
  vouch_in_test(fx, gone)
  unlink(gone)
  rows <- allow_list_rows(old, f)
  expect_true(rows$ok)
  expect_equal(classify_allow_rows(fx$id, rows$rows), "other")   # check A fails: the file is gone
})

test_that("another run's unreadable state adds no gate shas", {
  fx <- allow_run()
  other <- toy_run(workspace_source())
  hit <- file.path(run_paths(other)$review, "hit.txt")
  dir.create(dirname(hit), showWarnings = FALSE)
  write_lf("hit content", hit)
  update_state(other, gate_shas_seen = file_sha256(hit))
  write_lf("not json at all", run_paths(other)$state)            # a half-written state.json
  expect_error(runs_gate_shas(), NA)                             # nothing errors
  expect_false(other %in% names(runs_gate_shas()))               # ... and that run adds no gate shas
  vouch_in_test(fx, hit)
  rows <- allow_list_rows("absent", fx$allow)
  expect_true(rows$ok)
  # not gate: the state is unreadable, so no gate sha matches; check B holds (this run's folders are empty), and
  # the path is outside this run's folder and the repo -> "outside". Were the state read, the class would be gate.
  expect_equal(classify_allow_rows(fx$id, rows$rows), "outside")
})

test_that("allow_list_verdict: all gate rows -> silent; gate and outside rows -> askable; any other row -> stop", {
  fx <- allow_run()
  other <- toy_run(workspace_source())
  hit <- file.path(run_paths(other)$review, "hit.txt")
  dir.create(dirname(hit), showWarnings = FALSE)
  write_lf("hit content", hit)
  update_state(other, gate_shas_seen = file_sha256(hit))
  d <- withr::local_tempdir()
  outside <- file.path(d, "outside.txt")
  write_lf("outside content", outside)
  w <- file.path(fx$p$ws, "w.txt")
  dir.create(fx$p$ws, showWarnings = FALSE)
  write_lf("ws content", w)

  f <- fx$allow
  dir.create(dirname(f), showWarnings = FALSE)
  write_lf(ALLOW_HEADER, f)
  old <- allow_list_fp(f)
  vouch_in_test(fx, hit)
  v <- allow_list_verdict(fx$id, old)
  expect_equal(v$kind, "silent")
  expect_equal(v$classes, "gate")

  vouch_in_test(fx, outside)
  v <- allow_list_verdict(fx$id, old)                            # both appended rows since the original value
  expect_equal(v$kind, "askable")
  expect_equal(v$classes, c("gate", "outside"))

  vouch_in_test(fx, w)
  v <- allow_list_verdict(fx$id, old)
  expect_equal(v$kind, "stop")
  expect_equal(v$classes, c("gate", "outside", "other"))
})

test_that("allow_list_verdict fails closed: an error gives stop and a line in logs\\driver_errors.log", {
  fx <- allow_run()
  d <- withr::local_tempdir()
  outside <- file.path(d, "outside.txt")
  write_lf("outside content", outside)
  f <- fx$allow
  dir.create(dirname(f), showWarnings = FALSE)
  write_lf(ALLOW_HEADER, f)
  old <- allow_list_fp(f)
  vouch_in_test(fx, outside)
  unlink(fx$p$brief)                                             # read_brief() inside the classification errors
  v <- allow_list_verdict(fx$id, old)
  expect_equal(v$kind, "stop")
  expect_null(v$rows)
  expect_null(v$classes)
  expect_match(log_text(file.path(fx$p$logs, "driver_errors.log")), "allow_list_verdict", fixed = TRUE)
})

test_that("accept_allow_list with write = FALSE writes nothing and returns the warning and fields", {
  fx <- allow_run()
  d <- withr::local_tempdir()
  outside <- file.path(d, "outside.txt")
  write_lf("outside content", outside)
  f <- fx$allow
  dir.create(dirname(f), showWarnings = FALSE)
  write_lf(ALLOW_HEADER, f)
  old <- allow_list_fp(f)
  vouch_in_test(fx, outside)
  v <- allow_list_verdict(fx$id, old)
  expect_equal(v$kind, "askable")
  fresh <- outside_stop_tier(fx$id)
  st_before <- read_state(fx$id)
  log_before <- log_text(fx$p$driver_log)                        # "" when the log is not there yet
  r <- accept_allow_list(fx$id, v, fresh, how = "yes", write = FALSE)
  expect_equal(r$log_line, "allow_list: 1 row(s) accepted (0 for a gate stop, 1 by your Yes); rows 2")
  expect_match(r$warning, "^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}Z allow_list: 1 row\\(s\\) accepted")
  expect_equal(r$fields$outside_chain, chain_of(fresh))
  expect_identical(read_state(fx$id), st_before)                 # nothing written
  expect_identical(log_text(fx$p$driver_log), log_before)        # ... and the driver log is untouched

  r2 <- accept_allow_list(fx$id, v, fresh, how = "yes", write = TRUE)   # and write = TRUE writes all three
  st <- read_state(fx$id)
  expect_equal(r2$log_line, r$log_line)                                 # the warning is the same line under a fresh time
  expect_match(r2$warning, paste0("^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2}Z allow_list: 1 row\\(s\\) accepted",
                                  " \\(0 for a gate stop, 1 by your Yes\\); rows 2"))
  expect_equal(r2$fields, r$fields)
  expect_equal(st$outside_warnings, r2$warning)
  expect_equal(st$outside_chain, r2$fields$outside_chain)
  expect_match(log_text(fx$p$driver_log), r2$log_line, fixed = TRUE)
})

# --- the R library fingerprint ----------------------------------------------------------------------------------

test_that("rlib_fingerprint returns the fixed value 'test' in test mode", {
  expect_equal(rlib_fingerprint(), "test")
})

test_that("rlib_fingerprint_real hashes the package listing and writes nothing", {
  lib <- withr::local_tempdir()
  gone <- file.path(withr::local_tempdir(), "none")
  extra <- c(R_LIBS = lib, R_LIBS_USER = lib, R_LIBS_SITE = lib, R_ENVIRON_USER = gone, R_PROFILE_USER = gone)
  a <- rlib_fingerprint_real(extra)
  expect_match(a, "^[0-9a-f]{32}$")
  expect_identical(rlib_fingerprint_real(extra), a)
  expect_equal(list.files(lib, all.files = TRUE, no.. = TRUE), character())     # read only: nothing installed
})

test_that("rlib_fingerprint_real runs Rscript away from the relay's folder (renv must not activate)", {
  d <- withr::local_tempdir()
  log <- file.path(d, "rscript-probe.txt"); fake <- file.path(d, "fake_rscript.R")
  write_lf(c("writeLines(c(normalizePath(getwd(), winslash = '/'), commandArgs(TRUE)[1]), Sys.getenv('FAKE_PROBE_LOG'))",
             "cat(paste(rep('a', 32), collapse = ''))"), fake)
  withr::local_envvar(RELAY_FAKE_RSCRIPT = fake, FAKE_PROBE_LOG = log)
  fp <- rlib_fingerprint_real()
  probe <- read_text_lines(log)
  expect_equal(fp, strrep("a", 32))
  expect_equal(probe[2], "-e")
  expect_false(startsWith(tolower(probe[1]), tolower(gsub("\\\\", "/", relay_root()))))   # not ROOT, whose .Rprofile starts renv
  expect_false(file.exists(file.path(probe[1], ".Rprofile")))
})

test_that("rlib_fingerprint_real is an error when the child fails", {
  d <- withr::local_tempdir(); fake <- file.path(d, "fake_rscript.R")
  write_lf("quit(status = 3)", fake)
  withr::local_envvar(RELAY_FAKE_RSCRIPT = fake)
  expect_error(rlib_fingerprint_real(), "fingerprint failed")
})

# --- outside_compare --------------------------------------------------------------------------------------------

test_that("outside_compare splits stop and warn tiers", {
  o <- list(stop = c(guard = "a", oc_config = "b", agents = "c"), warn = c(rlib = "d", src_status = "e", oc_temp = "f"))
  n <- o; n$stop["guard"] <- "z"; n$warn["rlib"] <- "y"
  expect_equal(outside_compare(o, n), list(stop = "guard", warn = "rlib"))
})

test_that("outside_compare reports nothing for equal fingerprints and everything that changed", {
  o <- list(stop = c(guard = "a", oc_config = "b", agents = "c"), warn = c(rlib = "d", src_status = "e", oc_temp = "f"))
  expect_equal(outside_compare(o, o), list(stop = character(), warn = character()))
  n <- o; n$stop[c("oc_config", "agents")] <- "z"; n$warn["oc_temp"] <- "y"
  expect_equal(outside_compare(o, n), list(stop = c("oc_config", "agents"), warn = "oc_temp"))
})

test_that("outside_compare treats a target present on one side only, or NA, as changed", {
  o <- list(stop = c(guard = "a", agents = "c"), warn = c(rlib = "d"))
  n <- list(stop = c(guard = "a", agents = "c", oc_config = "b"), warn = c(rlib = NA_character_))
  expect_equal(outside_compare(o, n), list(stop = "oc_config", warn = "rlib"))
})
