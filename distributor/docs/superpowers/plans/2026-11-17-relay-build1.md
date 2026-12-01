# llm-relay build 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Extend the Stage 2 R relay so that it implements a plan Carl approved in Claude, task by task with Qwen,
with Opus reviews at the planner's checkpoints, takeovers by Sonnet or Opus, and stop tabs that cost nothing until
Carl opens them. Before any of that, it gives step 0 the tools to measure one real plan both ways.

**Architecture:** The runner stays the R core in `relay/R/` (decision 1). Phase A changes only measurement and the
`sdd-local` skill, so step 0 can run on the Stage 2 relay as it is. Phase B checks the facts of spec section 8.
Phase C replaces the driver's single implement/review loop with a segment loop: a plan parser (`plan.R`) feeds a new
pure state machine (`next_step()`), and the existing gate, containment, packet, takeover and `take` code is reused
with the changes listed per task. New pieces live in their own files: `plan.R`, `stoptab.R`, `record.R` and
`relay/stoptab/stop_tab.ps1`.

**Tech Stack:** R 4.6.1 with `processx`, `jsonlite`, `ps`, `withr` and `testthat`, pinned by this repo's `renv`;
Node 26 (the gate, unchanged); `opencode.exe` (Qwen3.8); `claude` CLI 2.1.x; Windows Terminal (`wt.exe`); Windows
PowerShell 5.1; Git for Windows; `uv` (Python repos only).

**Spec:** `docs/superpowers/specs/2026-11-17-relay-build1-design.md` (approved 2026-11-17), called "the spec" below.
Section numbers such as 6.3 refer to it. Where it is silent, the Stage 2 spec
(`docs/superpowers/specs/2026-10-29-stage2-relay-design.md`) and the built code hold. Do not reopen the spec's section
4 decisions or the decisions in `NOTES.md`.

Below, `ROOT` = `C:\Users\carbr446\Dev\llm-relay`, `WORK` = `%LOCALAPPDATA%\llm-relay-work`, `STATE` =
`%LOCALAPPDATA%\llm-relay`, `SKILLS` = `C:\Users\carbr446\Dev\claude-skills`.

## Global Constraints

- Never print or copy the OpenLLM key (`~/.local/share/opencode/auth.json`). Never edit
  `~/.claude/hooks/llm-egress-guard.js` or `~/.claude/llm-egress-policy.json`; if the egress guard blocks, stop and
  say what it blocked.
- No personal data to any model. Never read under OneDrive except the BiancaTransfer repo; never any governed project's folder.
- Never touch Carl's R library or the renv cache; R test children in scratch worktrees stay out of
  `%LOCALAPPDATA%\R\cache`. The same goes for Carl's Python and uv caches.
- `guard/` does not change in this plan.
- Write files with Write/Edit, not heredocs. Git Bash is `%LOCALAPPDATA%\Programs\Git\bin\bash.exe`. PowerShell 5.1
  has no `&&`. A `.ps1` file that holds non-ASCII text is saved as UTF-8 with BOM.
- A `claude` started from a Claude session (facts, live checks) first strips `CLAUDE_CODE_*` (except
  `CLAUDE_CODE_GIT_BASH_PATH`), `CLAUDECODE` and `CLAUDE_PID`, or no transcript is saved.
- Commit only when Carl asks; stage named files; never push llm-relay; commit email `carl.brunius@gmail.com`.
- Never orchestrate a Qwen pipeline from a long Claude session. Live runs (Task 22) are started with `relay start`
  and left alone.
- Tests never start the real `opencode`, `claude`, `wt` or toast: with `RELAY_TEST=1`, `relay_programs()` errors
  unless the matching `RELAY_FAKE_*` variable is set. Every external program goes through `run_prog()`
  (`test-no-direct-processes.R`).
- Quota yardstick: input + cache write + cache read + output; Opus weight 2.3 against Sonnet; **Fable weighted as
  Opus and flagged as a lower bound**; any other model is reported unweighted and never dropped; cache reads are also
  reported separately.
- Models: Qwen `scilifelab/Qwen/Qwen3.8-27B`; reviewer `claude -p --model opus --effort high`; takeover `claude -p
--model <sonnet|opus> --effort high`; stop session `claude --model opus` (interactive).
- Only class `a` passes the gate. `frontend: opencode` is refused at `start`.
- Ping text is status only (`run <id>: needs you (<kind>)`), never content.
- **A file name Qwen's shell chose never goes into a Claude prompt or a packet file.** Such names appear only in
  `logs\` files and in Carl's terminal (`relay status`). **Nothing the reviewer, a takeover or Carl is told to trust
  is read from a file Qwen's shell could have written unless a fingerprint or sha recorded by the relay covers it**
  (the run's plan, the deviation record, the planning folder: see Shared names).
- Relay test command, from `ROOT`, output to a log, read the tail:
  `Rscript -e "testthat::test_dir('relay/tests/testthat', reporter = 'summary', stop_on_failure = TRUE)" > relay/tests/last.log 2>&1`.
  One file: add `filter = '<name>'`, where `<name>` matches `test-<name>.R`. Gate tests:
  `node --test relay/node/test_gate_scan.mjs`.
- **Red window:** from Task 7 to the end of Task 14, the full suite is expected to fail in `test-drive.R`,
  `test-commands.R`, `test-next-step.R`, `test-profile.R` and `test-briefing.R`. These files drive runs or name
  removed fields and steps.
  - Each task that removes a name updates its unit tests (in `test-checks.R`, `test-brief-run.R` and `test-review.R`)
    in the same task, so those files' filters pass at the end of that task.
  - `test-profile.R` and `test-briefing.R` are brought up to date in Task 14.
  - Each task's verification names the filters that must pass.
  - **The full suite must exit 0 at the end of Task 14 and of every later task.**
- **Old runs:** take or delete every existing run in `WORK` before Task 9. After it, a state without the new fields
  is refused, as today (`write_state()`, `run.R:110-115`).
- Values fixed by this plan: at most 1 Qwen fix round per segment, then a takeover; at most 1 checkpoint per two
  tasks (the planner's rule, not enforced); stop batching window 60 s; usage-limit wait until the reset time plus
  2 min, or 30 min when no reset time can be read; a usage-limit ping is repeated after 5 h at most.

## Shared names (every task uses these)

**State fields** (`run.R` `STATE_FIELDS`). Removed, together with every use of them: `plan_stage`, `plan_version`,
`plan_revisions`, `bonus`, `qwen_plan_session`, `approved_plan_review`, `fix_round`, `has_code`. Added:

| field                     | type                                    | meaning                                                                                                                   | fingerprint group |
| ------------------------- | --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------- | ----------------- |
| `language`                | `"r"` or `"python"`                     | from the brief at `start`                                                                                                 | run_state         |
| `plan_files`              | integer                                 | the plan version the run follows (`plan\PLAN-v<plan_files>.md`); was in ROUND_WRITTEN_FIELDS, moves to RUN_CONTROL_FIELDS | run_control       |
| `plan_sha`                | sha256 hex                              | of that plan version; checked at every read of the plan                                                                   | run_control       |
| `deviations`              | character                               | the `[deviation]` items of approved reviews; the packet's `DEVIATIONS.md` is written from this field only                 | run_control       |
| `tasks`, `checkpoints`    | integer vectors                         | the plan's task numbers; the task numbers after which a review runs (always holds the last)                               | run_state         |
| `task_i`                  | integer                                 | index into `tasks` of the task the next `task` step runs                                                                  | run_state         |
| `seg_first`, `seg_last`   | integer                                 | indices into `tasks` of the current segment                                                                               | run_state         |
| `seg_base`                | commit sha                              | the review repo's commit the last approving review saw (base at the start)                                                | run_control       |
| `seg_fixes`               | integer                                 | Qwen fix rounds done in this segment (0 or 1)                                                                             | run_state         |
| `seg_takeover`            | logical                                 | the segment's work is a takeover's                                                                                        | run_state         |
| `seg_review`              | path or NULL                            | this segment's last review file (NULL at a segment start)                                                                 | run_control       |
| `takeover_model`          | NULL, `"sonnet"` or `"opus"`            | the pending or last takeover's model                                                                                      | run_state         |
| `takeover_from`           | commit sha or NULL                      | the review commit a takeover step first started from; kept across a usage-limit repeat (Task 15)                          | run_control       |
| `early_ends`, `takeovers` | integer                                 | counted over the whole run                                                                                                | run_state         |
| `rest_to_claude`          | logical                                 | the rest of the plan goes to Claude                                                                                       | run_state         |
| `denied_files`            | character (in `STATE_CHARACTER_FIELDS`) | paths in the segment's diff whose read the egress guard denied a review                                                   | run_state         |
| `stop_sessions`           | list of `list(session, n, kind)`        | stop-tab Claude sessions started for this run                                                                             | run_control       |
| `waiting_quota_since`     | ISO time or NULL                        | set while a Claude call waits for a usage limit to reset (never inside a round bracket)                                   | run_state         |

`run_control_fp()` also hashes `plan\` and `spec\` (whole trees). The brief (already hashed) gains `origin_session`
and `origin_dir`.

**Driver steps:** `gate_ws`, `task`, `review`, `fix`, `takeover`, `done`. **Events:** `pass`, `round_done`,
`early_end`, `approved`, `needs_fixes`, `denied_minor`, `takeover`, `needs_carl`, `quota_wait`, `refused`,
`gate_hit`, `outside_stop`, `outside_before`, `harness_error`, `takeover_failed`.

**Review kinds** (`write_packet()`, `run_review()`): `code` (the segment's first review: diff `seg_base..HEAD`),
`rereview` (after a fix: the fix delta and `seg_review`), `takeover_review` (after a takeover: diff `seg_base..HEAD`,
plus `seg_review` when the segment has one; its prompt is `review_code.md`, whose text covers both cases), `answer`
(as today). `REVIEW_PROMPTS` gains `takeover_review = "review_code"`. The takeover's own packet kind: `takeover`.

**Review tags** (`parse_review()`): `[defect:critical]`, `[defect:important]`, `[defect:minor]`, `[carl]`,
`[deviation]`. Block lines: `VERDICT: approved|needs_fixes|needs_carl` and `TAKEOVER: none|sonnet|opus`.

**Run paths** added to `run_paths()`: `venv` (`<run>\venv`), `uv` (`<run>\uv`), `stop_sessions_tsv`
(`<run>\stop_sessions.tsv`). STATE files: `STATE\stop-sessions\<run id>-<n>\`, `STATE\stop-batch.json`,
`STATE\quota-wait.json`, `STATE\status\<run id>.json`, `STATE\delegation-record.tsv`, `STATE\sdd-rate.tsv`.

## Review Focus

These are inputs the spec implies that are most likely to bite. Each has a test in the task named.

1. **A plan whose task headings are not `### Task N:`**, such as `## Task 3:` or `### Task 3 -`. Expected: `start`
   refuses it and prints the line numbers. Test `parse_plan refuses task-like headings it does not read` (Task 8),
   and `start prints the plan's problem lines` (Task 9).
2. **A repo or briefing path with spaces, or a `;`, in a stop tab's command line** (`wt.exe` splits on `;`).
   Expected: spaces are quoted; a `;` refuses the tab with a logged note, and the ping still goes out. Test
   `stop tab argv quotes spaces and refuses semicolons` (Task 17).
3. **Three runs stopped by one skill edit, the third more than 60 s later.** Expected: the first two give one ping
   and one tab that lists both; the third gets its own. Test `stop batch joins within 60 s only` (Task 17).
4. **A usage limit while several runs wait.** Expected: one ping per limit; every waiting run shows `waiting_quota`
   in `relay status`; each run retries after the reset; no harness stop. Tests `usage limit pings once across runs`
   and `usage limit in a takeover repeats the step` (Task 15).
5. **pytest summaries in other shapes**: `1 failed, 12 passed, 3 warnings in 2.1s`; `12 passed, 2 skipped,
1 xfailed in 0.3s`; `no tests ran in 0.1s`; `3 errors in 0.4s`; `40 passed in 75.32s (0:01:15)`. Expected:
   passed and failed (with errors counted as failed) are read in any order; "no tests ran" means ran with 0 passed.
   Test `parse_counts_pytest reads every summary shape` (Task 20).

## Cost of building, and payback (spec section 10)

Reference: Stage 2 cost about 2.45 billion quota tokens (a lower bound: its scripts dropped non-Opus/Sonnet tokens)
for about 18,250 lines (7,236 of R, 11,014 of tests): about 134k tokens per line, most of it in review and fix
rounds. Build 1 changes, by this plan's count, about 2,000-3,000 lines of R and prompts and 3,000-5,000 lines of
tests.

- **SDD at Stage 2's rate:** about 0.7-1.1 billion quota tokens.
- **Native in a Sonnet session, with light reviews except where a task is marked _full_, and one final Opus/Fable
  review:** about 0.2-0.4 billion. This is a guess, since Stage 2 has no native arm to scale from.
- **Not in these figures:** step 0, Phase A, the facts, the live runs and this plan's reviews.
- **Payback** = build cost / (SDD cost − relay cost per run). Step 0 measures the denominator:
  - **0.3 billion build:** 30 runs at a 10M saving per run, 100 at 3M, 300 at 1M.
  - **1 billion build:** 100, 330 and 1,000 runs at the same savings.
  - **If the relay saves nothing per run** (the trial's relay/estimate ratios ran up to 2.94), there is no payback.
  - Step 0 also gives Carl's run rate, which turns these counts into weeks.
- **One lever that does not reopen the design:** delegate this plan's _light_ tasks to the Stage 2 relay. Two
  conditions:
  - Those runs must work on a separate checkout. Editing `relay\` in the live repo changes the `relay_code`
    fingerprint and stops every active run, and Task 4 and Task 7 change `claude_skills` the same way.
  - Such a run is a paired benchmark only if the same task also runs in SDD.

## Phase plan

**Carl, 2026-11-17:** Phase A runs natively in a fresh Claude session, followed by one Fable review of the diff.
Phase C's execution method is decided at the go after step 0.

- **Phase A (Tasks 1-4): now, before step 0.** Measurement and the checkpoint rule only. In `relay/R/`, only
  `profile.R` changes.
- **Step 0 (Carl, then Claude): not a task.** Carl runs a real plan both ways (NOTES next steps 2-3). Claude counts
  both arms with Task 2's script and gives the projection. **Phase B starts only after Carl says go.**
- **Phase B (Tasks 5-6): the facts of spec section 8,** before any task that relies on them.
- **Phase C (Tasks 7-22): build 1.**

Review tier per task (sdd-local): **full** = guards, containment, approvals, permissions, records the reviewer
trusts; **light** = one review round that fixes only Critical and Important findings.

---

## Phase A: before step 0

### Task 1: Count Fable as Opus and report every other model (light)

**Files:**

- Modify: `relay/R/profile.R:29-57` (`model_family()`, `claude_quota()`, `claude_other_tokens()`) and
  `run_summary()` (`profile.R:526`)
- Modify: `analysis/token_split.R:66` (beside `other_model_tokens`, add `fable_tokens`)
- Test: `relay/tests/testthat/test-profile.R`

**Interfaces:**

- Produces: `model_family(model)` returns `"opus"`, `"sonnet"`, `"fable"` or `"other"`;
  `claude_quota(rows)` = Sonnet + `OPUS_WEIGHT` × (Opus + Fable); `claude_fable_tokens(rows)` = the unweighted Fable
  total; `claude_other_models(rows)` = a named numeric vector of unweighted totals per model name in the `other`
  family (`numeric(0)` when none). `claude_other_tokens(rows)` = `sum(claude_other_models(rows))`. `run_summary()`
  adds the columns `fable_tokens` and `other_models` (the `model=tokens` pairs joined with `;`, or `-`).

- [ ] **Step 1: Write the failing tests** in `test-profile.R`:

```r
test_that("claude_quota weights Fable as Opus", {
  rows <- data.frame(model = c("claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5"),
                     input = c(10, 10, 10), cache_write = 0, cache_read = 0, output = 0)
  expect_equal(model_family(rows$model), c("fable", "opus", "sonnet"))
  expect_equal(claude_quota(rows), 10 + 2.3 * 20)
  expect_equal(claude_fable_tokens(rows), 10)
})
test_that("claude_other_models names every unweighted model", {
  rows <- data.frame(model = c("claude-haiku-5-5", "claude-haiku-5-5", "mystery"), input = c(1, 2, 4),
                     cache_write = 0, cache_read = 0, output = 0)
  expect_equal(claude_other_models(rows), c(`claude-haiku-5-5` = 3, mystery = 4))
  expect_equal(claude_quota(rows), 0)
})
```

Also extend the existing `run_summary` test so that it asserts `fable_tokens` and `other_models` in
`summary.tsv`.

- [ ] **Step 2: Run** `filter = 'profile'`. Expected: FAIL (`claude_fable_tokens` not found; family `"other"`).
- [ ] **Step 3: Implement.** `model_family()` tests for `fable` first.
- [ ] **Step 4: Run** `filter = 'profile'`, then the full suite. Expected: PASS; the full suite exits 0.
- [ ] **Step 5: Commit** (only when Carl asks): `relay/R/profile.R`, `analysis/token_split.R`,
      `relay/tests/testthat/test-profile.R`.

### Task 2: Step 0 counter and projection (light)

**Files:**

- Create: `analysis/step0_helpers.R`, `analysis/step0_count.R`, `analysis/tests/test-step0.R`

**Interfaces:**

- Consumes: Task 1's `claude_quota()`, `claude_fable_tokens()`, `claude_other_models()`; `profile.R`'s transcript
  reading, which dedupes by message id (`scan_session()` and its `copied` handling of fork lines).
- Produces:
  - `session_usage(files, from_time = NULL, exclude_ids = character())` returns a data frame with columns
    `session`, `model`, `input`, `cache_write`, `cache_read`, `output` and `id`: one row per assistant message
    (deduplicated by message id), counting only messages at or after `from_time` (POSIXct, UTC) and whose id is
    not in `exclude_ids`. `files` are transcripts, including subagent transcripts.
  - `fork_exclusions(parent_file)` returns the message ids of the planning transcript. A fork copies the parent's
    lines with the same ids, so these are left out of the SDD arm. The script prints the excluded total.
  - `carl_questions(files)` counts the SDD arm's turns that ended waiting for Carl: an assistant turn followed by a
    real user message (not a tool result), and AskUserQuestion calls. This is goal 3's comparison count.
  - `arm_totals(rows, debug = logical())` returns a one-row data frame with `quota`, `quota_nocr`, `fable_tokens`,
    `other_models`, `debug_quota` and `n_messages`. `quota_nocr` leaves cache reads out. `debug`, a flag per row,
    moves those rows' quota to `debug_quota`.
  - `projection(relay_quota, review_cost, stop_cost, n_checkpoints, reviews = c(2, 3), takeover_cost)` returns
    `c(low =, high_min =, high_max =)`:
    `low = relay_quota + (n_checkpoints - 1) * review_cost + stop_cost`;
    `high = low + (n_checkpoints - 1) * (reviews - 1) * review_cost + takeover_cost`.
    Sources: `review_cost` is the median quota of the step-0 relay run's counted review rows. `reviews` is c(2, 3),
    or the step-0 run's own reviews per segment when that is higher. `takeover_cost` is the median quota of the
    counted `sonnet` rows in the trial runs' `runs.tsv` (run ids in `stage2/RESULTS.md`), or `--takeover-cost`.
    `stop_cost` comes from the probe below.
  - `write_sdd_rate(path, rate, rate_nocr, source)` writes `STATE\sdd-rate.tsv` (columns `rate_per_line`,
    `rate_per_line_nocr`, `source`, `written`). Task 19 reads it.
  - `step0_count.R`: a script. It takes the relay run id(s), the planning session id with the time of the "send
    this plan" turn, the SDD fork's session id, `--stop-session <id>` and an optional file of debug labels. It
    prints both arms with and without cache reads, the SDD arm's question count, the relay/SDD ratio beside the
    trial's spread 0.52-2.94, Fable flagged as a lower bound, and the projection range. It writes nothing except
    `sdd-rate.tsv`, and only with `--write-rate`.
  - **Stop-session probe** (spec section 3): Carl opens `claude --model opus` in an empty scratch folder with the
    fixed prompt "Read <a Stage 2 briefing path> and give me the recap and the decision", reads the answer, and
    closes it. Its session id is `--stop-session`.

- [ ] **Step 1: Write failing tests** in `analysis/tests/test-step0.R` (it sources `relay/R/profile.R` and
      `analysis/step0_helpers.R`). Use fixture transcripts written in the test:

```r
expect_equal(nrow(session_usage(f, from_time = t0)), 2L)            # duplicate id once, early line dropped
fork_rows <- session_usage(fork_file, exclude_ids = fork_exclusions(parent_file))
expect_false(any(fork_rows$id %in% parent_ids))                     # the fork's copied lines are not SDD cost
a <- arm_totals(rows, debug = c(FALSE, TRUE))
expect_equal(a$quota + a$debug_quota, claude_quota(rows))
expect_equal(projection(100, 10, 5, 3, takeover_cost = 50), c(low = 125, high_min = 195, high_max = 215))
expect_equal(carl_questions(sdd_file), 2L)                          # one plain question, one AskUserQuestion
```

- [ ] **Step 2: Run** `Rscript -e "testthat::test_file('analysis/tests/test-step0.R')"`. Expected: FAIL.
- [ ] **Step 3: Implement** the helpers and the script. The SDD arm is the fork's transcript minus
      `fork_exclusions()`, plus every subagent transcript under it. The relay arm is the planning session from the send
      turn, plus the `runs.tsv` rows with `counted = yes`, plus the stop and hand-work sessions named on the command line.
- [ ] **Step 4: Run** the test file. Expected: PASS. Run `Rscript analysis/step0_count.R --help`. Expected: usage
      text, exit 0.
- [ ] **Step 5: Commit** (when asked): the three files.

### Task 3: Cache-read weight check (light)

**Files:**

- Modify: `quota_check/run_quota_check.sh`, `quota_check/launch_quota_check.ps1`, `quota_check/PLAN.md` (new section
  "Cache-read weight, 2026-11-17")

**Method (fixed here, as spec section 3 asks):** two Sonnet blocks, back to back, while Carl uses no Claude, each
running until the 5-hour meter is 6 points above the block's start (cap 200 runs):

- **R block** (mostly cache reads): the existing review workload (`Read`/`Glob`/`Grep`, multi-turn).
- **W block** (almost no cache reads): one-turn calls whose prompt starts with a unique ~30k-token prefix each time
  (a fresh random line plus fixed filler), so each call writes the cache and never reads it.

Each block records its four token classes. With `d` the meter change, `C` the cache-read tokens, and `F` the other
three classes combined:

- **Equal weights within `F`:** `d = a·F + b·C` per block. Solve the 2×2 system and report the cache-read weight
  `b/a`, with the range that whole-percent rounding allows (as in the RESULT section).
- **API-price ratios within `F`:** input 1, cache write 1.25, output 5 (relative to input), so
  `F = input + 1.25·cache_write + 5·output`. Report the same weight under this definition.

The two blocks differ in their mix of input, cache-write and output tokens, so the two answers bracket that
assumption; report both. It runs on the night of step 0, with the same stop rules (5-hour meter 70 %, weekly +8
points).

- [ ] **Step 1:** Add a `--cache` mode to `run_quota_check.sh` that runs the R block, then the W block, and prints
      both weights with their ranges and the token classes per block.
- [ ] **Step 2: Verify with a stand-in `claude`** (as on 2026-10-29): a fake that moves a fake meter by
      `F/1e6 + 0.25·C/1e6`. Expected: under equal weights, a printed weight in a range that contains 0.25. Also run
      `bash -n` on the script.
- [ ] **Step 3:** Add the method and the stand-in result to `PLAN.md`. Not run for real here: Carl starts it with
      `launch_quota_check.ps1 -Mode cache` on the step 0 night.
- [ ] **Step 4: Commit** (when asked): the three files.

### Task 4: The checkpoint rule in `sdd-local` (light)

**Files:**

- Modify: `SKILLS\sdd-local\SKILL.md`, section 1 (a new subsection "Checkpoints in a plan for the relay")

**Text to add (exact rules; wording free):**

- When a plan may be sent to the relay, the planner writes `**Checkpoint:** <reason>` inside a `### Task N:`
  section, to mark a review after task N.
- Place one after a task that sets something later tasks depend on (an interface, a data format, a shared helper),
  and after a task that touches a guard, a data boundary or what leaves the machine. Otherwise, about every three
  routine tasks.
- **At most one checkpoint per two tasks.** The last task always ends a segment and needs no line.
- Every task keeps its tests in the plan. A `min_passed` for the brief, if any, is a floor that holds after every task
  from task 2 on.
- Never put the line inside a code block. Task headings are exactly `### Task N: <title>`. Carl never places
  checkpoints.

- [ ] **Step 1:** Add the subsection. Check that the frontmatter is unchanged.
- [ ] **Step 2: Verify** that `~/.claude/skills/sdd-local` is the junction to `SKILLS\sdd-local`:
      `(Get-Item $env:USERPROFILE\.claude\skills\sdd-local).Target` names the repo folder.
- [ ] **Step 3: Commit in `SKILLS`** (when asked): `sdd-local/SKILL.md`.

---

## Phase B: facts (only after Carl's go following step 0)

Record each result in `build1/FACTS.md` (new) as: fact, method, observation, and consequence for the task named.

### Task 5: Facts Claude can check alone (controller, not a subagent)

- [ ] **Fact 3, `claude -p` part** (concurrent calls): start two `claude -p --model haiku` one-turn calls at the
      same moment, 5 times, with `outside_stop_tier()` taken against a scratch run before and after. Record whether
      `~/.claude.json` still parses and which labels moved. **Consequence:** Task 15 (no lock) and Task 16 (filters for
      the relay's own calls).
- [ ] **Fact 4** (Qwen context across rounds): a scratch opencode session; `opencode run --session <id>` twice, the
      second asking for a word only the first held. **Consequence:** Task 13 (one session per segment).
- [ ] **Fact 5** (a transcript by session id): `claude -p --session-id <uuid> --model haiku "say ok"`, then find
      `~/.claude/projects/*/<uuid>.jsonl` and read its usage. **Consequence:** Task 19.
- [ ] **Fact 6** (usage-limit ending): search the CLI's error strings and the docs (a `claude-code-guide` agent,
      Sonnet · medium) and earlier relay logs (`WORK\*\logs\*.jsonl`, Grep for `limit`) for the stream shape of a
      usage-limit ending and any reset time in it. **Consequence:** Task 15's detector. If nothing is found, Task 15
      uses the documented message text and treats an unrecognised ending as a failure, as today.
- [ ] **Fact 7** (uv): in a scratch uv project, set `UV_PROJECT_ENVIRONMENT`, `UV_CACHE_DIR`, `UV_TOOL_DIR`,
      `UV_TOOL_BIN_DIR` and `UV_PYTHON_INSTALL_DIR` to scratch folders, then run `uv sync`, `uv run pytest`,
      `uv tool install ruff` and `uv python install 3.12`. List what was written outside the scratch folders. Then copy
      the project without `.venv` to a second folder and check whether `uv run pytest` there imports the copy or the
      original (editable install). Record where Carl's global Python and uv tool folders are. **Consequence:** Tasks 16
      and 20.

### Task 6: Facts that need Carl (one sitting, about 20 minutes)

The controller writes the checklist `build1/FACTS-carl.md` and a prototype script `build1/proto_tab.R`. Carl runs
them in his own terminal, and the results go into `build1/FACTS.md`.

- [ ] **Fact 1:** open `claude --resume <a recent session id>`, scroll, and close without typing. Compare the
      transcript's usage lines and the `/status` meter before and after.
- [ ] **Fact 2:** `proto_tab.R` starts, through `run_prog("wt", …, cleanup_tree = FALSE)` from a detached Rscript
      (as `launch_detached()` starts the driver), the argv that Task 17 will use. The argv contains no `;` and runs a
      prototype `.ps1` by `-File`. The `.ps1` prints `Get-ChildItem env:CLAUDE*, env:RELAY*`, waits for `c`, then starts
      `claude --session-id <uuid> -n test --model haiku`. Check: the tab opens and stays open after the Rscript ends;
      only `CLAUDE_CODE_GIT_BASH_PATH` remains of the CLAUDE variables, and no `RELAY_*` remains; the session appears in
      worker-viz; a hook still runs (a Read works).
- [ ] **Fact 3, stop-session part:** take `outside_stop_tier()` against a scratch run before the session starts,
      after Fact 8's approval click, and after two `claude -p` calls run while the session is open. Check that
      `~/.claude.json` parses and which labels moved at each point.
- [ ] **Fact 8:** in that tab's folder, run `claude --permission-mode default --settings <file>`, where the file
      holds ask rules for `Write` and `Edit` under `<scratch>\answers\` and for `Bash` commands containing
      `relay.R continue`. Ask it to write `answers\a.md`. Expected: Carl is asked. Record the exact rule syntax that
      worked.
- [ ] **Fact 9:** Carl changes the model with `/model` and the effort with `/effort`, and toggles one setting in
      `/config`. The controller compares the `~/.claude/settings.json` hash after each. Record which actions write it.
      **Consequence:** the list goes into `README.md` (Task 18) as "avoid while runs are active".

---

## Phase C: build 1

### Task 7: Brief fields (light)

**Files:**

- Modify: `relay/R/brief.R` (`BRIEF_REQUIRED_KEYS`, `read_brief()`'s stray-line pattern, `validate_brief()`)
- Modify: `entry/relay-start/SKILL.md`
- Modify: `relay/tests/testthat/helper-brief.R`, `helper-workspace.R` (`toy_run()`), `helper-drive.R`
  (`drive_fixture()` default fields), fixture `fixtures/brief-ok.md`
- Test: `relay/tests/testthat/test-brief-run.R`

**Interfaces:**

- Produces:
  - `BRIEF_REQUIRED_KEYS <- c("id", "repo", "base", "class", "spec", "test_command", "lane", "language",
"frontend")` and `BRIEF_OPTIONAL_KEYS <- c("origin_session", "origin_dir", "min_passed")`. The stray-line pattern
    covers both lists.
  - `validate_brief()` rules:
    - `language` is `r` or `python`.
    - `frontend` is `claude`; `opencode` gives "frontend: opencode is build 2; use claude".
    - `origin_session` matches `^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$` and needs
      `origin_dir`.
    - `origin_dir` is an existing absolute drive or UNC folder, with no `;`, `"`, backtick or `$`.
    - `min_passed` is a whole number ≥ 0.
    - For `language: python`, `pyproject.toml` exists at `base` (`git cat-file -e <base>:pyproject.toml`); else
      "language: python needs a uv project (pyproject.toml at base)".
    - `plan_stage` is an unknown key.

- [ ] **Step 1: Failing tests:** one `test_that` per rule above, each asserting the exact problem line. Also: a
      brief without the optional keys is valid; `plan_stage: no` is reported as not a brief field; `min_passed: 3` after
      the header's blank line is reported as a stray line.
- [ ] **Step 2: Run** `filter = 'brief-run'`. Expected: FAIL.
- [ ] **Step 3: Implement.** The unknown-key message lists the required and optional keys. Update the helpers and the
      fixture to the new fields, so the other test files still build their briefs.
- [ ] **Step 4: Update `relay-start`:**
  - Remove the interview path where Qwen planned (steps 3-4) and `plan_stage`.
  - The brief gets `language`, `frontend: claude`, `origin_session: $CLAUDE_CODE_SESSION_ID` and `origin_dir:` the
    session's current folder (both only when the variable is set), and `min_passed` only when the plan states a
    floor.
  - After `relay start`, show Carl its `plan:` line and any warning (Task 9). A small task without a plan: write a
    short spec and send it as one task.
  - **Install as a junction** (Carl, 2026-11-17). First check that the installed copy's files are identical to the
    repo's (hashes). Then replace `~/.claude/skills/relay-start` with a junction to `ROOT\entry\relay-start`:
    `New-Item -ItemType Junction`. Check that `(Get-Item …).Target` names the repo folder. This changes
    `claude_skills`, so no run may be active at the time.
- [ ] **Step 5: Run** `filter = 'brief-run'`. Expected: PASS.
- [ ] **Step 6: Commit** (when asked).

### Task 8: Plan parser (light)

**Files:**

- Create: `relay/R/plan.R`
- Test: `relay/tests/testthat/test-plan.R`

**Interfaces:**

- Produces:
  - `parse_plan(lines)` returns `list(tasks = data.frame(n, title, from, to, checkpoint, reason), preamble_to,
problems = character())`. - `from` and `to` are the line numbers of each task section: from its heading to the line before the next
    `### Task` heading, or to the end. - `preamble_to` is the line before the first task heading (0 when none). - Lines inside fenced code blocks (` ``` ` or `~~~`, up to 3 leading spaces) are ignored. - A plan with no `### Task N:` heading is one task: `n = 1`, the whole text, `checkpoint = TRUE`. - The last task always has `checkpoint = TRUE`.
  - `PLAN_TASK_LINE <- "^###[ \t]+Task[ \t]+([0-9]+):"` and
    `PLAN_CHECKPOINT_LINE <- "^\\s*\\*\\*Checkpoint:\\*\\*\\s*(.*)$"`.
  - `plan_task_text(lines, parsed, ns)` returns the preamble (lines `1..preamble_to`) followed by the text of tasks
    `ns`, in plan order.
  - `plan_named_files(lines)` returns, from `- Create:`, `- Modify:` and `- Test:` lines outside code blocks, each
    backticked token that has no space or `(` and contains `/` or `\`, or ends in `.<letters or digits>`, with any
    `:<digits>[-<digits>]` suffix removed.
  - Problems, one line each, naming line numbers and never quoting plan text:
    - task numbers that repeat or do not increase ("task numbers must increase: line 120");
    - a checkpoint line before the first task ("a checkpoint line outside a task section: line 12");
    - **a task-like heading the parser does not read**: `^#{1,6}\s*Task\s+[0-9]+` that is not `PLAN_TASK_LINE`
      ("line 40 looks like a task heading but is not '### Task N:'").

- [ ] **Step 1: Failing tests:**

````r
test_that("parse_plan reads tasks and checkpoints", {
  pl <- c("# P", "### Task 1: a", "**Checkpoint:** sets the format", "### Task 2: b", "### Task 3: c")
  p <- parse_plan(pl); t <- p$tasks
  expect_equal(t$n, 1:3); expect_equal(t$checkpoint, c(TRUE, FALSE, TRUE)); expect_equal(t$reason[1], "sets the format")
  expect_equal(p$preamble_to, 1L)
  expect_equal(plan_task_text(pl, p, 3), c("# P", "### Task 3: c"))
})
test_that("parse_plan ignores headings and checkpoints inside code fences", {
  pl <- c("### Task 1: a", "```md", "### Task 9: fake", "**Checkpoint:** fake", "```", "### Task 2: b")
  expect_equal(parse_plan(pl)$tasks$checkpoint, c(FALSE, TRUE))
})
test_that("a plan without task headings is one task", expect_equal(nrow(parse_plan(c("do x", "then y"))$tasks), 1L))
test_that("parse_plan refuses repeated or decreasing task numbers", {
  expect_match(parse_plan(c("### Task 2: a", "### Task 1: b"))$problems, "must increase: line 2")
})
test_that("parse_plan refuses a checkpoint outside a task", {
  expect_match(parse_plan(c("**Checkpoint:** x", "### Task 1: a"))$problems, "outside a task section: line 1")
})
test_that("parse_plan refuses task-like headings it does not read", {
  expect_match(parse_plan(c("## Task 1: a", "## Task 2: b"))$problems[1], "line 1 looks like a task heading")
  expect_match(parse_plan(c("### Task 1: a", "### Task 2 - b"))$problems, "line 2")
})
test_that("plan_named_files reads only paths from the Files block", {
  expect_equal(plan_named_files(c("- Create: `R/a.R`", "- Modify: `R/b.R:10-20` (`run_checks()`, `parse_x`)",
                                  "```", "- Create: `x/y.R`", "```")), c("R/a.R", "R/b.R"))
})
````

- [ ] **Step 2: Run** `filter = 'plan'`. Expected: FAIL.
- [ ] **Step 3: Implement `plan.R`.** Pure functions with no I/O.
- [ ] **Step 4: Run** `filter = 'plan'`. Expected: PASS.
- [ ] **Step 5: Commit** (when asked).

### Task 9: `start` parses the plan; the plan copy is protected (full)

**Files:**

- Modify: `relay/R/run.R` (`STATE_FIELDS`, `STATE_CHARACTER_FIELDS`, `new_run()`, `newest_spec()` callers),
  `relay/R/commands.R` (`cmd_start()`, `cut_round_changes()`), `relay/R/workspace.R` (`refresh_relay_files()`,
  `RELAY_FILES`), `relay/R/driver.R` (`restore_run_state()`), `relay/prompts/preamble.md`, `relay/R/checks.R`
  (`RUN_CONTROL_FIELDS`, `ROUND_WRITTEN_FIELDS`, `run_control_fp()`, `newest_plan_text()`), `relay/R/review.R`
  (`write_packet()` plan and spec reads), `relay/R/briefing.R` (every `newest_spec()` call)
- Modify: `helper-drive.R` (`drive_fixture(plan = <lines>)`: the plan file the brief's `spec:` points at; default a
  3-task plan with a checkpoint after Task 2)
- Test: `relay/tests/testthat/test-brief-run.R`, `test-commands.R` (start only), `test-checks.R`

**Interfaces:**

- Consumes: Task 8's `parse_plan()` and `plan_named_files()`; `base_push_dirs(repo, base)` (`driver.R:631`).
- Produces:
  - `new_run()`:
    - copies the plan (the brief's `spec:` file) to `plan\PLAN-v1.md` only; build 1 writes no `spec\spec-v1.md`;
    - refuses with `parse_plan()`'s problem lines when there are any;
    - writes the new state fields: `tasks`, `checkpoints`, `plan_files = 1`, `plan_sha`, `task_i = 1`,
      `seg_first = 1`, `seg_last` = the index of the first checkpoint, `seg_fixes = 0`, `seg_takeover = FALSE`,
      `seg_review = NULL`, `seg_base = NULL` (set at `gate_ws`), `deviations = character()`, `early_ends = 0`,
      `takeovers = 0`, `rest_to_claude = FALSE`, `denied_files = character()`, `stop_sessions = list()`,
      `waiting_quota_since = NULL`, and `language` from the brief.
  - `run_plan(run_id, st)` returns the lines of `plan\PLAN-v<st$plan_files>.md` after checking that their sha256
    equals `st$plan_sha`. A mismatch or a missing file is an error with the class `relay_untrusted_plan`. The driver
    maps it to a `harness_error` stop with a fixed note and calls `void_run_evidence()`. Every reader of the plan uses
    `run_plan()`: `refresh_relay_files()` (`.relay\PLAN.md`; `.relay\SPEC.md` is no longer written),
    `newest_plan_text()` (the stray check), `write_packet()` and the takeover packet. `newest_numbered(p$plan, …)`
    is no longer used for the plan.
  - `run_control_fp()` adds `plan\` and `spec\` (`tree_fp()`). `plan_files` moves from `ROUND_WRITTEN_FIELDS` to
    `RUN_CONTROL_FIELDS`, which also gains `plan_sha`, `deviations`, `seg_base`, `seg_review` and `stop_sessions`.
  - **Restoring them:** `PUT_BACK_CONTROL_FIELDS <- c("plan_files", "plan_sha", "deviations", "seg_base",
"seg_review", "takeover_from")`. The relay writes these only between rounds, so on a `run_control` detection in the round bracket,
    `restore_run_state()` (`driver.R:299`) also restores them from the step's `pre` state, as it does for run_state
    fields. A file added under `plan\` that has no matching field is left in place but never read, because
    `run_plan()` reads only version `plan_files`. In the cut-round check (`commands.R` `cut_round_changes()`), where
    there is no `pre` state, a `run_control` change allows only `relay handover`: `continue` is refused with a fixed
    message.
  - `STATE_CHARACTER_FIELDS` gains `denied_files` and `deviations`.
  - `newest_spec()` goes. Each of its callers either reads the plan through `run_plan()` or drops the spec part:
    `refresh_relay_files()`, `write_packet()`, `briefing.R:149` (`next_spec_version()` becomes the next plan
    version), `briefing.R:166`, `briefing.R:221-222` and `briefing.R:628-629`. `RELAY_FILES` (`workspace.R:43`) loses
    `SPEC.md` and gains `APPROVED.diff`. `relay/prompts/preamble.md` stops naming `.relay/SPEC.md`.
  - `cmd_start()`: - prints the brief's or the plan's problem lines (relay-made text: line numbers, never plan text) before "no run
    was made"; - on success prints `plan: N tasks, checkpoints after tasks i, j`; - when push_dirs at base are set and `plan_named_files()` names paths outside them, prints `warning: the plan
names K file(s) outside the shared folders (<push_dirs>); a run that must change them cannot finish`. The names
    go to `logs\plan_outside.txt`.

- [ ] **Step 1: Failing tests:**
  - `new_run` state for a 4-task plan with a checkpoint after Task 2: `seg_last == 2`, `checkpoints == c(2, 4)`.
  - A plan with problems makes no run folder.
  - `start prints the plan's problem lines` (`## Task 1:`) and `plan: 4 tasks, checkpoints after tasks 2, 4`.
  - The outside warning gives a count and no file name.
  - `PLAN-v1.md` is identical to the plan, and there is no `spec\` file.
  - **`a planted plan version is never read`**: write `plan\PLAN-v2.md` → `refresh_relay_files()` still copies v1.
  - **`an edited plan copy is untrusted`**: edit `PLAN-v1.md` → `run_plan()` errors with `relay_untrusted_plan`.
  - **`plan_sha changed during a round is put back`**: a round that writes `PLAN-v2.md` and sets `plan_files = 2` and
    a matching `plan_sha` → an `outside` stop, and the state holds `plan_files = 1` and the old sha again.
  - **`plan\ is in run_control`**: a file added under `plan\` changes `run_control_fp()`.
- [ ] **Step 2: Run** `filter = 'brief-run'`, `filter = 'commands'` and `filter = 'checks'`. Expected: the new tests
      FAIL.
- [ ] **Step 3: Implement.** Within the red window, run-driving tests in `test-commands.R` may fail; list them in
      the report.
- [ ] **Step 4: Run** `filter = 'brief-run'`, `filter = 'checks'` and `filter = 'plan'`. Expected: PASS. In
      `filter = 'commands'`, the start tests pass.
- [ ] **Step 5: Commit** (when asked).

### Task 10: Review format: graded tags, takeover line, deviation record (full)

**Files:**

- Modify: `relay/R/review.R` (`REVIEW_VERDICTS`, `REVIEW_FINDING_LINE`, `parse_review()`, `approved_minor_points()`;
  delete `finding_severity()`, `finding_first_line()`, `REVIEW_SEVERITY*`, `REVIEW_NOT_ONLY_MINOR`, the plan-review
  parts of `write_packet()`, `plan_review_points()` and `plan_review_points_note()`)
- Modify: `relay/R/commands.R` (`cmd_take()` reads `verdict`, which is NA for an invalid review)
- Modify (rewrite for segments): `relay/prompts/review_code.md`, `rereview.md`, `rereview_answer.md`,
  `verdict_missing.md`. Delete `relay/prompts/review_plan.md`.
- Test: `relay/tests/testthat/test-review.R`, `helper-drive.R` (`APPROVED`, `NEEDS_FIXES` and `CARL` get graded tags
  and `TAKEOVER: none`)

**Interfaces:**

- Produces: `REVIEW_VERDICTS <- c("approved", "needs_fixes", "needs_carl")` and `REVIEW_EVENTS <-
c(REVIEW_VERDICTS, "takeover")`. `REVIEW_EVENTS` is used wherever code asks "did a review finish" (today
  `%in% REVIEW_VERDICTS`, e.g. clearing `pending_answer`).
- Produces: `parse_review(text)` returns `list(verdict, takeover, tags, minor, deviations, briefing, cause, valid)`:
  - `REVIEW_FINDING_LINE` reads `[defect:<grade>]`, `[carl]` and `[deviation]` as list items (markup as today).
    `[defect]` without a grade, or with an unknown grade, counts as `important`. `tags` = the counts `c(critical,
important, minor, carl, deviation)`.
  - `takeover` is the last `TAKEOVER:` line (`none|sonnet|opus`), read by the verdict line's markup rule.
  - `valid = FALSE` when the verdict or the takeover line is missing or unknown, or when the verdict is `approved`
    and the takeover is not `none`. `verdict` is then NA.
  - Effective verdict: `needs_carl` if stated or if there is any `[carl]`; else `"takeover"` if the takeover is not
    `none`; else `needs_fixes` if stated or if there is any critical or important defect; else `approved`
    (minor-only findings keep a stated `approved`).
  - `minor`: the minor findings' blocks (as today). `deviations`: the text of each `[deviation]` item, one line each.
- Prompts:
  - **`review_code.md`:** the reviewer reviews a segment, the tasks in `PLAN-TASKS.md` with the plan's preamble;
    the diff covers those tasks only; earlier tasks were approved before. It gets the block and tags of spec 6.4.
    `[carl]` only for a method or estimand question, a fact only Carl knows, or a change to the spec. It may name a
    takeover early. Deviations it accepts go in `[deviation]` lines. `DEVIATIONS.md` lists those already accepted;
    it does not flag them again.
  - **`rereview.md`:** the same, for a fix delta.
  - **`verdict_missing.md`:** asks for both block lines.

- [ ] **Step 1: Failing tests** (`test-review.R`; replace the free-text severity tests):

```r
r <- parse_review(c("- [defect:minor] R/a.R:1 rename", "", "VERDICT: approved", "TAKEOVER: none"))
expect_equal(r$verdict, "approved"); expect_length(r$minor, 1)
expect_equal(parse_review(c("- [defect] x", "VERDICT: approved", "TAKEOVER: none"))$verdict, "needs_fixes")
expect_equal(parse_review(c("- [defect:important] x", "VERDICT: needs_fixes", "TAKEOVER: opus"))[c("verdict", "takeover")],
             list(verdict = "takeover", takeover = "opus"))
expect_equal(parse_review(c("- [carl] which?", "VERDICT: needs_fixes", "TAKEOVER: sonnet"))$verdict, "needs_carl")
bad <- parse_review(c("VERDICT: approved", "TAKEOVER: sonnet")); expect_false(bad$valid); expect_true(is.na(bad$verdict))
expect_false(parse_review(c("VERDICT: approved"))$valid)
expect_false(parse_review(c("VERDICT: approved", "TAKEOVER: maybe"))$valid)
expect_equal(parse_review(c("- [deviation] used a helper the plan did not name; fine", "VERDICT: approved",
                            "TAKEOVER: none"))$deviations, "used a helper the plan did not name; fine")
expect_equal(parse_review(c("- [plan] x", "VERDICT: approved", "TAKEOVER: none"))$verdict, "approved")  # [plan] is gone: prose
```

- [ ] **Step 2: Run** `filter = 'review'`. Expected: FAIL.
- [ ] **Step 3: Implement** `parse_review()`, the `cmd_take()` check and the prompts.
- [ ] **Step 4: Run** `filter = 'review'`. Expected: PASS.
- [ ] **Step 5: Commit** (when asked).

### Task 11: The segment state machine (full)

**Files:**

- Modify: `relay/R/driver.R:17-118` (constants, `next_step()`). Delete `driver_plan_revision_cap()`,
  `driver_hours_cap_s()`, `plan_check()`, `step_plan()`, `step_plan_review()`, `step_plan_revise()`,
  `DRIVER_ANSWER_REVISION_NOTE` and `DRIVER_MINOR_HEADING`, and the hours ceiling in `drive_loop()`.
- Modify: `relay/R/commands.R` (`resume_plan()`: remove the `ceiling` stop kind)
- Delete: `relay/prompts/plan.md`, `plan_revise.md`, `implement_revised.md`
- Test: `relay/tests/testthat/test-next-step.R` (rewrite)

**Interfaces:**

- Produces: `next_step(st, ev, model = NULL, under = "round_done", deviations = character())`, pure. The `answer`
  argument goes: an answer review's verdict now flows like any review's.
  - `deviations`: the approving review's `[deviation]` items, appended to `st$deviations` on `approved`.
  - `model`: the review's `takeover` value, for the `takeover` event.
  - `under`: for `outside_stop`, the event the round would have had (`round_done` or `early_end`). The result is
    `stop_state(next_step(st, under), "outside", <its step>)`.
  - `gate_hit`, `harness_error` and `outside_before` behave as today. `quota_wait` keeps the step.
  - Any other step/event pair is an error.
  - Transitions:

| step     | event           | next state                                                                                                                                               |
| -------- | --------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| gate_ws  | pass            | `task`                                                                                                                                                   |
| gate_ws  | refused         | end `refused`                                                                                                                                            |
| task     | round_done      | `task_i < seg_last`: `task`, `task_i + 1`; else `review`                                                                                                 |
| task     | early_end       | `early_ends + 1`, `seg_last = task_i`; then early end 1: `review`; 2: takeover(`sonnet`); 3 or more: takeover(`sonnet`) and then `rest_to_claude = TRUE` |
| review   | approved        | `seg_base = last_review_commit`; `deviations` += the review's; then if `seg_last` is the last index: `done`; else next segment (below)                   |
| review   | needs_fixes     | `seg_takeover`: end `handed_over` (`takeover_failed`); `seg_fixes == 0`: `fix`, `seg_fixes = 1`; else takeover(`sonnet`)                                 |
| review   | denied_minor    | `seg_takeover`: end `handed_over` (`takeover_failed`); else `fix` (`seg_fixes` unchanged)                                                                |
| review   | takeover        | `seg_takeover`: end `handed_over` (`takeover_failed`); else takeover(`model`)                                                                            |
| review   | needs_carl      | stop `carl` at `review`                                                                                                                                  |
| fix      | round_done      | `review`                                                                                                                                                 |
| takeover | round_done      | `review`                                                                                                                                                 |
| takeover | takeover_failed | end `handed_over` (`takeover_failed`)                                                                                                                    |
| done     | pass            | end `done`                                                                                                                                               |

- **Next segment:** `seg_first = seg_last + 1`; `seg_last` = the smallest index ≥ `seg_first` whose task number is
  in `checkpoints`; `seg_fixes = 0`, `seg_takeover = FALSE`, `seg_review = NULL`, `qwen_session = NULL`,
  `denied_files = character()`. Then, if `rest_to_claude`: takeover(`takeover_model`); else `task` with
  `task_i = seg_first`.
- **takeover(m):** if not `rest_to_claude`, `takeovers + 1`, and when that makes 2, `rest_to_claude = TRUE`. Then
  step `takeover`, `seg_takeover = TRUE`, `takeover_model = m`.

- [ ] **Step 1: Rewrite `test-next-step.R`:** one `test_that` per table row, with the exact fields asserted. Also:
  - an early end at the last task of a segment;
  - the third early end: `takeovers == 1` after the first takeover, 2 after this one, and `rest_to_claude == TRUE`;
  - a second takeover sets `rest_to_claude`, and a third does not raise `takeovers`;
  - a `rest_to_claude` approval starts the next segment as a takeover;
  - `outside_stop` with `under = "early_end"` stops at `review` with `seg_last == task_i`;
  - `denied_minor` on a takeover segment hands over;
  - `next_step()` never changes `tasks` or `checkpoints`;
  - an unknown event is an error.
- [ ] **Step 2: Run** `filter = 'next-step'`. Expected: FAIL.
- [ ] **Step 3: Implement `next_step()`.** Remove the plan-stage, ceiling and `has_code` code and fields everywhere.
      Afterwards `grep -n "plan_stage\|plan_revis\|plan_version\|qwen_plan_session\|approved_plan_review\|fix_round\|bonus\|ceiling\|has_code"
relay/R` returns no code lines.
- [ ] **Step 4: Run** `filter = 'next-step'`. Expected: PASS.
- [ ] **Step 5: Commit** (when asked).

### Task 12: Checks: what is new in the segment, `min_passed`, edits outside push_dirs (full)

**Files:**

- Modify: `relay/R/checks.R` (`run_checks()`, `stray_files()`, `fails_for_qwen()`), `relay/R/review.R`
  (`packet_checks_lines()` cuts the new fail as it cuts the stray one)
- Test: `relay/tests/testthat/test-checks.R`

**Interfaces:**

- Produces: `run_checks(run_id, label, qwen, diff_from = "HEAD", seg_from = NULL, min_passed = NULL)`:
  - `diff_from`: the review-repo commit the empty-diff fail is judged against (`git diff --cached --name-only
<diff_from>`). `NULL` means no empty-diff fail. `"HEAD"` (the commit before the round) is today's behaviour,
    kept for fix and takeover rounds, so a takeover that changed only ignored files still fails.
  - `seg_from`: when set, stray files and edits outside push_dirs are judged only on paths new or changed since that
    commit, so a file an earlier review already saw does not fail every later task.
  - `min_passed`: when not `NULL` and the suite ran with `passed < min_passed`, the fail is `sprintf("the test suite
passed %d tests; the brief expects at least %d", passed, min_passed)`.
  - **Outside push_dirs** (state `push_dirs` set): when `outside_push_dirs(st, paths)` (`review.R:219`) is non-empty
    for the changed or new paths in scope, the fail is `paste0(CHECKS_OUTSIDE_LEAD, <names>)`, with
    `CHECKS_OUTSIDE_LEAD <- "files changed outside the shared folders: "`. `fails_for_qwen(fails, stray_count,
outside_count, push_dirs)` replaces it with `sprintf("%d file(s) changed outside the shared folders (%s); undo
those changes (git status in the workspace lists them)", n, <push_dirs joined by ", ">)`. Names go only to
    `logs\<label>.checks.txt` and `logs\outside_push_dirs.txt` (rulings I3 and T9.6: the review gets the count).
  - Returns `list(fails, counts, stray, stray_count, outside_count, report_ok)`.
  - The no-report and timeout fails stay. After the retry they remain a harness stop (Task 13), not an early end.

- [ ] **Step 1: Failing tests:**
  - an unchanged round with `diff_from = NULL` has no empty-diff fail; with `"HEAD"` it has one;
  - `min_passed = 10` with "5 passed, 0 failed" fails with the exact sentence;
  - an edit to `secret/x.R` under `push_dirs = "R"` fails; `fails_for_qwen()` gives the exact sentence; the name is
    in neither the Qwen text nor `CHECKS.md`;
  - a stray file made before `seg_from` does not fail a later check, and a new one does.
- [ ] **Step 2: Run** `filter = 'checks'`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `filter = 'checks'` and `filter = 'review'`. Expected: PASS.
- [ ] **Step 5: Commit** (when asked).

### Task 13: Driver executors: task rounds, segment review, fix (full)

**Files:**

- Modify: `relay/R/driver.R`:
  - `qwen_step()`; `step_implement()` becomes `step_task()`; `step_fix()`, `review_step()`, `step_review()`,
    `report_only_round()`, `round_problem()`, `run_step()`, `drive_loop()` (including its carl-snapshot steps,
    `driver.R:946`), `step_gate_ws()`;
  - `DRIVER_QWEN_KINDS <- c(task = "implement", fix = "fix")`: the Qwen round kind stays `implement`, so
    `qwen_round()`'s kinds (`QWEN_CAPS_MIN`, `qwen.R:10`), its `questions_complete` default (`qwen.R:266`) and the
    `runs.tsv` step values that `packet_report_lines()` reads (`review.R:159`) keep working; only the driver step is
    named `task`;
  - the briefing reasons keyed on step names (`driver.R:773`).
- Modify: `relay/R/qwen.R` (`qwen_round()`: an `implement` round is complete with a report even without a change;
  today `qwen.R:344` requires a change or a question)
- Modify: `relay/R/commands.R` (`cut_round()`: its step list becomes `c("task", "fix", "takeover")`,
  `commands.R:396`)
- Modify: `relay/R/review.R` (`write_packet()` takes the segment; `packet_report_lines()`: REPORT.md is the
  segment's task reports in order; `OUTSIDE_EDIT_SNAPSHOT_PATTERN`, `review.R:235`, gets the new labels)
- Modify: `relay/R/workspace.R` (`refresh_relay_files()` writes `.relay\APPROVED.diff`)
- Modify: `relay/prompts/implement.md` (per task), `fix.md`
- Test: `relay/tests/testthat/test-drive.R` (rewrite the scenarios), `test-qwen.R`

**Interfaces:**

- Consumes: Task 11's `next_step()`, Task 12's `run_checks()`, Task 8's `plan_task_text()`, Task 9's `run_plan()`,
  Task 10's `parse_review()`.
- Produces:
  - `step_task(run_id, st)` runs one Qwen round for task `tasks[task_i]`. The prompt is `implement.md` with
    `TASK = <number>`: do that task of `.relay\PLAN.md` only, and report. At a segment start (`qwen_session` NULL)
    the session is new, and the prompt also names `.relay\APPROVED.diff`. Checks run with
    `run_checks(..., diff_from = NULL, seg_from = st$seg_base, min_passed = if (task_i > 1) <brief min_passed>)`, with
    one free retry as today. **An empty segment** (Carl, 2026-11-17): if, after the segment's last task, nothing
    changed since `seg_base` and the reports exist, the segment goes to review (`round_done`), not to an early end, and
    `CHECKS.md` says "the segment changed no file". The reviewer judges whether verify-only was right. Outcomes:
    - no report or timeout after the retry: `harness_error`, as today;
    - other fails still present after the retry, or a report that asks under `## Questions for review`:
      `early_end`;
    - otherwise `round_done`;
    - an outside-world stop: `outside_stop` with `under` = the outcome above.
  - `refresh_relay_files()` writes `.relay\APPROVED.diff`: the review repo's diff from base to `seg_base`. Qwen sees
    its own earlier work; nothing of it goes to Claude.
  - `step_review()` picks the kind: `code` when `seg_review` is NULL and not `seg_takeover`; `rereview` after a fix;
    `takeover_review` when `seg_takeover`. After the review, `seg_review` = its file. The outcome carries the
    review's `deviations` and `model`.
  - `write_packet(run_id, kind, ...)`: the diff since `seg_base` (the fix delta for `rereview`); `PLAN-TASKS.md`
    with `plan_task_text()` of tasks `seg_first..seg_last` (the packet no longer holds `SPEC.md` or the whole
    `PLAN.md`); `DEVIATIONS.md` from `st$deviations`; the open minor points of the last approval; `CHECKS.md`. The
    early-end reason goes in `CHECKS.md` as relay text: "the segment ended early after task N: its checks still
    failed after the retry", or "…: Qwen asked a question for review". Answer packets keep DIFF, CHECKS and the
    stopped-edit note whenever the segment has a diff (this replaces `has_code`).
- Removed: the per-task empty-diff stop and fail for task rounds. An empty segment goes to its review, as above. Fix
  and takeover rounds keep their empty-diff fail.

- [ ] **Step 1: Rewrite the `test-drive.R` scenarios** with `drive_fixture()` (3-task plan, checkpoint after Task 2):
  - `two segments approved`: oc 3 rounds, claude 2 approving reviews → status `done`; 3 Qwen prompts, each naming
    its task number; the third call (segment 2) has no `--session`.
  - `review sees only its segment`: packet 2's `PLAN-TASKS.md` holds the preamble and Task 3, not Task 1, and the
    packet has no `SPEC.md`.
  - `a verify-only task with no change passes`: task 1's round changes nothing but reports → task 2 runs, no stop.
  - `an empty segment goes to review`: no task of segment 1 changes a file → the review runs, `early_ends` stays 0,
    and `CHECKS.md` says "the segment changed no file".
  - `early end on failing checks`: task 1's checks fail twice → the review runs after task 1, and the next segment
    is task 2 alone.
  - `early end on a question` → the review runs after that task.
  - `fix then approve`: `needs_fixes` → one fix round → `rereview` → approved.
  - `min_passed applies from task 2`: `min_passed: 6` with "5 passed" → task 1 has no fail; task 2 ends early.
  - `a deviation is carried`: review 1 has `[deviation] x` → packet 2's `DEVIATIONS.md` holds `x`.
  - `a planted deviation file is ignored`: a file written in the run folder never reaches `DEVIATIONS.md`.
  - `an outside stop on an early end resumes at the review`.
  - Keep every Stage 2 hardening scenario (gate stops, outside stops, answers, clone changes, `relay stop` during a
    task round followed by the cut-round check), adapted to the new steps.
  - This task already makes `drive_loop()` pass `out$model`, `out$under` and `out$deviations` to `next_step()`;
    Task 14 adds the takeover executor that uses `model`.
- [ ] **Step 2: Run** `filter = 'drive'`. Expected: FAIL.
- [ ] **Step 3: Implement.** The round bracket (outside fingerprints, `guarded_round()`, `restore_run_state()`) is
      unchanged around every Qwen round.
- [ ] **Step 4: Run** `filter = 'drive'`, `filter = 'qwen'` and `filter = 'review'`. Expected: PASS, except the
      takeover scenarios (Task 14).
- [ ] **Step 5: Commit** (when asked).

### Task 14: Takeover by model, rest to Claude, refused minor-only approval (full)

**Files:**

- Modify: `relay/R/driver.R` (`step_sonnet()` becomes `step_takeover()`; `step_review_after_sonnet()` goes;
  `CLONE_CHANGED_NOTE`)
- Modify: `relay/R/claude.R`: role `"sonnet"` becomes `"takeover"` with a `model` argument; add
  `guard_denied_paths()`; `sonnet_allowed()` becomes `takeover_allowed(ws, language)`, R only here, Python in
  Task 20.
- Modify: `relay/R/checks.R` (`own_call_label()` pattern `^takeover-[0-9]+$`), `relay/R/profile.R` (count roles
  `review` and `takeover`, and `sonnet` for old runs: `profile.R:299` and every other role filter)
- Modify: `relay/prompts/takeover.md` (finish the segment's tasks in `PLAN-TASKS.md`)
- Modify: `relay/tests/fakes/fake_claude.R` (`guard <path>` sets the blocked path)
- Test: `test-drive.R`, `test-claude.R`, `test-checks.R`, `test-profile.R`

**Interfaces:**

- Produces:
  - `claude_call(run_id, label, role, prompt, wd, resume = NULL, packet_sha = NULL, clone_head = NULL, model = NULL,
round_before = NULL)`. Role `takeover` requires `model %in% c("sonnet", "opus")`, and `--model <model>
--effort high` is passed. The `runs.tsv` role is `takeover`. `round_before` is used in Task 16.
  - `step_takeover(run_id, st)`: as `step_sonnet()`, with label `takeover-<n>`, the model `st$takeover_model`, and
    packet kind `takeover`: the diff since `seg_base`, `PLAN-TASKS.md`, `DEVIATIONS.md`, `CHECKS.md`, and
    `seg_review` when the segment has one (a second early end or rest-to-Claude has none). Checks use
    `diff_from = "HEAD"`.
  - `guard_denied_paths(stream_file, review_dir)` returns the paths (relative, `/`) named by the egress guard's
    `BLOCKED` records in the stream. Hook failures and `--disallowedTools` denials do not count.
  - In `review_step()`: a review that `parse_review()` gives as `approved` with minor findings only, where a denied
    path equals, or is a folder holding, a path the packet's DIFF shows, gives the event `denied_minor`, and those
    paths are added to `denied_files`. If such a path is already in `denied_files`, the event is `harness_error`
    with the note "The reviewer was refused a read of a changed file twice in this segment, so the relay could not
    get an approval it can trust. `relay status` names the file; open it in your own terminal." The briefing gives
    the count only.
  - `review_step()` returns `step_out("takeover", model = <parse_review()$takeover>, deviations = …)`, and
    `drive_loop()` passes `out$model`, `out$under` and `out$deviations` to `next_step()`.
- Removed: every `sonnet` role, label and step name in the code (`grep -n sonnet relay/R` returns only the profile's
  old-run role and the model name list). Old `runs.tsv` files keep their `sonnet` rows, and the profile counts them.

- [ ] **Step 1: Failing tests:**
  - `review names opus`: the `takeover-1` call's argv has `--model opus`; an approving `takeover_review` → the next
    segment starts with a Qwen round.
  - `second review without approval → sonnet takeover`; `takeover not approved → handed_over`.
  - `second takeover hands the rest to Claude`: a 3-segment plan whose segments 1 and 2 need takeovers → segment 3
    starts as a takeover without a Qwen call; status `done`; the summary records `rest_to_claude`.
  - `denied minor-only approval`: fake `guard R/f.R` with R/f.R in the diff plus a minor-only approval → `fix`; the
    same path denied again → harness stop, and the briefing holds no path. A denied path outside the diff →
    approved. A denied folder `R/` holding R/f.R → `fix`.
  - `own_call_label("takeover-2")` is `"takeover-2"`; `own_call_label("sonnet-2")` is NULL.
- [ ] **Step 2: Run** the four filters. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the four filters, then **the full suite. Expected: exit 0** (the red window closes here).
- [ ] **Step 5: Commit** (when asked).

### Task 15: No Claude lock; waiting out usage limits (full)

**Files:**

- Modify: `relay/R/claude.R`:
  - delete `with_claude_lock()`, `claude_lock_dir()`, `write_lock_owner()`, `read_lock_owner()`,
    `lock_stale_token()`, `take_stale_lock()` and the lock constants;
  - keep `pid_alive()`, `self_created()` and `process_create_time()`, which `commands.R` and `driver.R` use;
  - keep the pre-call checks in `claude_call()`, in the same order, now without the lock;
  - add the usage-limit handling.
- Modify: `relay/R/driver.R` (`step_takeover()` handles `quota_wait`), `relay/R/commands.R` (`status_line()`)
- Modify: `relay/tests/fakes/fake_claude.R` (a `limit` command emitting Fact 6's shape)
- Test: `test-claude.R` (remove the lock tests), `test-drive.R`, `helper-claude.R`

**Interfaces:**

- Consumes: Fact 6 (the usage-limit shape) and Fact 3 (concurrent calls are safe).
- Produces:
  - `usage_limit_info(stream_file, err_file)` returns `NULL`, or `list(reset = <POSIXct or NA>)` when the call
    ended on a Claude usage limit. The patterns from Fact 6 are held in `CLAUDE_LIMIT_PATTERNS`.
  - `quota_wait(run_id, reset)` sets `waiting_quota_since`, calls `quota_wait_ping(reset)`, sleeps until
    `reset + 120 s` (1800 s when `reset` is NA; `test_override("RELAY_QUOTA_WAIT_S", …)`), then clears
    `waiting_quota_since`.
  - **Role `review`:** on a usage limit, `claude_call()` calls `quota_wait()` and repeats the call with the same label
    and `attempt + 1` (the `runs.tsv` `attempt` column). The pre-call checks run again. The failed attempt's row has
    outcome `usage_limit`. It is never a harness stop.
  - **Role `takeover`:** on a usage limit, `claude_call()` returns `list(ok = FALSE, usage_limit = info, …)`.
    `step_takeover()` closes its round bracket (the outside-world comparison, as for any end of the round), calls
    `quota_wait()`, and returns `quota_wait`. `next_step()` keeps the step, so the takeover runs again from the top:
    a new snapshot of the clone (its own partial edits, as `before-<label>`), new gates, a new label.
    - The first attempt's starting point is kept: state field `takeover_from` (a review-repo commit, run_control,
      set when a takeover step first starts and cleared when it ends).
    - The repeated attempt judges "no change" against `takeover_from`, both in its fingerprint comparison and in
      `run_checks(diff_from = takeover_from)`. A takeover that had finished its edits when the limit hit is not
      counted as failed.
  - `quota_wait_ping(reset)`: `STATE\quota-wait.json` holds `{reset, pinged_at}`, written atomically. It pings
    `relay: Claude usage limit; runs wait until <reset or "it resets">` when the file is absent, when its `reset`
    differs, or when `pinged_at` is more than 5 h ago.
  - `status_line()` shows the state `waiting_quota` while `waiting_quota_since` is set.

- [ ] **Step 1: Failing tests:**
  - `usage limit pings once across runs`: two fixtures share `RELAY_STATE`; `quota_wait_ping()` called for both with
    one `reset` → one toast. This is a unit test: no two live drivers.
  - `a review usage limit is retried, not a stop`: claude scenario `limit` then `ok:approved` → `done`, with 2
    `runs.tsv` rows for the review, attempts 1 and 2.
  - `usage limit in a takeover repeats the step`: `limit` on `takeover-1` → a `quota_wait` event, then `takeover-2`
    runs after a new snapshot; the run ends `done`.
  - `a takeover that finished before the limit is not failed`: `takeover-1` edits a file and then hits `limit`;
    `takeover-2` changes nothing → `takeover_review` runs (no `takeover_failed`).
  - The ping record expires after 5 h (injected time).
  - `status_line()` shows `waiting_quota`.
- [ ] **Step 2: Run** `filter = 'claude'` and `filter = 'drive'`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** both filters and the full suite. Expected: PASS, exit 0.
- [ ] **Step 5: Commit** (when asked).

### Task 16: Outside world: the daily items stop only during rounds, plugins narrowed, Python warnings (full)

**Files:**

- Modify: `relay/R/checks.R` (`chain_changes()`, `plugins_tree_keep()`, `outside_fingerprints()`),
  `relay/R/driver.R` (`chain_moved()`, `outside_after()`), `relay/R/claude.R` (`claude_call()`'s chain check),
  `relay/R/commands.R` (`driver_ended_changes()`, `commands.R:525`)
- Test: `test-checks.R`, `test-drive.R`, `test-claude.R`

**Interfaces:**

- Produces:
  - `OUTSIDE_DAILY <- c("claude_md", "claude_skills", "claude_agents", "claude_commands")`: what Carl edits in daily
    work (decision 3).
  - `chain_changes(run_id, fresh_stop)` returns `list(stop = <changed labels not in OUTSIDE_DAILY>, warn = <changed
OUTSIDE_DAILY labels>)`. Every caller handles both parts: - **between rounds** (`chain_moved()` before a Qwen round or a takeover; `claude_call()` for a review;
    `driver_ended_changes()`): `stop` non-empty → stop, as today. `warn` non-empty → a warning line in
    `outside_warnings` (shown to the next review and in briefings), the chain record re-based on the fresh values,
    and the call or round goes ahead. - **inside a takeover round** (`claude_call(role = "takeover", round_before = <the round's before-record>)`): any
    stop-tier label, daily items included, that differs from `round_before` means no call is made and the step
    returns `outside_before`, as today.
  - The round bracket (`outside_after()`: before against after a Qwen or takeover round) stops on every stop-tier
    label, daily items included, as today.
  - **Plugins (decision 9):** today `claude_plugins` warns on any change outside Claude Code's bookkeeping. Narrow
    `plugins_tree_keep()` to files under `plugins/cache/<marketplace>/<plugin>/<version>/` whose version folder
    existed in the round's before-record (kept as `fingerprints$plugin_versions`, a character vector written with the
    before-record; `plugins_tree_keep(rel, versions)` takes it). A new version folder (an update) is not counted; an
    edit inside an
    installed version warns.
  - Labels that Fact 3 showed the relay's own calls or a stop session move: filter those specific files in the
    label's keep function, each with a comment citing `build1/FACTS.md`. If Fact 3 found none, this item is a no-op.
  - Python (state `language` = `python`): a warn-tier label `python_dist_info` = `tree_fp()` over the
    `*.dist-info/METADATA` files under `RELAY_PY_DIRS` (`;`-separated; default: the folders Fact 7 recorded).
  - **Vouches for other work do not stop a run (Carl, 2026-11-25; added after approval).** Today any change to the guard's
    allow list (`STATE\guard\oc_data_guard_allow.tsv`, rows `sha256 path added`, appended by `/vouch`) stops every
    active run, so Carl cannot vouch for one task while another runs. `allow_list_change(before, after, run_id)`
    classifies a change of `allow_list` as `benign` or `stop`:
    - `benign` only when all hold: the file only grew (its old bytes are an unchanged prefix of the new; the
      before-record keeps the file's bytes or their size and sha as `fingerprints$allow_list_prefix`); every added row
      parses as `sha256 \t path \t added`; every added path, normalised, lies outside the run's folder
      (`WORK\<run id>`, which holds `ws\`, `chk\` and the review repo) and outside the brief's `repo`; and no added
      sha256 equals the sha256 (`file_sha256()`) of a file now in the run's workspace (`ws\`), since the gate and the
      data guard match vouches by sha only, so a vouch for an outside file would also clear an identical copy inside.
    - Anything else is `stop`: a removed, edited or reordered row, an unparsable row, a path inside the run's folder
      or repo, or a matching sha.
    - Every caller treats a `benign` `allow_list` change as a warning (a line in `outside_warnings` naming the count of
      added rows, never the paths, and the record re-based on the fresh value), both between rounds and in the round
      bracket, so a vouch made during a Qwen round or a takeover call does not stop the run. A `stop` change stops as
      today. Paths of added rows go only to `logs\outside_allow.txt` (Carl's terminal), never to a Claude prompt or a
      packet.

- [ ] **Step 1: Failing tests:**
  - `a skill edited between rounds warns and the call goes ahead`: change a file in the fake `claude/skills` after
    round 1 → the next round runs; `outside_warnings` names `claude_skills`; the chain is re-based.
  - `a skill edited during a Qwen round stops the run` (plant it inside the round, as `plant_in_first_fix()` does).
  - `a skill edited during a takeover call stops it` (plant it between the round's before-record and the call).
  - `settings.json edited between rounds stops`: `claude_settings` is not daily.
  - `a plugin update during a round does not warn; an edit inside an installed version does`. This test fails before
    the change.
  - `a vouch for an outside file during a Qwen round warns, and the run goes on`: append a row for a file outside the
    run's folder and repo, inside the round → the next step runs; `outside_warnings` holds the count, not the path.
    The same between rounds.
  - `allow_list_change stops on`: a row for a path inside `ws\`; a row for a path inside the brief's repo; a row
    whose sha equals a file in `ws\`; a removed row; an edited row; an unparsable row. Each → `stop`.
- [ ] **Step 2: Run** `filter = 'checks'`, `filter = 'drive'` and `filter = 'claude'`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the three filters and the full suite. Expected: PASS, exit 0.
- [ ] **Step 5: Commit** (when asked).

### Task 17: Stop tabs, ping batching, `continue` with several runs (full)

> **Re-scoped 2026-11-29 by Carl (not yet rewritten; see `NOTES-phase-c.md`, section 3, "supervised series").** A
> token-free monitor starts a fresh headless Claude session per event (stop or done run) with a supervisor document
> and the series ledger; allow rules replace ask rules within the split Carl approved; add a one-line stop summary
> and a who-answered field in the answer file; a context budget of about 40k per event session (the token saving over
> a long controller depends on it: `analysis/night_count.R`, results in the notes). Rewrite this task (Opus plan, Fable review, one fix round) before its
> brief is written; the text below is the original design.

**Files:**

- Create: `relay/R/stoptab.R`, `relay/stoptab/stop_tab.ps1` (ASCII), `relay/prompts/stop_session.md`,
  `relay/tests/fakes/fake_wt.R`, `relay/tests/testthat/test-stoptab.R`
- Modify: `relay/R/programs.R` (`relay_program("wt")`, found on PATH), `relay/R/briefing.R` (`ping(run_id, kind,
briefing = NULL)` calls `stop_batch()` and `open_stop_tab()`), `relay/R/commands.R` (`parse_command_args()`,
  `cmd_continue()` for several ids and the dead-driver sweep, `cut_round_stop()`'s message), `relay/R/driver.R` (`conclude()` calls
  `prepare_stop_session()` before the briefing), `relay.R` (usage text), `relay/tests/testthat/setup.R` (a global
  fake for `wt`)

**Interfaces:**

- Consumes: Fact 2 (the tab, its environment, `cleanup_tree = FALSE`) and Fact 8 (the ask-rule syntax).
- Produces:
  - `stop_folder(run_id, n)` creates `STATE\stop-sessions\<run id>-<n>\`. It errors if that folder or any parent up
    to the drive root holds `CLAUDE.md` or `.claude`.
  - `stop_settings(run_id, folder)` writes `<folder>\settings.json` with ask rules (Fact 8 syntax) for writes to the
    run's `answers\` and for `relay.R continue`, `relay.R take` and `relay.R handover`. It returns the file's sha256.
  - `stop_tab_argv(run_id, kind, briefing, folder, session, settings, settings_sha, claude = TRUE)` returns the
    `wt.exe` argument vector: `-w 0 new-tab --title "relay <run id>" powershell.exe -NoProfile -ExecutionPolicy
Bypass -File <ROOT>\relay\stoptab\stop_tab.ps1 -RunId <id> -Briefing <path> -Folder <dir> -SessionId <uuid>
-Settings <file> -SettingsSha <sha> -PromptFile <ROOT>\relay\prompts\stop_session.md [-NoClaude]`. It errors when
    any argument contains `;`.
  - The tab's environment is Carl's own (`TEMP`, `TMP`, `R_LIBS` not the run's), with `CLAUDECODE`, `CLAUDE_PID`,
    every `CLAUDE_CODE_*` except `CLAUDE_CODE_GIT_BASH_PATH`, and every `RELAY_*` removed, so `relay stop` never
    sweeps a stop session. `run_prog(..., cleanup_tree = FALSE)`.
  - `open_stop_tab(run_id, kind, briefing)` takes the folder, the settings and a session UUID (`uuid_v4()`, from
    `sample()`, for uniqueness only) from `prepare_stop_session()` (below), which makes them and records
    `list(session, n, kind)` in `stop_sessions`, and runs `wt`. It passes
    `claude = FALSE` for the kinds `gate`, `refused` and `outside`, and for a `harness` stop whose outcome carries
    outside-world names. A failure is logged and never blocks the ping.
  - `stop_batch(run_id, cause)`: `STATE\stop-batch.json` holds `{cause, first_at, run_ids}`. The same cause within
    60 s → the run joins and the function returns `"joined"` (no ping, no tab); otherwise a new batch and `"new"`.
    Only the kind `outside` batches.
  - `stop_tab.ps1`: - Prints the briefing's decision block (from the top to the first `## ` heading), the reopen line and, for done,
    the `relay take` command. - For an `outside` stop, it also lists the run ids in `stop-batch.json` when the cause matches, refreshed on each
    Enter. - It loops on `Read-Host` until the input is exactly `c` (a bare Enter does nothing). With `-NoClaude`, `c` is
    not offered. - On `c` it checks the folder again (no `CLAUDE.md` or `.claude` up to the root) and compares the settings
    file's sha with `-SettingsSha`. On a mismatch it prints a fixed refusal and starts nothing. - It removes the variables listed above and runs, in `-Folder`: `claude --session-id <uuid> -n <run id> --model
opus --permission-mode default --settings <file> "Follow <PromptFile> for run <run id>; the briefing is
<Briefing>."` (one line, both paths shape-checked).
  - `stop_session.md` tells the session to:
    - read the briefing and the gated record files it names;
    - write Carl a recap: decision first, in plain language a reader who last saw the task days ago can follow, no
      internal labels, options each with a concrete example and the cost if wrong, the reviewer's recommendation
      marked, length set by the content;
    - write an answer or run `relay` commands only with Carl's click;
    - write a changed plan only as the next plan version the briefing names.
  - `relay continue <id> [<id> ...]` handles each id in turn; `--note` is accepted only with one id.
  - **Smoother stops (Carl, 2026-11-26; added after approval).** Seen at the Task 8 pilot: after a crash the first
    `continue` took about 10 minutes, then printed only a briefing path, and the stop offered no Claude session.
    - _Crash stops keep `-NoClaude` (Fable review 2026-11-26)._ A proposed exception (offer Claude when an `outside`
      stop names only `driver_ended`) was dropped: the cut round's before-record is `state$fingerprints` in
      `state.json`, which Qwen's shell can write, and only its labels are validated (`cut_round_compare()`), so Qwen
      can edit a Claude setting, write the matching md5 into the record and kill the driver to get exactly
      `driver_ended`. A crash stop is the weakest evidence, not the strongest.
    - _The briefing opens by itself, on stops that offer Claude._ For those stops only (not `gate`, `refused`,
      `outside`, nor a `harness` stop with outside-world names: opening runs the user's `.md` handler, which no
      fingerprint covers), `stop_tab.ps1` opens the briefing in Carl's default `.md` app (`Invoke-Item -LiteralPath`)
      before it prints the decision block. It first checks the exact name `shown_briefing()` accepts (commands.R:
      `briefings\NN-<kind>.md` of this run) and that neither the file nor `briefings\` is a reparse point. A failure
      prints one fixed line and the tab goes on. Under `-TestProbe` it writes `open <path>` to the probe instead.
    - _One copy-paste line to reopen the stop tab._ `prepare_stop_session(run_id, kind)` (the folder, settings and
      session UUID of `open_stop_tab()`, recorded in `stop_sessions`) runs in `conclude()` before the briefing is written, so the
      briefing can carry the line (Task 18); `open_stop_tab()` then uses that record. `stop_tab_line(argv)` renders
      `stop_tab_argv()` as one PowerShell line, `& wt.exe <ps_arg() of each element>`, with trailing backslashes
      stripped from path arguments (PowerShell 5.1 native quoting), that opens the same tab again.
      `cut_round_stop()`'s message prints it after the briefing path: `Open the stop tab again: <line>`. On `c`,
      `stop_tab.ps1` uses `-SessionId` only when no `~/.claude/projects/*/<id>.jsonl` exists; otherwise (a reopened
      tab, or a planted transcript) it mints a fresh id (`[guid]::NewGuid()`, refused if a transcript with it exists
      too) and starts `claude --session-id <new id>` with every other flag of the fixed line. It never uses
      `--resume`, so a reopened tab cannot resume a history something else wrote. A bare
      `cd <ROOT>; claude` line is not offered: it would skip the stop folder and its ask rules.
  - **What a stop session loads (Carl, 2026-11-26; from the same Fable review; added after approval).** Four gaps in
    every stop tab that offers Claude:
    - _MCP servers._ The `claude` line in `stop_tab.ps1` (both branches) adds `--strict-mcp-config`, as relay calls
      do (`claude.R:524`): MCP servers in `~/.claude.json` are not fingerprinted, only its allow rules
      (`checks.R:590-592`).
    - _Shell and R profiles._ `bashrc`, `bash_profile`, `r_profile`, `r_environ` and `ps_profile` are warn tier
      (`checks.R:632-636`), but a stop session's Bash and `Rscript relay.R` calls load them. `open_stop_tab()` passes
      `claude = FALSE` when the run's `outside_warnings` name any warn-tier label other than `src_status` and
      `oc_temp`, and the tab prints which. Limit: `outside_warnings` is in `state.json`, which Qwen's shell can
      write, so this catches accidents and careless changes, not a deliberate forgery (the same limit as the
      crash-stop bullet above).
    - _Project files and memory._ `stop_folder()` also refuses `CLAUDE.local.md` and `.mcp.json` in the folder and
      its parents (with `CLAUDE.md` and `.claude`; `~/.claude` stays exempt, NOTES.md 2026-11-25), and refuses a
      stop folder whose `~/.claude/projects/<its slug>\` already exists (a planted `memory\MEMORY.md` would load).
    - _Environment._ Besides the variables listed above, the tab removes `NODE_OPTIONS`, `CLAUDE_CONFIG_DIR` and
      `ANTHROPIC_BASE_URL` (all settable in HKCU, which no fingerprint covers) and prints one line naming any it
      removed.
    - _Leftover processes after a dead driver._ `cmd_continue()` and `relay stop`, for a run still `running` whose
      driver is dead, sweep the run's marked processes (`run_marked_processes()`, `commands.R:698`, as
      `kill_driver_tree()` does for a live driver) before the outside-world comparison, so a surviving Qwen child
      cannot change anything after the check. A machine restart leaves none; a killed driver can.

- [ ] **Step 1: Failing tests** (`test-stoptab.R`):
  - `stop tab argv quotes spaces and refuses semicolons`: a briefing path with spaces is one argument; a folder with
    `;` errors; the ping still runs (the fake toast is called).
  - `stop folder refuses a planted CLAUDE.md` (in the folder, and in a parent).
  - `gate, refused and outside stops start no Claude`: the argv holds `-NoClaude`.
  - `stop batch joins within 60 s only`: 3 runs, `outside`, at t, t+30 s and t+90 s (time injected) → `new`,
    `joined`, `new`; 2 toasts; 2 `wt` calls.
  - `the tab keeps only CLAUDE_CODE_GIT_BASH_PATH`: the fake `wt` probe shows the other `CLAUDE_CODE_*`,
    `CLAUDECODE`, `CLAUDE_PID` and `RELAY_*` unset, and `CLAUDE_CODE_GIT_BASH_PATH` set. The fake learns its scenario
    path from its argv instead: under `RELAY_TEST=1`, `stop_tab_argv()` appends `-TestProbe <file>` when
    `RELAY_FAKE_WT_SCENARIO` is set in the driver's own environment; the variable is read there, not in the tab.
  - `continue takes several run ids` and `--note with several ids is refused`.
  - `a crash stop starts no Claude`: a dead driver at a Qwen step with nothing else changed → the argv holds
    `-NoClaude`; so does one whose `state$fingerprints` was rewritten to match a changed `claude_settings`.
  - `the stop tab opens the briefing only where Claude is offered`: for a `carl` stop the fake `wt` probe records
    `open <briefing path>`; for an `outside` stop it records none; a name `shown_briefing()` rejects, or a junctioned
    `briefings\`, is not opened and the tab still prints the decision block.
  - `continue prints the reopen line`: after a dead driver, `continue`'s message holds `Open the stop tab again: `
    and a line that parses as PowerShell (`[ScriptBlock]::Create`); a briefing path with spaces stays one argument;
    a folder ending in `\` does not swallow the next argument.
  - `a reopened stop tab starts a fresh session`: without a transcript the probe shows `--session-id <recorded
id>`; with a planted `<recorded id>.jsonl` it shows `--session-id` with a new id, and never `--resume`.
  - `the stop session gets --strict-mcp-config`: the probe's `claude` line holds it on both branches.
  - `a profile warning starts no Claude`: a `carl` stop with an `outside_warnings` line naming `bashrc` (and one
    naming `r_environ`) → `-NoClaude`; one naming only `src_status` or `oc_temp` → Claude offered.
  - `stop folder refuses CLAUDE.local.md, .mcp.json and an existing project folder` (each planted in turn).
  - `the tab removes NODE_OPTIONS, CLAUDE_CONFIG_DIR and ANTHROPIC_BASE_URL`: set in the driver's environment, unset
    in the probe, and the tab's output names them.
  - `continue sweeps a dead driver's leftover processes first`: a marked fake child still alive after the driver
    died is ended before the comparison runs (the fake child's planted change after that point is not reached).
  - `stop_tab.ps1 parses`: `powershell -NoProfile -Command "[ScriptBlock]::Create((Get-Content -Raw <file>)) | Out-Null"`
    exits 0.
- [ ] **Step 2: Run** `filter = 'stoptab'`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `filter = 'stoptab'`, `filter = 'commands'`, then the full suite. Expected: PASS, exit 0.
- [ ] **Step 5: Live check with Carl:** stop a scratch run by hand. The tab opens and stays open; `c` starts Claude;
      a write to `answers\` asks Carl; a settings file edited after the tab opened is refused. The briefing opens in
      Carl's default `.md` app. Kill a scratch run's driver: the first `continue` prints the reopen line, the tab opens
      without `c` and without opening the briefing, and pasting the line after closing the tab reopens it. Record the
      result in `build1/FACTS.md`.
- [ ] **Step 6: Commit** (when asked).

### Task 18: Briefings (light)

**Files:**

- Modify: `relay/R/briefing.R` (`briefing_body()`, `write_briefing()`, `continue_block()`, the carl briefing's plan
  version line), `README.md` (Fact 9's list under "While runs are active")
- Test: `test-briefing.R`

**Interfaces:**

- Produces:
  - Every briefing's first line: `Reopen the planning session: cd <ps_arg(origin_dir)>; claude --resume
<origin_session>`, both read from the run's `brief.md` (covered by `brief_sha`). When there is no
    `origin_session`: `No planning session recorded.` Nothing is read from transcripts.
  - Every briefing's second line (Carl, 2026-11-26; added after approval): `Open the stop tab again: <line>`, the
    line `stop_tab_line()` (Task 17) builds from the stop session `prepare_stop_session()` recorded for this stop or
    done, one copy-paste. When no stop session could be prepared: `No stop tab prepared (see logs/driver.log).`
  - Body order: - the decision (what Carl must decide, or "nothing: the run is done"); - the facts the runner writes: what was asked, segments done n of m, each review's verdict, tests, takeovers,
    early ends, unreviewed files outside push_dirs (a count); - paths to gate-scanned record files only (packets, reviews, approved diffs), by today's `packet_gated_ok()` and
    `named_review_file()` rules; - the cost line `Claude quota so far: <x>M Sonnet-equivalent (<y>M without cache reads); SDD estimate for this
plan: <z>M (estimate)`, or `SDD estimate: no rate yet`.
  - A done briefing after `rest_to_claude` says: "Claude finished the rest of the plan after a second takeover."
  - A carl briefing names the next plan version path (`plan\PLAN-v<plan_files + 1>.md`) for a changed plan.

- [ ] **Step 1: Failing tests:**
  - the first line, with and without `origin_session`;
  - the second line parses as PowerShell and names the recorded stop session's UUID; without a prepared stop
    session it is the fixed fallback line;
  - the done briefing's cost line, with a rate and without one;
  - no path of an ungated file (`logs\*.report.md`, test output) appears;
  - a carl briefing names `PLAN-v2.md`.
- [ ] **Step 2: Run** `filter = 'briefing'`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `filter = 'briefing'`. Expected: PASS.
- [ ] **Step 5: Commit** (when asked).

### Task 19: Measurement, status and records (light)

**Files:**

- Create: `relay/R/record.R`, `relay/tests/testthat/test-record.R`
- Modify: `relay/R/profile.R` (`run_summary()` adds the stop sessions; `discussion_sessions()` leaves the recorded
  stop sessions out), `relay/R/commands.R` (`status_line()`, `cmd_take()`, `cmd_handover()`), `relay/R/run.R`
  (`write_state()` writes the status file), `relay/R/driver.R` (`conclude()` writes the delegation row)

**Interfaces:**

- Consumes: Fact 5; `STATE\sdd-rate.tsv` from Task 2.
- Produces:
  - `stop_session_rows(run_id, projects_dir)` returns one row per recorded stop session (role `stop_session`), with
    the token totals read from its transcript (Fact 5).
  - `refresh_stop_rows(run_id)` rewrites `<run>\stop_sessions.tsv` (its own file; `runs.tsv` is never rewritten),
    atomically. It is called by `run_summary()`, `cmd_status()` and `cmd_take()`. The latest numbers win, so the
    runner never needs to know when a session ended.
  - `run_quota(run_id)` = `claude_quota()` over the counted `runs.tsv` rows plus `stop_sessions.tsv`, with and
    without cache reads.
  - `status_line(run_id)` keeps today's information (the driver's state, including DEAD, and the pending briefing's
    path) and adds: segment `k of m`, `waiting since <time>`, `quota <x>M (SDD estimate <z>M)`, and the state
    `waiting_quota`. With `denied_files` set it adds `denied: <paths>` (Carl's terminal only).
  - `write_status_file(run_id, st)`, called from `write_state()` so that every change is caught (`continue`, `stop`,
    `waiting_quota`), writes `STATE\status\<run id>.json` = `{run_id, state, waiting_since}` atomically, and nothing
    else. The relay never reads it back.
  - `write_delegation_row(run_id)` appends one row to `STATE\delegation-record.tsv` (one `cat(append = TRUE)` of a
    single line; no rewrite, so two drivers ending together lose nothing). Readers keep the last row per run id. It is
    called from `conclude()` at every end (done, handed over, refused) and again at `take` and `handover`. Columns:
    `run_id finished status language tasks files changed_lines reviews takeovers early_ends stops rest_to_claude
relay_quota relay_quota_nocr sdd_estimate sdd_estimate_nocr difference estimate_basis hand_work`. - `sdd_estimate` = `rate_per_line × changed_lines` from `sdd-rate.tsv`, or `NA` with `estimate_basis = "no rate
yet"`. - `hand_work` is `NA`: Claude hand work after a handover is not measured. - No task text and no path.

- [ ] **Step 1: Failing tests:**
  - stop-session rows from a fixture transcript;
  - `stop_sessions.tsv` rewritten, not duplicated, on a second refresh, with `runs.tsv` untouched;
  - a stop session is not also counted as a discussion;
  - `status_line` with `waiting_quota` and with a dead driver;
  - the status file holds exactly three keys and is written by `update_state()`;
  - the delegation row is written for a handed-over run, updated at take, `NA` without a rate, and has no column
    holding a path.
- [ ] **Step 2: Run** `filter = 'record'` and `filter = 'profile'`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** both filters and the full suite. Expected: PASS, exit 0.
- [ ] **Step 5: Commit** (when asked).

### Task 20: Python repositories (full)

**Files:**

- Modify: `relay/R/paths.R` (`venv`, `uv`), `relay/R/programs.R` (`child_env()`), `relay/R/checks.R`
  (`parse_counts_pytest()`, `test_counts()`, `STRAY_TEST_PATTERN`), `relay/R/claude.R` (`takeover_allowed()`),
  `relay/prompts/preamble.md` and `takeover.md` (Python lines), `relay/R/workspace.R` (check that the stray ignore
  list holds `.venv/` and `__pycache__/`)
- Test: `test-checks.R`, `test-programs.R`, `test-claude.R`, `test-drive.R` (one Python toy scenario)

**Interfaces:**

- Consumes: Fact 7 (variable names, the editable-install result and the global folders).
- Produces:
  - `child_env(run_id, extra)`: for `language: python` it adds `UV_PROJECT_ENVIRONMENT = <run>\venv` (outside `ws\`
    and `chk\`), `UV_CACHE_DIR`, `UV_TOOL_DIR`, `UV_TOOL_BIN_DIR` and `UV_PYTHON_INSTALL_DIR` under `<run>\uv\`, and
    `PIP_REQUIRE_VIRTUALENV = 1`, with the names Fact 7 confirmed.
  - `parse_counts_pytest(lines)` returns `c(passed =, failed =)` from the last pytest summary line, matched by
    `^=*\s*(.*?)\s+in [0-9.]+s(\s*\([0-9:]+\))?\s*=*$`:
    - it reads `N passed`, `N failed` and `N error(s)` (errors are added to failed), in any order;
    - a missing count is 0;
    - `no tests ran` gives `c(0, 0)`;
    - no summary line gives NULL.

    `test_counts()` uses it when the state's language is `python`.

  - `STRAY_TEST_PATTERN` also matches `(^|/)tests?/(.*/)?(test_[^/]*\.py|conftest\.py|__init__\.py)$`.
  - `takeover_allowed(ws, language)`: R as today; for Python, `Bash(git:*)` and `Bash(uv:*)`, and no `Rscript`.
  - The preamble and `takeover.md` for Python say: install packages only with `uv add` or `uv sync` into the run's
    environment; never `pip install`, `uv pip install --system` or a global tool.
  - If Fact 7 showed that an editable install makes `chk\` test the code in `ws\`, then `test_counts()` runs
    `uv sync` inside `chk\` before the test command, so the copy's own code is installed. Comment it with the Fact 7
    reference.

- [ ] **Step 1: Failing tests:**
  - `parse_counts_pytest reads every summary shape`: the five shapes of Review Focus item 5, each with its expected
    vector;
  - the child environment holds the uv variables for Python and none for R;
  - `takeover_allowed(ws, "python")` holds `Bash(uv:*)` and not `Bash(Rscript:*)`;
  - `tests/conftest.py` is not stray;
  - a Python toy drive (a fake `bash` test command printing `3 passed in 0.1s`) ends `done`.
- [ ] **Step 2: Run** the filters. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the filters and the full suite. Expected: PASS, exit 0.
- [ ] **Step 5: Commit** (when asked).

### Task 21: A new plan version from Carl's answer (full)

**Files:**

- Modify: `relay/R/commands.R` (`resume_plan()`, `cmd_continue()`), `relay/R/review.R` (`answers_at_stop()` also
  records the next plan version's presence and sha at the stop)
- Test: `test-commands.R`

**Interfaces:**

- Consumes: Task 8's `parse_plan()` and `plan_task_text()`; Task 9's `run_plan()`.
- Produces: `plan_version_check(run_id, st)` returns `list(ok, msg, fields)`.
  - It looks only at `plan\PLAN-v<plan_files + 1>.md`, only at the `continue` of a `carl` stop, and only when that
    file was absent at the stop, or had a different sha. The record is taken when the stop is written, as for
    answers.
  - It refuses when `parse_plan()` has problems; when any approved task (index `< seg_first`) is missing or its text
    differs from the current version ("the new plan changes Task 2, which a review already approved; only tasks not
    yet approved may change"); or when the task numbers at positions `seg_first..seg_last` are not the same numbers
    in the same positions (a task of the started segment removed, or one inserted inside it).
  - Otherwise it returns `plan_files + 1`, `plan_sha`, `tasks` and `checkpoints`. **`seg_first`, `seg_last` and
    `task_i` of the started segment never change**; new checkpoints take effect from the next segment.
  - `cmd_continue()` applies it before the answer handling and prints `plan v<k>: N tasks, checkpoints after
tasks …`.

- [ ] **Step 1: Failing tests:**
  - a new version that adds Task 5 is accepted, and the checkpoints are printed;
  - one that edits approved Task 1 is refused, and the state is unchanged;
  - a version with a parse problem is refused;
  - a version file that already existed, unchanged, at the stop is ignored;
  - after an early end (`seg_last == task_i`), a new version leaves `seg_last` unchanged;
  - `PLAN-v3.md` when `plan_files` is 1 is ignored.
- [ ] **Step 2: Run** `filter = 'commands'`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `filter = 'commands'` and the full suite. Expected: PASS, exit 0.
- [ ] **Step 5: Commit** (when asked).

### Task 22: Live toy runs (controller with Carl; real Qwen and Claude)

- [ ] **Step 1:** Make an R toy repo (as `stage2/make_toy_repo.R` does) and a 3-task plan with one checkpoint. Send
      it with `relay-start` from a Claude session, which closes afterwards. Expected:
  - `plan: 3 tasks, checkpoints after tasks 2, 3`;
  - two reviews, then `done`, with one ping;
  - the done tab shows the decision and `relay take`;
  - the cost line is filled in.
- [ ] **Step 2:** The same with a uv Python toy repo (`pyproject.toml`, pytest, 2 tasks).
- [ ] **Step 3:** Carl edits a skill while the R toy's Qwen round runs → an `outside` stop and a tab without Claude.
      Again with the edit made between rounds → a warning only.
- [ ] **Step 4:** Record cost, stops and anything odd in `build1/RESULTS.md`. Count both runs with Task 2's script.
- [ ] **Step 5: Commit** (when asked): `build1/*.md`.

---

## Not in this plan

- The worker-viz reader for `STATE\status\*.json`: a separate small task under worker-viz's own rules (6.8).
- The planner reading `delegation-record.tsv` to advise "delegate" or "keep in Claude" (door open, 6.9).
- Build 2: the opencode front end, class b, blinding (section 9). `frontend` and `origin_session` keep the door open.
- The `sdd-local` references to `spec-document-reviewer-prompt.md` and `plan-document-reviewer-prompt.md`, which
  superpowers 7.0.2 no longer ships (NOTES, Open).
