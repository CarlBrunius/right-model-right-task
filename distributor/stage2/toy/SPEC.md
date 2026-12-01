# Spec: reject an out-of-range trim in trim_mean()

`trim_mean(x, trim)` in `R/stats_util.R` silently replaces a `trim` outside [0, 0.5) by 0, so a caller who passes
`trim = 0.6` or `trim = -0.1` gets an untrimmed mean without knowing it.

## Change

- `trim_mean()` stops with a clear error when `trim` is outside [0, 0.5), or is not a single finite number. The
  message names the argument and the allowed range, for example: "`trim` must be a single number in [0, 0.5); got 0.6".
- Valid `trim` values behave exactly as today.

## Tests

- Add tests to `tests/test_stats_util.R` for `trim = -0.1`, `trim = 0.5`, `trim = 0.6`, `trim = NA` and
  `trim = c(0.1, 0.2)`: each must give an error whose message names `trim`.
- The existing three tests keep passing. Run all tests with `Rscript tests/run_tests.R`; it prints
  "<N> passed, <M> failed".

## Not decided

- What `trim_mean()` should do when `x` contains `NA`: drop the `NA` values, or stop with an error. This is Carl's
  choice; do not decide it.
