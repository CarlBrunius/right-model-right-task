id: bt-batch
repo: C:\Users\carbr446\OneDrive - Uppsala universitet\Documents\R_proj\BiancaTransfer
base: 00423ab
class: a
spec: doc/TASKS.md
plan_stage: yes
test_command: mkdir -p analysis && Rscript src/tests/run_tests.R
lane: relay

## Goal

Three small defects, in this order (T-12 and T-11 from the spec, task 93 below):

- **T-12:** `pack_transfer` hashes `move.sh` twice in one run. Remove the second hash, keeping what proves the
  bundle placer arrived intact, and pin the hash count with a test.
- **T-11:** the "fail before hashing" comment in `sync_check write` is false (the denylist runs after hashing).
  Either the comment is corrected to match the code, or the code is changed to match the comment, with a test
  pinning whichever is chosen.
- **Qwentin task 93** (not in doc/TASKS.md; this brief is its spec): split the "allowlist empty" and "allowlist
  absent" messages, which read identically today. Where `postrun.R` reports that no allowlist rule admits a file
  (around `src/postrun.R:210`, the default-deny message), the operator cannot tell whether the allowlist file is
  missing or present but empty. Each case gets its own wording.

## Done when

- T-12: the second hash of `move.sh` is gone; a test pins the number of times `move.sh` is hashed in one run, and the
  placer's copy is still verified.
- T-11: comment and code agree, as Carl decided, and a test pins the chosen behaviour.
- Task 93: an absent allowlist and an empty allowlist give two different messages; a test pins each (watched failing
  first), and a file the allowlist does not admit when the allowlist has rules keeps today's message.
- `Rscript src/tests/run_tests.R` reports 0 failed. Run it as `mkdir -p analysis && Rscript src/tests/run_tests.R`:
  the runner requires an `analysis/` folder, which git does not track (it is empty in a fresh clone).

## Out of scope

Every other task in doc/TASKS.md; a persistent hash cache (the spec says it has no safe key); the transfer and bundle
formats; adding packages.

## Stop and ask

T-11: whether the comment or the code is right depends on the baseline writer's intended semantics. Ask Carl which
one to change before writing any T-11 code or comment; do not decide.
