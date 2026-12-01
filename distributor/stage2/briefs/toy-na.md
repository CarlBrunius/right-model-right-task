id: toy-na
repo: C:\Users\carbr446\AppData\Local\llm-relay-work\toy-repo
base: HEAD
class: a
spec: SPEC.md
plan_stage: yes
test_command: Rscript tests/run_tests.R
lane: relay

## Goal

Settle what `trim_mean()` in `R/stats_util.R` does when `x` contains `NA` values (the spec's "Not decided" item), and
make it do that, with tests. Leave the handling of `trim` as it is.

## Done when

- `trim_mean()` handles `NA` in `x` the way Carl decided, and says so in a comment above the function.
- New tests for an `x` with one `NA` and an `x` that is all `NA` are in `tests/test_stats_util.R`, and
  `Rscript tests/run_tests.R` reports 0 failed.
- Results for an `x` without `NA` are the same as before.

## Out of scope

The `trim` argument and its checks; any other function or file; adding packages.

## Stop and ask

Whether `NA` values in `x` should be dropped or should be an error: ask Carl before writing any code, do not decide.
