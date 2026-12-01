# Stage 2 trial: results (2026-11-14 to 2026-11-16)

Three real tasks ran through the relay (Qwen on OpenLLM plans and codes; Opus reviews; Carl answers stops). Profile:
`Rscript stage2/profile.R muvar-219-20261114T0416 bt-t38-20261115T1138 bt-batch-20261115T1138` (2026-11-16); the
plan/code split and the token classes: `Rscript stage2/stage_split.R <the same run ids>`. The build ledger
(`progress.md`, copied to `%LOCALAPPDATA%\llm-relay\sdd-ledger\2026-10-29-stage2-relay\`) holds every stop, ruling and
check behind this note. Revised 2026-11-16 after the second final review (over-claims and stale items corrected) and
after fixes 7-8; no run has been made since, so the tuned relay is unmeasured.

## What is measured, and on what

- **Estimand:** the Claude tokens of the relay's own calls (reviews and the Sonnet takeover) per task, as a stand-in for
  Claude plan quota, set against the Stage 1 Claude-only estimate for the same task. Tokens of the four classes (input,
  cache writes, cache reads, output) are added at equal weight and Opus tokens weighted 2.3. Cache reads are 76-93 % of
  them; they cost less plan quota than fresh input by an amount not published, so shares and ratios in quota terms may
  differ from those below.
- **Not in the count:** the supervising Claude session (which cost more than all relay calls together, see below),
  discussion sessions, and the hand work that finished the batch. Every relay figure is therefore a lower bound on the
  Claude cost of getting these tasks done this way.
- **Scope:** 3 runs, 2 repositories, all class (a), in R, with the plan stage on. Carl picked the tasks beforehand; the
  two BiancaTransfer runs ran side by side in one repository and share the skipped-test defect (incident 7); the batch
  brief had a built-in "ask Carl" stop. The figures describe these three runs, not the relay in general.
- **Left out of the counts:** the two abandoned BiancaTransfer starts of 2026-11-14 (incident 1; their stops are not in
  the 10), and toy runs 3-6 of the dry run, recorded only in the ledger (among them the Qwen round that ran in the
  relay's own repository because the child inherited PWD, and run ids shaped like personal numbers; both fixed).
  `stage2/FACTS.md` ends at toy run 2.

## Bottom line

- **The code passed its tests and Opus's reviews.** Two runs ended approved; the third was finished by hand after two
  fix rounds that changed nothing (incidents 5-6) and never got an approving review. All three are merged and pushed
  (MUVAR `045ef60`, BiancaTransfer `8daf0b9`). Both BiancaTransfer results were re-run with the full suite by hand;
  MUVAR's was not (its relay run is the only test run). No person read the diffs line by line.
- **Most of the relay's Claude tokens went to the plan stage: 74 %, 89 % and 97 % per run.** Two causes, not one:
  revision churn (the batch: 9 plan-stage calls) and cost per call, which differs about six-fold between repositories
  (0.25M Opus tokens per plan-stage call in MUVAR against 1.5-1.6M in BiancaTransfer). T-38 had no churn (2 revisions,
  0 stops) and still spent 89 % in the plan stage.
- **Against the Claude-only estimate:** the relay's calls cost 0.52, 1.05 and 2.94 times the point estimate; pooled,
  49.3M against 28.9M (1.7 times). The point estimate sits at the top of its own range; at the lowest Stage 1 rate the
  ratios are 1.06, 2.58 and 7.30. These are lower bounds (see above). On this trial the relay did not save Claude quota.
- **The code stage alone** (review, fix, re-review) cost 0.8M, 1.4M and 1.0M Sonnet-equivalents. That is measured after
  a plan reviewed 3 to 9 times; what the code stage costs without a plan stage was never run, so "the relay is cheap
  with the plan stage off" is a hypothesis, not a result.
- **Carl's effort was the weak point**, even with a supervising session absorbing most of it: 10 stops over 3 runs, two
  briefings he could not follow without a plain re-explanation, and phone pings for stops the supervising session then
  handled itself.
- **Recommendation:** make the next measured run a `plan_stage: no` run of a small class-(a) task with a complete brief
  (or plans from Carl's own brainstorming, as in his redesign), and judge the relay as a "delegate" option on that.

## The runs

|                               | MUVAR 219                                | BiancaTransfer T-38  | BiancaTransfer batch (T-12, T-11, task 93)          |
| ----------------------------- | ---------------------------------------- | -------------------- | --------------------------------------------------- |
| Outcome                       | approved; kept                           | approved; kept       | handed over at the fix step; finished by hand, kept |
| Changed lines                 | 109                                      | 247                  | 255                                                 |
| Plan reviews / plan revisions | 3 / 2                                    | 3 / 2                | 7 / 6                                               |
| Fix rounds                    | 1                                        | 1                    | 2, both with no change (3 attempts each)            |
| Active time                   | 3.2 h                                    | 3.8 h                | 5.8 h                                               |
| Wall time                     | 34.1 h (31 h waiting on Carl, overnight) | 3.8 h                | 7.6 h                                               |
| Tests (relay's run)           | 246 passed, 0 failed (base 242)          | 853 / 0 (base 828)   | 851 / 0 (base 828)                                  |
| Tests (full suite, by hand)   | not re-run                               | 1178 / 0 (base 1153) | 1176 / 0; with T-38: 1201 / 0                       |
| Stops                         | 3 (2 carl, 1 outside)                    | 0                    | 7 (2 carl, 3 ceiling, 2 harness)                    |

## Claude quota (Sonnet-equivalent tokens; one Opus token = 2.3)

|                                                  | MUVAR 219          | T-38                 | batch                |
| ------------------------------------------------ | ------------------ | -------------------- | -------------------- |
| Counted relay quota                              | 3.07M              | 11.89M               | 34.37M               |
| of which plan stage (Opus tokens)                | 0.99M (74 %)       | 4.58M (89 %)         | 14.52M (97 %)        |
| of which code stage (Opus tokens)                | 0.34M              | 0.59M                | 0.42M                |
| Plan stage: calls / turns / Opus tokens per call | 4 / 49 / 0.25M     | 3 / 89 / 1.53M       | 9 / 261 / 1.61M      |
| Code stage: calls / turns                        | 3 / 22             | 2 / 21               | 1 / 17               |
| Cache reads, share of Opus tokens (plan stage)   | 76 % (75 %)        | 91 % (93 %)          | 93 % (94 %)          |
| Claude-only estimate, point (range)              | 5.88M (2.89-5.99M) | 11.36M (4.61-11.63M) | 11.68M (4.71-11.95M) |
| Relay / estimate, point (at the range's low end) | 0.52 (1.06)        | 1.05 (2.58)          | 2.94 (7.30)          |

- The estimate is the Stage 1 analogy (n = 3 tasks, Sonnet-xhigh implementation tokens per changed line, plus an
  imputed review), not a measurement. It counts implementer input only, while the relay's count includes output and
  cache writes, so the comparison leans against the relay.
- Per-class figures (input, cache writes, cache reads, output) per stage: `stage2/stage_split.R`. Why a BiancaTransfer
  plan review costs six times a MUVAR one (more turns per call, longer cache reads, guard-denied reads) is not analysed.
- **Stop rule** (Claude tokens at or above the baseline): not assessable, since no Claude-only run of these tasks exists.
- **Not counted: the supervising session** (`4a7dfa86`). It is logged as an "interview" at 193-239M
  Sonnet-equivalents per run; it is the same session in all three, so the numbers overlap and do not add up. It also
  holds the dry-run fix 6 build. Most of it is cache reads. Even so, a long supervising session on Opus costs more
  than the relay calls it supervises. The relay's own rule ("never orchestrate a Qwen pipeline from a long Claude
  session") held for the build, but supervising the trial broke its spirit; Carl asked for the polling loop.
- Qwen (OpenLLM, free): 20 calls, 26 attempts, 63.8M input tokens; one failed attempt per BiancaTransfer run, each
  recovered by its continuation.

## Carl's effort (a supervised relay)

These counts describe a relay with a supervising Claude session that answered what it could. Without one (Carl's
redesign has none) all 10 stops would have reached Carl.

- **Stops: 10.** carl 4: MUVAR's sampler choice; MUVAR's plugin warning (routine, incident 3); the batch's T-11
  design choice with a tutorial question; the batch's tutorial wording. outside 1 (Claude Code's skill sync). ceiling 3
  (plan revisions). harness 2 (fix rounds that changed nothing). The supervising session handled 6 itself (the outside
  stop, the plugin warning, the 3 ceilings, the first harness stop), 7 by the ledger, which also has it settling the
  batch's tutorial-wording question. Carl was needed for the sampler question, the T-11 question (he asked Claude to
  decide it for him) and the final handover.
- **Briefings Carl had to have explained: 2** (MUVAR's question 01, batch's T-11 question 01). Both were too condensed:
  internal labels, no examples. MUVAR's needed a second Claude session to settle the facts.
- **Ping to continue:** MUVAR 30.9 h (overnight, Carl); batch 0.55 h over 6 continues (mostly the supervising
  session's response time); T-38 none.
- Carl was pinged on his phone for stops the supervising session then handled; a retraction toast was the stop-gap.
- `SUMMARY.md` hand fields: keep for all three. Claude's estimates, not Carl's (he had no view): the pre-mortems (MUVAR
  yes, at question 01; T-38 no; batch yes, at the first no-change fix round) and "findings that should have been
  [carl]: 0".

## Facts checked in the trial (spec §9)

- **Fact 5, OpenLLM rate behaviour with parallel Qwen sessions:** no 429 or back-off in any driver log, with up to
  three runs in parallel on 2026-11-15.
- **Fact 3, the egress guard on a workspace copy of a governed repo:** it blocks the reviewer's reads there (1-2
  `guard_blocks` per BiancaTransfer review). See incident 6 for the gap this leaves.
- **Answer scan (trial since 2026-11-02):** 8 answers scanned, 8 passed, 0 hits. Nearly all were written by the
  supervising session, not by Carl, so this says little about Carl's own answers; too few to judge catches.

## Incidents

1. **Both BiancaTransfer runs stopped at the first gate (2026-11-14):** the suite asserts an `analysis/` folder that
   git does not track. Cause: the brief. Fixed by `mkdir -p analysis &&` in `test_command`; restarted 2026-11-15.
2. **Outside stop, MUVAR:** Claude Code's skill sync rewrote synced skill content during a long wait. Routine; the
   supervising session continued it. It happened twice across the dry run and trial, both after long waits.
3. **Plugin warnings turned into a question for Carl (MUVAR 03):** three plugin bookkeeping files
   (`plugin-directory-cache-v2.json`, `known_marketplaces.json`, `store\*.json`) were not excluded from the plugins
   fingerprint, and the reviewer turned the warning into a [carl] question. Fixed after the trial (fix 8).
4. **Plan-revision ceiling hit three times (batch):** revisions made to apply Carl's answers counted against the
   ceiling, and later plan reviews returned `needs_fixes` on Minor points only. Not all of it was Minor churn: the first
   ceiling hit followed a review with an Important finding, and one Minor point came from the supervising session's own
   answer wording. Seven plan reviews and two answer reviews: 14.5M Opus tokens. Fixed after the trial (fix 7).
5. **Two harness stops on fix rounds that changed nothing (batch):** the one open finding was a wrong sum in Qwen's
   report (warnings 40 to 36 called "5 removed"); no code change was due, and the relay treated a no-change fix round as
   a failure. Handed over; the warning totals were checked by hand (40 before, 36 after, none new). Fixed after the
   trial (fix 7: such a round goes to re-review).
6. **A file the reviewer could not read was edited by Qwen (batch):** `scenario/iris/README.md` is outside
   `push_dirs`, so the guard hid it from the reviewer but not from Qwen. `take` would have left it at base; Claude
   read it by hand (Carl released BiancaTransfer as not sensitive) and it matched the code word for word.
7. **The BiancaTransfer suite silently skipped its bash sections (about 325 assertions), in the relay and on Carl's
   machine:** R's `Sys.which("bash")` on Windows finds WSL's bash in System32 before PATH, and the test helper only
   looked for Git under Program Files. Both reviews approved on 828 of 1153 base assertions; the relay's pass/fail
   count cannot see skips. Fixed in BiancaTransfer (`8daf0b9`); the full suites were re-run by hand (table above).
8. **Ledger append blocked by the egress guard:** a shell append whose text held "results/" matched rule R2. The
   supervising session now appends with Edit. No data was involved.

## What to tune, and what was done

1. **Plan stage cost** (incident 4). Built (fix 7): a review whose findings are all Minor approves when the reviewer
   itself writes `VERDICT: approved` (the Minor points go on to the next step and into the done briefing); revisions
   that apply Carl's answers no longer count against the ceiling. Not built: `plan_stage: no` as a default for small
   tasks (see the recommendation). Cost per call (above) is not addressed.
2. **A fix round that only corrects the report** (incident 5): built (fix 7), it goes back to review.
3. **Ping routing** through the supervising session: on hold; Carl's redesign has no long-lived supervising session.
4. **Plugin bookkeeping exclusions** (incident 3): built (fix 8).
5. **Skipped tests** (incident 7): an optional brief field with the expected minimum of passed tests (or a skip
   pattern) that turns a low count into a gate failure. Proposal for Carl.
6. **Files outside `push_dirs`** (incident 6): refuse Qwen's edits there, or name them in the done briefing as
   unreviewed (today it is a count only). Proposal for Carl.
7. **Briefings:** plain language, examples, no internal labels, the decision first (Carl's feedback, twice). Proposal
   for Carl.
8. **Hardening from the closing review** (two final reviews, then four fix rounds, each re-reviewed; none of it ran in
   the trial). Each item below closed a way for Qwen's shell to plant text that a review would take as Carl's, or to
   get work taken that no review approved; each was shown working end to end before it was fixed.
   - A planted pending answer, or an upper-case answer file, is caught; the answer review accepts only the relay's own
     answer file.
   - State counters and flags written by Qwen's shell are put back, and the stop names them.
   - An edit made during a stop for Carl is announced to the answer review.
   - `take` leaves at base the stray files that no reviewer read.
   - A run whose driver ended without a stop is never resumed silently, and neither is one Carl stops or hands over
     mid-run. These give an outside stop and void the run's records.
   - A Minor-only approval needs the reviewer's own `VERDICT: approved` (a stated `needs_fixes` is again a floor).
   - The plan review's Minor points go to the code review to check.
   - The done briefing reports the last verdict.

## Residual risks (accepted, recorded; not built)

From the build's rulings (`rulings.md`, "Residual risks accepted"):

- An answer review resumes the reviewer's transcript from `~/.claude/projects`, which is not fingerprinted; ordering,
  not a check, keeps it safe.
- A process Qwen's shell leaves running past its round could edit run-folder files between rounds; `run_control` is
  compared only around Qwen rounds; a delayed task could edit a stop-tier file and its chain entry together.
- The Sonnet takeover runs in `ws` and can read files the review tree leaves out (ignored and stray files); its
  `git` and `Rscript` permissions can start programs and reach the network.
- Qwen's own text can name a path outside `push_dirs`; only the identifier-shape gate checks it.
- The review tree is gated before the Claude lock wait (up to 4 h), not re-checked inside it.
- Three drivers and a stale lock can let two claude calls overlap in a millisecond window (quota only).
- An NTFS junction inside `ws` could point outside it; case variants and 8.3 names are covered for direct reads only.
- The driver dying while its claude child runs; a change made and undone within one Qwen round.
- A reviewer that quotes `VERDICT: approved` from Qwen's report on its own line before its own verdict.
- The stop tier holds relay code, git configs and the skills, agents and commands folders: Carl's own parallel edits
  there stop a running relay (each counted as relay-caused).
- An edit Carl makes in `ws` while the Sonnet call itself runs reaches Sonnet unscanned (fix 4).
- From fix 6: the unreadable-entry refusal wording; the answer review reads `ANSWER.md` without re-checking its sha;
  no sweep after a driver that died on its own; carl stops written before fix 6 keep the old behaviour.

From the dry run, the trial and the after-trial fixes:

- Outside stops caused by Carl's own sessions are labelled "cause relay"; supervising-session work after outside stops
  is not counted.
- An opencode session started inside worker-viz loses the personnummer check.
- Qwen claimed "verified in R" falsely twice and misreported a file once in toy run 2 (Opus caught each).
- Whether profile.R counts a killed review call's usage is unverified (a killed call leaves no `runs.tsv` row).
- Fix 7: under a stated `VERDICT: approved`, a tagged finding hedged upward without a grade word ("Minor (or above)")
  still reads as Minor; the reviewer approved it, and the point is passed on, not fixed.
- Fix 8: a third-party plugin's store file named like a built-in one (`<x>_builtin-<12 hex>.json`) is not watched;
  numbers beyond 2^53 in `known_marketplaces.json` compare equal (as they do in JavaScript).
- Questions for Carl (not built): should the plugins fingerprint be stop tier, since plugins load in the relay's
  `claude -p` calls; should a Minor-only approval be refused while the guard denied some of the reviewer's reads;
  should a finding's tag carry its grade (`[defect:minor]`) instead of the relay reading it from prose?

From the closing review (accepted; the fix would need a record outside Qwen's write reach, or costs more than it
saves):

- A Qwen that kills its driver and also forges the run's status (stopped, stopped_by_carl or done) or its records.
  Read from the code, not run: a forged `done` with forged review records would let `take` succeed. A forged driver
  record could make `relay stop` end another of Carl's processes.
- Stopping or handing over a running run costs it Carl's recorded answers and the gate evidence. A crash right after
  Carl continues past his stop voids his pending answer: it still reaches Qwen, but the review is not told it is his. A
  failed launch leaves the run "running", so the next `continue` drops a pending answer review.
- If the driver dies at step `done`, or `relay stop` races the switch to `done`, the approval is voided and `take`
  refuses. The work must then be taken by hand. The window is a few state writes.
- A killed round loses its held tool-call warning lines. `continue` on a dead driver does not end processes Qwen left
  behind; `stop` and `handover` do.
- A run stopped as `stopped_by_carl` before these fixes keeps the older continue check.
- A handover that ends a running driver is counts only. Its briefing reads as if something outside changed and asks
  Carl to resolve withheld content even when the gate withheld nothing. A handover in a real driver's last seconds
  (after it wrote its own stop) is also counts only.

## Not measured

- A Claude-only run of the same tasks (the baseline is an analogy, n = 3).
- A `plan_stage: no` run, and any run of the relay after fixes 7-8 and the closing hardening.
- MUVAR's suite outside the relay (no skip mechanism is known there; not re-run).
- Code review of the approved diffs beyond Opus's reviews: Claude checked tests, warnings and the README by hand, not
  the code line by line.
- The answer scan's catch rate (no answer held an identifier, and few were Carl's).
- Plan-stage cost per call: why it differs six-fold between repositories.
