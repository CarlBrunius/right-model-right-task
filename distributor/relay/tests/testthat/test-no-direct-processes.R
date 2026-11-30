# Every external program starts in relay/R/programs.R (run_prog); no other relay file may start one itself.
# Calls: system(), system2(), shell(), shell.exec(), pipe() (with optional space before the parenthesis);
# packages: any mention of processx or callr (library(processx), requireNamespace, ::, process$new ...).
call_pattern <- "\\b(system2?|shell|shell\\.exec|pipe)\\s*\\("
pkg_pattern <- "processx|callr"

offenders <- function(files) {
  hits <- character()
  for (f in files) {
    text <- paste(readLines(f, warn = FALSE), collapse = "\n")
    if (grepl(call_pattern, text, perl = TRUE)) hits <- c(hits, paste(basename(f), "call"))
    if (grepl(pkg_pattern, text)) hits <- c(hits, paste(basename(f), "package"))
  }
  hits
}

test_that("only programs.R starts external processes", {
  files <- list.files(file.path(relay_root(), "relay", "R"), pattern = "\\.R$", full.names = TRUE)
  expect_true("programs.R" %in% basename(files))
  expect_identical(offenders(files[basename(files) != "programs.R"]), character())
})

test_that("only claude.R starts claude: one place takes the lock and re-checks the gate (final review, Fable Q4-1)", {
  files <- list.files(file.path(relay_root(), "relay", "R"), pattern = "\\.R$", full.names = TRUE)
  starts <- vapply(files, function(f) grepl("run_prog\\(\\s*[\"']claude[\"']", paste(readLines(f, warn = FALSE), collapse = "\n")), NA)
  expect_identical(basename(files[starts]), "claude.R")
  # the pattern can fail: a planted call elsewhere is found
  planted <- tempfile(fileext = ".R"); writeLines("r <- run_prog( 'claude', args, wd = '.')", planted)
  expect_true(grepl("run_prog\\(\\s*[\"']claude[\"']", paste(readLines(planted), collapse = "\n")))
})

test_that("the static check can fail: planted offenders are caught, clean code is not", {
  d <- tempfile("static"); dir.create(d)
  planted <- file.path(d, c("a.R", "b.R", "c.R", "d.R", "e.R", "f.R", "g.R", "ok.R"))
  writeLines("x <- system2('git')", planted[1])
  writeLines("p <- processx::run('git')", planted[2])
  writeLines("callr::r(function() 1)", planted[3])
  writeLines("x <- system2 ('git')", planted[4])
  writeLines("con <- pipe('dir')", planted[5])
  writeLines("shell.exec('x')", planted[6])
  writeLines(c("library(processx)", "run('git')"), planted[7])
  writeLines(c("y <- run_prog('git', 'status', wd = '.')", "z <- file_system(1)", "w <- my.pipe_x"), planted[8])
  expect_identical(offenders(planted),
                   c("a.R call", "b.R package", "c.R package", "d.R call", "e.R call", "f.R call", "g.R package"))
})
