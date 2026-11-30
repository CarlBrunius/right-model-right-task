# Tests for R/stats_util.R. Each check() call is one test; run them with tests/run_tests.R.

check("untrimmed mean equals mean()", {
  x <- c(1, 2, 3, 4, 100)
  isTRUE(all.equal(trim_mean(x, trim = 0), mean(x)))
})

check("trim 0.2 drops one value from each end of five", {
  isTRUE(all.equal(trim_mean(c(1, 2, 3, 4, 100), trim = 0.2), 3))
})

check("default trim is 0.1", {
  x <- c(-50, 1:18, 50)
  isTRUE(all.equal(trim_mean(x), mean(x, trim = 0.1)))
})
