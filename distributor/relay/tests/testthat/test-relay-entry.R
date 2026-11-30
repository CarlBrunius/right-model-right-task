test_that("relay.R prints usage and exits 2 for a missing or unknown command, from any folder", {
  relay_r <- file.path(relay_root(), "relay.R")
  for (args in list(character(), "no_such_command")) {
    r <- run_prog("rscript", c(relay_r, args), wd = tempdir(), timeout = 60)
    expect_equal(r$status, 2L, info = paste(args, collapse = " "))
    expect_match(r$stderr, "usage: Rscript relay.R", fixed = TRUE)
  }
})

test_that("the relay-start skill never writes class a itself and cites the routing rules by absolute path (Task 14 re-review)", {
  skill <- readLines(file.path(relay_root(), "entry", "relay-start", "SKILL.md"), warn = FALSE, encoding = "UTF-8")
  expect_false(any(grepl("^\\s*class:\\s*a\\s*$", skill)))                     # N1: the brief template the b/c/d path reuses
  expect_true(any(grepl("class: <the letter Carl gave>", skill, fixed = TRUE)))
  expect_false(any(grepl("(?<![\\\\/A-Za-z])routing/ROUTING\\.md", skill, perl = TRUE)))   # N2: never a relative path
  expect_true(any(grepl("C:\\Users\\carbr446\\Dev\\llm-relay\\routing\\ROUTING.md", skill, fixed = TRUE)))
  expect_true(any(grepl("any other file Carl points to", skill, fixed = TRUE)))
  expect_true(any(grepl("`base: HEAD` is accepted", skill, fixed = TRUE)))      # N3
  expect_true(any(grepl("never run for a refused brief", skill, fixed = TRUE)))
  expect_false(any(grepl("(1, 3)", skill, fixed = TRUE)))                       # cmd_start never exits 3
})

test_that("relay.R dispatches to cmd_<name> with the relay's library, from any folder", {
  # The throwaway command cmd_probe is defined by a profile the child reads at startup (before relay.R runs).
  prof <- tempfile("probe", fileext = ".R")
  writeLines("cmd_probe <- function(...) cat('LIB', .libPaths()[1], 'ARGS', ..., '\\n')", prof)
  r <- run_prog("rscript", c(file.path(relay_root(), "relay.R"), "probe", "x", "y"), wd = tempdir(), timeout = 60,
                env = child_env(extra = c(R_PROFILE_USER = prof)))
  expect_equal(r$status, 0L, info = r$stderr)
  expect_match(r$stdout, "LIB .*renv/library.* ARGS x y")
})
