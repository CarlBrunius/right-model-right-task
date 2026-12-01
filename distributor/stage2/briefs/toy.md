id: toy-trim
repo: C:\Users\carbr446\AppData\Local\llm-relay-work\toy-repo
base: HEAD
class: a
spec: SPEC.md
plan_stage: yes
test_command: Rscript tests/run_tests.R
lane: relay

## Goal

Make `trim_mean()` in `R/stats_util.R` stop with a clear error for a `trim` outside [0, 0.5), as `SPEC.md` describes,
instead of silently ignoring it.

## Done when

- `trim_mean()` errors for `trim` = -0.1, 0.5, 0.6, NA and c(0.1, 0.2), with a message that names `trim`.
- New tests for those five cases are in `tests/test_stats_util.R`, and `Rscript tests/run_tests.R` reports 0 failed.
- Valid `trim` values give the same results as before.

## Out of scope

Any other function or file; changing the default `trim`; adding packages.

## Stop and ask

Whether `NA` values in `x` should be dropped or should be an error: ask Carl, do not decide.
