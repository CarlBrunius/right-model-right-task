id: bt-t38
repo: C:\Users\carbr446\OneDrive - Uppsala universitet\Documents\R_proj\BiancaTransfer
base: 00423ab
class: a
spec: doc/TASKS.md
plan_stage: yes
test_command: mkdir -p analysis && Rscript src/tests/run_tests.R
lane: relay

## Goal

Task T-38 in the spec ("the console names the token but not the line it is on"): when `postrun.R` reports a content
finding on the console, it also prints the line number of the match in the file. The line number stays
console-only: it must never appear in any file the bundle carries, nor in a journal (invariant I5).

## Done when

- A content finding's console line names the line number of each match (derived from the offsets `content_gate()`
  already finds, by counting newlines before the offset).
- `src/tests/test_postrun.R` asserts, watched failing first, that a content finding names the line.
- The same test asserts that the line number appears in no file the bundle carries, with a control that shows the
  assertion can fail (the absence assertion must be able to see a planted line number).
- `Rscript src/tests/run_tests.R` reports 0 failed. Run it as `mkdir -p analysis && Rscript src/tests/run_tests.R`:
  the runner requires an `analysis/` folder, which git does not track (it is empty in a fresh clone).

## Out of scope

Any other task in doc/TASKS.md (T-31's capture, T-37, T-04 and the rest); what the content gate reads or matches;
the bundle and journal formats; adding packages.

## Stop and ask

If showing the line number needs anything written outside the console, or a change to what `content_gate()` returns
that other callers see, stop and ask Carl before writing it.
