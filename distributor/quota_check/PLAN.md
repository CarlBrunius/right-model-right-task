# Quota-weighting check: plan (2026-10-24; done 2026-10-29, see "RESULT")

Moved here from `%LOCALAPPDATA%\lms-tools\multiagent\quota_check` on 2026-10-29. The run logs cited below
(`logs\...`) and the review workspace stayed there; new runs write `logs\` and `work\` here (not in git).

## Question

How much plan quota does one Opus token use compared with one Sonnet token, on a workload shaped like a pipeline
review (multi-turn tool use, mostly cache reads)? Call this weight `w`.

## Why it matters

The Qwen pipeline's Claude tokens are all Opus; Carl's current workflow is mostly Sonnet. Stage 1 break-even
weights (above them the pipeline uses more quota than the baseline):

| task type (Stage 1 example)   | baseline review on Sonnet | baseline review on Opus |
| ----------------------------- | ------------------------- | ----------------------- |
| specified fix (ebic_cap)      | ~23x                      | never                   |
| format migration (sidecar_v2) | ~4.6x                     | ~24x                    |
| multi-defect hunt (bughunt)   | ~9.4x                     | ~12.5x                  |

So the check only needs to tell roughly "below 3", "3-5", "5-10" or "above 10". A coarse measurement is enough.

## What the docs say (fetched 2026-10-23)

- Max plans have a 5-hour session limit and a weekly limit shared across models, plus a separate Fable weekly
  limit. Usage depends on the model and the effort level. No numeric Opus-vs-Sonnet factor is published.
- The Claude Code errors page has "You've hit your Opus limit" and "...Sonnet limit" messages; whether Max 5x has a
  separate Opus cap today is not documented.
- Cache reads count against usage; their weight is not documented.
- The only scriptable meter: statusline `rate_limits.five_hour` / `seven_day` `used_percentage`.

## Instrument (revised 2026-10-24)

Headless `claude -p --output-format stream-json --verbose` emits a `rate_limit_event` whose
`rate_limit_info.unifiedWindows` holds `five_hour` and `seven_day` `utilization` (0-1; observed 0.05 and 0.4,
i.e. whole percent). Undocumented, observed on 2026-10-24 with a one-turn Haiku probe. Every run therefore records
the meter before and after itself, with no manual readings, so the check can run unattended overnight.
Fallback if the field disappears: `~/.claude/state/quota.json` (written by statusline-with-quota.js; only updates
in an interactive session).

## Workload

- One fixed review prompt (`reviewer_test\review_prompt.md`) over one archived bench item, rebuilt with
  `reviewer_test\build_items.sh`. Bench material used as a token workload only: outputs are not graded or
  compared, so this is not a rerun of the reviewer test.
- Headless, as bench_run.sh does it: `claude -p ... --model <sonnet|opus> --effort high --output-format json`,
  `</dev/null`. Same effort for both models. Each run's JSON gives input, cache write, cache read and output
  tokens, and `total_cost_usd` (API-price estimate; recorded as a cross-check, not as plan weight).
- Launched by a small script, detached, sequentially. Not orchestrated from a long Claude session.

## Design

1. No Claude use on Carl's account (Claude Code, claude.ai, phone, desktop app, scheduled routines) while it runs:
   the meters count the whole account, so any other use is counted as part of the measurement. Non-Claude work
   (R, opencode with Qwen, e-mail) is fine. Default: launch at night, detached.
2. One Sonnet run (calibration); the script reads the meter change from the run's own stream.
3. The script picks k so that a block should move the 5-hour meter by >= 5 points, capped at k = 5.
4. k Sonnet runs, then k Opus runs, back to back so cache conditions match.
5. `w = (dOpus / tokensOpus) / (dSonnet / tokensSonnet)`, with d the meter change per block. Whole-percent
   rounding gives roughly +-20-30% on w when each block moves >= 5 points, which is enough for the thresholds above.

## Budget and stop rules (defaults; Carl may change)

- Abort if the 5-hour meter reaches 70% or the 7-day meter rises by more than 8 points (it was 32% on 2026-10-23).
- Carl's effort: the go-ahead, and no Claude use that night. Wall time: about 1-2 h.
- Reminder: Windows task `QuotaCheckReminder`, daily 09:00 toast + phone push (created 2026-10-24). Delete it when
  the check is done: `Unregister-ScheduledTask -TaskName QuotaCheckReminder -Confirm:$false`.

## Runner (built 2026-10-28)

- `run_quota_check.sh`: implements the design above. Workload = reviewer_test item1 (a Qwen ebic_cap
  implementation), review prompt unchanged, tools Read/Glob/Grep only, `--effort high` for both models. Meter
  readings come from Haiku probes at the block boundaries (no probes inside a block, so they cannot bias w toward
  1). Waits for a fresh 5-hour window if fewer than 3 h are left; aborts if the window resets mid-check.
- `launch_quota_check.ps1`: keeps Windows from idle sleep, runs the check, toast + phone push with the first line
  of SUMMARY.txt.
- Verified: syntax; workspace build (KEY.tsv unchanged); `--probe` end to end (2026-10-28: five_hour 9%,
  seven_day 51%); the summary maths on made-up readings. Not run: a real review block, the window wait, the stop
  path, the launcher.

## First run, 2026-10-29 01:22: no result

One review with Read/Glob/Grep only is ~37k tokens and ~14 s (Stage 1 reviews, with Bash, were ~0.65M). k = 5
per block: Sonnet 183k tokens -> 5-hour meter +0, Opus 182k -> +1, so w was undetermined. Byproduct: ~180k Opus
tokens move the 5-hour meter about 1 point. Weekly meter 62% (51% at 16:28 the day before, from daytime use).

## Revision, 2026-10-29

No calibration step and no k: each block runs reviews 4 at a time until the 5-hour meter is 6 points above the
block's start (cap 200 runs), then the next block. Needs about 20-40 min without Claude use and >= 90 min left in
the current window (it waits otherwise). Tested with a stand-in `claude` (true w = 4 -> measured 4.4, range
3.3-6.1). Expected quota cost: ~12-16 points of one 5-hour window; the weekly stop rule (+8 points) still applies.

## RESULT, 2026-10-29 08:14-08:38 (logs\20261029-0814)

- **w = 2.3 (range 1.5-3.5 from whole-percent rounding)**: one Opus token uses about 2.3x the 5-hour quota of one
  Sonnet token on this workload. API-price ratio on the same runs: 2.6 (consistent).
- Sonnet: 200 runs (cap reached), 7.47M tokens, 5-hour meter +4 points (~1.9M tokens per point).
  Opus: 124 runs, 4.91M tokens, +6 points (~0.8M tokens per point). Same window throughout, 0 failed runs.
  Weekly meter 62% -> 63%.
- Verdict: even the upper bound (3.5) is below every Stage 1 break-even (sidecar_v2 ~4.6x, bughunt ~9.4x,
  ebic_cap ~23x), so Qwen + Opus review saves quota on all three task types. No reason to revisit the Opus
  reviewer on quota grounds. A Stage 1-sized Opus review (~0.65M tokens) is roughly 0.8 points of a 5-hour window.
- Reminder task QuotaCheckReminder deleted 2026-10-29.

## Cache-read weight, 2026-11-17

Question: how much plan quota does one cache-read token use, against one token of the other three classes (input,
cache write, output)? The relay's yardstick counts a cache read like any other token (`claude_quota()`); step 0 reports
quota with and without cache reads because this weight is unmeasured (build 1 spec, section 3).

**Method (fixed in the build 1 plan, Task 3).** Two Sonnet blocks, back to back, while Carl uses no Claude, each
running until the 5-hour meter is 6 points above the block's start (cap 200 runs, 4 at a time):

- **R block** (mostly cache reads): the existing review workload (`Read`/`Glob`/`Grep`, multi-turn).
- **W block** (almost no cache reads): one-turn calls whose prompt starts with a unique line (fresh each time) and
  then a fixed ~30k-token filler, so each call writes the cache and does not read it. The prompt goes in through
  stdin (30k tokens do not fit in Windows' 32k command line).

Each block records its four token classes (new columns `input cache_write cache_read output` at the end of
`runs.tsv`). With `d` the meter change, `C` the cache-read tokens and `F` the other three classes combined,
`d = a·F + b·C` per block. The 2x2 system gives the cache-read weight `b/a`, with the range that whole-percent
rounding allows (each block's `d` moved by ±1, as in the RESULT section). It is reported under two definitions of `F`:

- equal weights: `F = input + cache write + output`;
- API-price ratios (input 1, cache write 1.25, output 5): `F = input + 1.25·cache write + 5·output`.

The blocks differ in their mix of input, cache write and output, so the two answers bracket that assumption; report
both. Run: `launch_quota_check.ps1 -Mode cache` (or `bash run_quota_check.sh --cache`) on the night of step 0, with
the stop rules above (5-hour meter 70 %, weekly +8 points).

**Two things that can go wrong, and what the script does about them.**

- Claude Code's own system prompt is read from the cache in every call, so the W block's cache reads are not zero.
  The solve uses each block's _recorded_ cache reads, so it does not need them to be zero; it prints the ratio of
  cache reads per other token between the blocks and warns when that is below 2 (the weight is then poorly determined).
- Whether `claude -p` reads the whole prompt from stdin when no prompt argument is given is not verified. After the
  W block's first batch of 4 calls the script aborts when the calls average under 20,000 tokens (the prompt did not
  arrive), so a failed first batch costs a few small calls, not a night. If it aborts, the first thing to check is
  how `claude -p` takes a prompt on stdin.

**Stand-in result, 2026-11-18 (not a real run).** A fake `claude` on the PATH moved a fake meter by
`5·(F + 0.25·C)/1e6` per call (true weight 0.25, so the quota check's `d` is in points):

- W block with no cache reads: weight 0.28, range 0.17-0.44 (equal weights) and 0.28, range 0.13-0.48 (API ratios).
- W block with 18,000 cache-read tokens per call (the system-prompt case): 0.29, range 0.17-0.49 and 0.31, range
  0.16-0.56; cache reads per other token R/W = 23. Every range contains 0.25.
- W prompt not arriving (fake sends back tiny calls): aborted after the first batch, exit 1, no summary.
- The default mode (Sonnet block, Opus block) still works after the `call()` change: a fake with equal weights
  gives w = 1.0 (0.7-1.4).
- A rounding corner that gives no weight (a <= 0) makes the printed range "open" instead of dropping the corner.
- The script refuses an unknown argument (it used to fall through to the default Opus/Sonnet check). The launcher's
  `-Mode cache` passes exactly `--cache` (checked in Windows PowerShell 5.1: the first version passed a bare string,
  which PowerShell splats one character at a time; the stand-in runs above went through `bash`, not the launcher).
- `bash -n` passes. Not run for real here; Carl starts it on the step 0 night.

## Limits

- Measures the all-model meters only. If an Opus-only cap exists, the pipeline could hit it even with a low `w`.
- Cache reads and fresh tokens are not separated; the workload has the same mix as pipeline reviews, so `w` applies
  to them, not to every workload.
- One workload, one effort level, one day.
