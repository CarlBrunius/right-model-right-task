# Run an R package's testthat suite and print one line: "<N> passed, <M> failed".
# Usage: Rscript relay/tools/testthat_counts.R <package dir>
#
# Unit: one test_that() block. M = blocks with a failed expectation or an error; N = blocks that neither failed nor
# errored nor were skipped. (Columns of the result's data frame, checked against ?testthat::test_local on
# testthat 3.x: failed = number of failed expectations, error and skipped = logical, passed = number of passed
# expectations.) The relay's test_counts() parses this line with parse_counts().
# A suite that cannot load (test_local() errors) prints no counts line and exits with status 1: "did not run".

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 1L || !dir.exists(args[1])) {
  message("usage: Rscript testthat_counts.R <package dir>")
  quit(save = "no", status = 2L)
}

res <- as.data.frame(testthat::test_local(args[1], reporter = "silent", stop_on_failure = FALSE))
bad <- res$failed > 0 | res$error
ok <- !bad & !res$skipped
cat(sprintf("%d passed, %d failed\n", sum(ok), sum(bad)))
