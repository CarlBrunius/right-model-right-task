id: muvar-219
repo: C:\Users\carbr446\Dev\MUVAR
base: 8ae1ebd
class: a
spec: .planning/ISSUE-2026-09-23-rngkind-not-restored.md
plan_stage: yes
test_command: Rscript "C:/Users/carbr446/Dev/llm-relay/relay/tools/testthat_counts.R" .
lane: relay

## Goal

Fix the defect in the spec: `run_folds()` in `R/parallel.R` does not restore the caller's `RNGkind()`, so only the
first `seed=` fit in an R session is reproducible. Restore the kind on exit, registered before the `.Random.seed`
handlers so the seed restore runs last, as the spec's "Suggested fix" says, and add platform-independent regression
tests that drive the caller's RNG kind directly.

## Done when

- `run_folds()` restores the caller's RNG kind on exit, in both branches: when `.Random.seed` existed on entry and when
  it did not.
- A test shows the folds of a fit with a fixed `seed` are identical whether the caller's kind was Mersenne-Twister or
  L'Ecuyer-CMRG, and that the caller's kind is handed back afterwards.
- A test covers the branch where `.Random.seed` did not exist on entry (the one that actually fails today), and fails
  against the current code before the fix.
- The full test suite reports 0 failed.

## Out of scope

The Windows PSOCK note in STATE.md; the downstream project's `with_pinned_rng()`; any other function or file except
`R/parallel.R` and the tests; adding packages.

## Stop and ask

If the fix needs a change to `MUVAR()`'s arguments, its documented meaning of `seed=`, or anything outside
`R/parallel.R`, stop and ask Carl before writing it.
