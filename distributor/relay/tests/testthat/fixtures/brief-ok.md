id: toy-task
repo: {{REPO}}
base: {{BASE}}
class: a
spec: below
plan_stage: yes
test_command: Rscript -e "testthat::test_local()"
lane: relay

## Goal
Add `add_one(x)` to `R/toy.R`.

## Done when
- `add_one(1)` returns 2
- the tests in `tests/testthat/test-toy.R` pass

## Out of scope
Anything outside `R/` and `tests/`.

## Stop and ask
If the choice between T-11 option A and option B is not settled by the spec, stop and ask.
