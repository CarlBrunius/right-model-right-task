# Option A: vouches and outside changes that stop no run (live Stage 2 relay on ROOT)

Status: draft v2 for Carl's approval, 2026-11-27 (v1 reviewed by Fable; this is the Opus fix round). Author: Claude
(Opus 5.5), Phase C track. Context: `NOTES-phase-c.md`. Visual summary of the vouch rule (scenarios and edge cases):
https://claude.ai/artifact/QFT9HxjdkZd3ASWKsRqkGT (version 2).

## 1. Intent

Carl answers the relay's stops by acting outside the run: he vouches for a file with `/vouch` (which appends rows to the
data guard's allow list), installs a skill, or edits a setting (`/model` and `/effort` rewrite `settings.json`). Today
the live relay (ROOT, Stage 2) treats every such change as possible tampering by Qwen's shell and stops the run, often
twice:

- **A vouch for other work stops every active run.** The allow list is a stop-tier label (`allow_list`).
- **A vouch that answers a run's own gate stop stops that run again.** Seen on `b1-t7-20261127T0138` twice
  (`briefings\02-outside.md`, `04-outside.md`): the gate stopped the review, Carl vouched the matched file, `continue`
  resumed, the gates passed, and the chain check found `allow_list` changed and stopped the run as `outside`. Cause:
  `resume_plan()` (`relay/R/commands.R:284`) re-takes the outside record only when continuing an `outside` stop; other
  stop kinds resume with the record from before the stop, so the driver's next check (`chain_moved()`,
  `driver.R:337`, or the check inside `claude_call()`'s lock, `claude.R:488`) finds Carl's change.
- **Any other change Carl makes while a run is stopped** costs the same round trip: `continue` starts the driver, the
  run stops again with a briefing minutes later, and a second `continue` re-takes the record.
- **Every check is slow.** Each stop-tier fingerprint hashes all of `~/.claude/skills`, where
  `meeting-notes\transcribe` holds 7.7 GB (its `.venv` and local meeting folders): 1.5-6 minutes per fingerprint
  (`build1\FACTS-carl.md`); on b1-t7, 7.5-8 minutes between the driver's start and the Claude call after each `continue`.

Why now: Phase C runs build 1 one task per run while BiancaTransfer runs in parallel; each false stop costs Carl a round
trip and the relay several minutes. Build 1 Task 16 plans the cross-run vouch rule and the skills narrowing (plan
`docs\superpowers\plans\2026-11-17-relay-build1.md` lines 943-959; `NOTES.md` "Task 16"); Carl decided (2026-11-27) to
port them to the live relay now. Task 16 later ports this work to build 1's code.

**The trust problem.** The relay cannot see who appended a row. Carl's `/vouch` goes through a Windows dialog; Qwen's
shell (or a process it left running) is kept from the allow list only by the guard's command-text match
(`guard/oc_data_guard.js:20-23`). A planted row matters twice: the relay's gate skips any file whose sha is listed
(`relay/node/gate_scan.mjs:138`), and the data guard opens any file whose path is listed, whatever its content now
(`guard/oc_data_guard.js:60`), so a planted row for an outside data file opens it to Qwen and OpenLLM. On disk, Carl's
opencode vouch and such a planted row look the same. So the design accepts silently only rows that can do no harm, and
asks Carl, in a dialog Qwen cannot click, about everything else.

## 2. Goals, non-goals, anti-goals

Goals:

1. **Gate-stop vouches pass silently everywhere.** A row that vouches the exact bytes a gate stopped on (this run's own
   gate stop, at its `continue`; or another run stopped on a gate now) never stops a run.
2. **Other vouches cost one click, not a stop.** A well-formed row for a file outside the run (Carl's ordinary opencode
   vouch) makes the run ask Carl in a Windows dialog: Yes, it goes on; No or no answer, it stops as today.
3. **`continue` checks first.** A `continue` of a `carl`, `gate`, `harness` or `ceiling` stop compares the outside world
   before it starts the driver; whatever changed (beyond goal-1 rows) is put to Carl in the same dialog. Yes: re-based,
   the run goes on. No: nothing starts.
4. **Checks take seconds.** The skills fingerprint no longer hashes the contents of `.venv` folders inside skills.

Non-goals:

- The data guard (`guard/`): the `isVouched()` path-match bug and vouching from Claude or PowerShell are the next task
  (section 10). Nothing in `guard/` changes here.
- Build 1 (the clone): untouched; Task 16 ports this later.
- Cut rounds (`stopped_by_carl` at a Qwen step or the takeover), dead drivers (`driver_ended`, `stopped_mid_run`) and
  harness stops whose record already names outside labels: today's path (an `outside` stop with a briefing).
- Non-vouch outside changes found _while a run runs_ (e.g. `/model` during a Qwen round): they still stop. Only the
  `continue` check asks about them. Door kept open: the dialog helper is generic.
- Other bulky folders (`node_modules`, `__pycache__`, `.git`, meeting data) stay hashed unless Task 1's measurement shows
  they matter.

Anti-goals (a failure even if it works):

- An allow-list row passing silently when it could vouch bytes no gate flagged, or point a known sha at another file.
- Any outside change other than goal-1 rows passing without Carl's Yes in the dialog.
- A vouch path reaching a Claude prompt, a packet, a review, a briefing, `outside_warnings`, the driver log or
  `continue`'s output (row numbers and counts only). The dialog, shown only on Carl's screen, may show paths.
- A state write between a round's before-record and its after-record (it would be flagged as `run_state` and undone).
- A broken check or dialog that lets a run go on: every new step fails closed to today's behaviour.

## 3. Constraints

- ROOT's relay is live. Land changes only when no run is active (`relay_code` is a stop-tier label).
- Built by the relay itself on ROOT, one task per relay run, each taken and landed before the next run starts.
- R for the relay; `relay/node/gate_scan.mjs` (Node) is the gate scanner. Child processes go through `run_prog()`
  (`test-no-direct-processes.R`). Tests: testthat filters with `RENV_ACTIVATE_PROJECT=FALSE
RENV_CONFIG_USER_PROFILE=FALSE` and `RELAY_ROOT` set; `node --test` for the scanner.
- Claude stop sessions run `continue` themselves for `carl`, `ceiling`, `harness` and `outside` stops
  (`BRIEFING_CONTINUE_KINDS`, `briefing.R:24`): only the dialog, never a flag or text, may stand for Carl's word.
- Old run states (`bt-t38-20261114T0416` and the toy-na run of 2026-11-12, 21:40, both stopped) must fail closed, not crash.

## 4. Decisions (Carl, 2026-11-27)

- Guard fix: its own task after option A; vouching from Claude or PowerShell goes into it, with the weaknesses in
  section 10 addressed there.
- A check at `continue` before the driver starts: build now.
- Own gate stop: accepted automatically (approach A, section 5).
- Skills narrowing: in option A, not Task 16. `.venv` content is not hashed; its files are fingerprinted by path, size
  and modified time. If that listing is still slow, slimming the venv is a separate meeting-notes task.
- Cross-run vouches: the rule in section 6 (silent for gate-stop vouches; a dialog for other outside vouches), chosen
  after the visual comparison of ten scenarios. Carl wants his ordinary opencode vouch (scenario 4) to pass.
- Carl's word is given in a Windows dialog (default No), never by a flag: Claude stop sessions run `continue`. This
  replaces v1's `--accept-outside` flag.
- Review tier: **full** for all three tasks. First real use: the build 1 runs from Task 9 on.

## 5. Approaches

Own-gate-stop vouch: **A, accepted automatically by sha (chosen)**, against B, only through an explicit flag (less code,
but every gate-stop vouch needs Carl's extra step, and the flag accepts any appended row).

Cross-run vouches (Fable review, defect 1; compared in the artifact):

- **Gate-stop vouches silent, other outside vouches by dialog (chosen).** A planted row can pass silently only if it
  vouches bytes a gate already flagged, at the path that holds them; everything else needs Carl's Yes.
- Any outside row accepted, with a ping: rejected; a planted row for a data file would pass with only a ping.
- No cross-run rule: rejected; Carl's vouches for one run keep stopping the others.

Carl's word at `continue`: **a dialog (chosen)** against `--accept-outside <labels>` with a refusal first (v1). The
dialog needs one command and one click, and a Claude session cannot give it.

## 6. Design

### 6.1 The allow-list record

The `allow_list` value in the stop tier (`outside_stop_tier()`, `checks.R:608`) becomes `<md5>/<bytes>` (new
`allow_list_fp()`; `absent` and `unreadable` as `file_fp()` gives them). The chain record and the before-record carry
it unchanged. An old record with a bare md5 cannot be parsed: classified `stop`.

### 6.2 Reading the appended rows

`allow_list_rows(old_value, allow_file)` → `list(ok, rows)`, where `rows` has `line` (row number in the file), `sha`,
`path`. `ok = FALSE` unless: the old value parses as `<md5>/<n>` (or is `absent`, read as 0 bytes, and the new file's
first line is the header `sha256\tpath\tadded`); the file now has at least `n` bytes and the md5 of its first `n` bytes
equals the old md5; the appended bytes are complete lines ending in LF (a CR before it tolerated); each splits on tab into
exactly 3 fields: 64 lowercase hex, a non-empty absolute Windows path, a non-empty `added` text.

### 6.3 Classifying each row

For a row, let `F` be the bytes of the file at its path now and `lf(F)` those bytes with CRLF turned into LF.

- **check A (bytes):** the file exists, is readable, and `row.sha` is `sha(F)` or `sha(lf(F))`. (A `/vouch` of a
  file with Windows line endings writes two rows, one per form, both at that path; both pass.)
- **check B (not ours):** no file under the run's `ws\`, `review\` (without `.git`) or `packet\` has `sha(F)` or
  `sha(lf(F))`.
- **gate-stop row:** checks A and B hold and `sha(F)` or `sha(lf(F))` is among the gate shas of a run stopped on a gate
  now: this run's own `stop$gate_shas` (only at its `continue`), or any other run's, read from its `state.json` (a run
  whose state cannot be read counts as having none).
- **outside row:** not a gate-stop row; checks A and B hold; the path, normalised (case-insensitive, `/` and `\` alike,
  no trailing separator, `normalizePath(mustWork = FALSE)`), lies outside this run's folder `WORK\<run id>` and outside
  the brief's `repo`.
- **other:** anything else, including a row whose file is gone or changed since the vouch.

A change of `allow_list` is **silent** when `ok` and every row is a gate-stop row; **askable** when `ok`, no row is
`other`, and at least one is an outside row; otherwise **stop**.

### 6.4 Where it is applied, and the state-write rule

The relay writes no state between a round's before-record and its after-record (they bracket `run_state`,
`checks.R:432-450`; a write there is undone by `restore_run_state()` and stops the run). So:

- **Before a Qwen or Sonnet round (`chain_moved()`, `driver.R:443`, `:595`).** If the only changed chain label is
  `allow_list`: silent → accept; askable → ask (6.6); Yes → accept; No, no answer or a dialog error → stop as today.
  Accepting writes the warning line and re-bases the chain record, then **takes the before-record again**, so the
  round's bracket starts after the writes.
- **Inside `claude_call()`'s lock (`claude.R:488`).** Never asks and never writes. If the only changed label is
  `allow_list` and the change is silent or askable, the call goes ahead: its packet was gated and is sha-checked inside
  the lock, so a newer row cannot change what is sent, and a Sonnet takeover's tree was gated too. The change is judged
  at the next check outside the lock (the round bracket, or the next step's check).
- **The round bracket (`outside_after()`, `driver.R:317`).** If `allow_list` is the only stop-tier label in the
  difference: silent → accept; askable → ask; Yes → accept; otherwise as today. Acceptance happens after the
  after-record, and its warning line follows the bracket's existing order (warnings after the comparison, F3).
- **The cut-round check** (`cut_round_compare()`, `commands.R:428`, which calls `outside_after()`) and
  `driver_ended_changes()`: no acceptance (a switch on `outside_after()`, off for these callers).
- **`continue`:** section 6.7.

Accepting means: one `outside_warnings` line (`<time> allow_list: <k> row(s) accepted (<j> for a gate stop, <m> by
your Yes); rows <lines>`), one driver-log line with the same counts and row numbers, and the chain record re-based on the
fresh stop tier. When another label changed too, nothing is accepted and nothing re-based: the run stops as today, and
the briefing names all labels. An error anywhere in the classification keeps `allow_list` changed (fail closed) and logs
to `logs\driver_errors.log`.

### 6.5 Recording what a gate stopped on

- `gate_scan.mjs` prints a `sha` on every hit that names a file: tree mode and files mode, the sha of the bytes scanned;
  a diff-section hit, the base-manifest sha of the section's file when it is in the manifest, else none; the preamble
  hit, none.
- `parse_gate_output()` accepts an optional `sha` per hit (64 lowercase hex; anything else makes the output unusable)
  and returns the hits with a `sha` column (NA where absent).
- Every gate hit that stops a run passes `gate_shas` through `step_out("gate_hit", gate_shas = ...)` into the stop
  record (`stop$gate_shas`), as `names` and `fields` are stored (`driver.R:978`): the review gates
  (`review.R:613-622`, threaded through `ended()` and `review_step()`, `driver.R:541-542`), the takeover gates
  (`driver.R:586-591`) and `gate_ws` (`driver.R:663-664`). `gate_shas` holds, per hit file, `sha(H)` and `sha(lf(H))`
  of the hit bytes `H` (the scanner can print both, or R computes `lf` from the file right after the scan: builder's
  call).
- Answer scans and the review-to-Qwen scan use an empty allow list (a vouch cannot clear them): no `gate_shas`.
- `logs\gate_hits.tsv` keeps its five columns.

### 6.6 The dialog

`ask_carl(run_id, text)` → `"yes"`, `"no"` or `"error"`. A Windows Forms message box through `run_prog()` (PowerShell,
`-NoProfile`), Yes/No, default No, `DefaultDesktopOnly`, text passed in an environment variable as
`oc_data_guard_vouch.mjs` does. Closed, timed out (30 minutes) or failed: `no` or `error`, both treated as No. In test
mode a fake answers (`RELAY_FAKE_DIALOG`), never a real box. The title names the run; the text names what changed
(labels with their glosses; for the allow list the row count, row numbers and the vouched paths) and says: "Did YOU make
this change? Yes: the run goes on. No: the run stops for a look." Neither the text nor the paths are logged.

Live fact to check first in Task 2: that a box opened by the detached, hidden driver (`run_prog()` from the driver
process) shows on Carl's desktop. If it does not, the driver's checks (6.4) treat askable as stop, and only `continue`
(run from a terminal) asks.

### 6.7 The check at `continue`

In `cmd_continue()` for a `stopped` run whose stop kind is `carl`, `gate`, `harness` or `ceiling`, and whose stop
record names no outside label (`stop$names`), after `resume_plan()` succeeds and **before** the answer scan
(`answer_continue_check()`) and the driver start:

1. Take the outside fingerprints now and compare the stop tier with the chain record (`chain_changes()`). An error or
   `outside_record`: skip this check, log a fixed line, go on as today (the driver's own check stops the run).
2. Nothing changed: go on.
3. If `allow_list` changed, classify it (6.3), with this run's own `stop$gate_shas` counted for a `gate` stop.
4. If everything changed is a silent `allow_list` change: accept (6.4's warning and log lines) and print one line to
   the terminal: `continue: accepted <k> new allow-list row(s) vouching the file(s) the gate stopped on (rows <lines>)`.
5. Otherwise ask (6.6) about everything changed (all labels; any appended rows listed; a removed or edited row described
   as such). Yes: accept, print `continue: you confirmed the changes to <labels>`, add one `outside_warnings` line
   (`<time> confirmed by Carl at continue: <labels>`). No or error: refuse (exit status 2, nothing written): `run <id>:
nothing was restarted: <labels> changed outside the workspace while the run was stopped and you did not confirm it.
Look at it, then run continue again.`
6. Accepting writes `outside_chain = chain_of(fresh stop tier)` and `fingerprints = fingerprint_record(fresh)` (as the
   `outside` continue does, `commands.R:325-326`) in the same `update_state()` as the rest of the continue.

Briefing: the gate-stop briefing gains one sentence: if Carl vouches for the files the gate matched, `continue` accepts
those vouches by itself and says so.

### 6.8 Narrowing the skills fingerprint

`claude_skills` (`checks.R:604`) stops hashing the contents of files under a `.venv` folder that lies inside a skill
folder (`skills/<name>/.../.venv/...`, case-insensitive; a `.venv` directly under `skills` stays hashed). Those files
are fingerprinted by relative path, size and modified time instead, so an added, removed or rewritten file still
changes the label. Everything else stays content-hashed, `*.pyc` included (the comment at `checks.R:254-257` says why).
If listing the folder is itself slow, `tree_fp` gets a walk the builder chooses, measured.

Measurement (Task 1 acceptance, run by Claude after landing, from a script file): wall time of `outside_stop_tier()` on
Carl's machine before and after, twice each. Goal: under 30 seconds. Report the numbers and, if missed, which folders
dominate.

## 7. Tasks (one relay run each, in order)

1. **Skills narrowing (6.8).** `relay/R/checks.R`; `relay/tests/testthat/test-checks.R`.
2. **The allow-list rule in running runs and the gate shas (6.1-6.6).** First the live dialog fact (6.6, with Carl).
   `checks.R`, `driver.R`, `claude.R`, `commands.R` (the cut-round switch), `gate.R`, `review.R`, `relay/node/gate_scan.mjs`,
   a new `ask_carl()` (file of the builder's choice); tests in `test-checks.R`, `test-drive.R`, `test-claude.R`,
   `test-gate.R`, `test-commands.R`, `relay/node/test_gate_scan.mjs`.
3. **The check at `continue` (6.7)** and the briefing sentence. `commands.R`, `briefing.R`; tests in
   `test-commands.R`, `test-briefing.R`.

## 8. Tests (failing first, per task)

Task 1:

- a changed file's content under `skills/<x>/transcribe/.venv/` (same size and time) leaves `claude_skills` unchanged;
  an added, removed or resized file there changes it; a changed time changes it;
- `skills/.venv/SKILL.md` (top level) is content-hashed;
- a changed `SKILL.md`, script, `.pyc` or `node_modules` file still changes the label.

Task 2:

- `allow_list_rows`: one appended row → ok; removed, edited or reordered row; truncated file; no final LF; 2 or 4
  fields; bad sha; relative path; bare-md5 old value → not ok; `absent` → header + row → ok.
- classification: gate-stop row (another run's `stop$gate_shas`, file holds the bytes) → silent; the CRLF/LF pair from
  one `/vouch` of a CRLF copy → silent; known gate sha but the path holds other bytes → stop; outside path, not a gate
  sha → askable; a path inside this run's `ws\` or repo (other case, `/`) → stop; sha equal to a file in `ws\`,
  `review\` or `packet\` → stop; a file gone since the vouch → stop; another run's unreadable state → no gate shas.
- before a round: silent change → the round runs, `outside_warnings` holds counts and row numbers, no path; the chain
  is re-based; the bracket sees no `run_state` change (the before-record was retaken). Askable: fake Yes → as silent;
  fake No → `outside_before` stop.
- during a Qwen round (planted inside it): silent → no stop; askable + Yes → no stop; askable + No → `outside` stop.
- inside the takeover's lock: a silent or askable change → the call is made, nothing written in the lock; the bracket
  then judges it.
- an appended row plus another changed label → stop naming both, no dialog, nothing re-based.
- a cut round with only a silent row → stops as today (no acceptance).
- no path in `outside_warnings`, the driver log, or any packet file, in every case above.
- gate scanner: tree, files and diff-section hits carry the right `sha`; preamble none; malformed `sha` → unusable.
- review, takeover and `gate_ws` gate stops store `stop$gate_shas` (both forms); an answer-scan gate stop stores none.
- `ask_carl`: fake yes/no/error; outside test mode without a real desktop is not exercised.

Task 3:

- gate stop; Carl's row vouches the hit file (path in `ws\`, sha in `stop$gate_shas`) → no dialog, the line printed,
  the driver starts, no `outside` stop at the review.
- the same row on a `carl` stop → the dialog is asked (own gate shas count for `gate` stops only).
- `claude_skills` changed while stopped → dialog; fake Yes → re-based (`outside_chain` and `fingerprints`), warning
  line, driver starts; fake No → exit status 2, state unchanged.
- a removed allow-list row while stopped → dialog; No → refused.
- the dialog and its refusal come before the answer scan (the fake scanner is not called on refusal).
- `outside_record` → no dialog; behaviour as today. An `outside` stop, `stopped_by_carl`, a harness stop naming outside
  labels → no check (today's path).
- an old-format record (bare md5) with an appended row → dialog (not silent).

## 9. Residual risks

- **Row 7 of the artifact.** A process left behind by Qwen's shell appends a correct row for a file a gate stopped on.
  It passes silently, but vouches only bytes a gate flagged at the path that holds them; at the owning run's `continue`
  Carl sees a count he did not make.
- **Late dialogs.** During a Qwen round the run asks at the round's end, possibly an hour after Carl vouched; one dialog
  per active run. As today, a Qwen self-vouch is found only after the round in which it could already have been used.
- **Habituation.** A Yes given without reading passes a planted row. Default No, and the dialog names the run and the
  rows.
- **`state.json` of other runs** is read for their gate shas; a forged one can only add shas, and a row must still match
  the bytes at its path.

## 10. Next task (recorded, not built here): the guard fix and vouching from Claude

- `isVouched()` (`guard/oc_data_guard.js:60`) counts a path match whatever the file's content now is; count a path
  match only when the sha matches too. Needs `node --test test_oc_data_guard.mjs` and a live opencode check.
- Vouching from Claude: a Claude Code `/vouch` command running `guard/oc_data_guard_vouch.mjs <path>`, whose dialog
  (default No) is Carl's OK; and a documented PowerShell line for the same script. Address there:
  - Claude's Write/Edit tools and shell commands can append to the allow list directly, skipping the dialog: deny them
    for that file (a settings deny rule plus a hook), and test both.
  - dialogs Carl did not start teach him to click Yes: consider a hook so that only a `/vouch` Carl typed starts the
    script, and dialog text that names who asked.
  - the dialog says "so opencode may send it to OpenLLM"; a vouch also clears the relay's gate (Claude): say so.
  - whether the egress guard lets Claude start the script.
- Then revisit 6.3: with sha-checked path matches in the guard, some outside rows might pass without asking.

## 11. Left to the builder

Helper names and placement within the listed files; exact log and warning wording (counts and row numbers only); how
`lf()` shas are produced (6.5); the `.venv` walk (6.8); how each caller hooks the classification in, provided the
state-write rule (6.4) holds.

## 12. Amendments after the plan review (Carl, 2026-11-27)

These override sections 6.3, 6.5 and 6.7 where they differ.

1. **A gate-stop row must point inside the gate's run folder.** A row is a gate-stop row only when its sha matches a
   gate sha of some run R and its path lies inside R's folder `WORK\<R>` (Q1; Carl left the call to Claude). For R = this
   run, check B is skipped (the hit file is in this run's folder by definition). A vouch of a copy elsewhere (the repo's
   working copy) is an outside row: the dialog asks. Reason: a process that can write the allow list can also write a
   run's `state.json`; without the path rule a forged gate sha plus a row for a data file would pass silently.
2. **Gate shas are kept for the life of the run.** Every gate stop adds its hit shas to a state field `gate_shas_seen`
   (never cleared); all runs' `gate_shas_seen`, this run's included, count for the rule above (Q3).
3. **`continue` of an `outside` stop asks the dialog too** (Q2): Yes re-takes the record as today; No refuses, nothing
   written. A Claude stop session's `continue` thus still needs Carl's click.
4. **Complete lines for Carl** (Carl's rule in `~/.claude/CLAUDE.md`, request relayed by the BiancaTransfer session):
   the general gate-stop briefing gives two ready PowerShell lines, `Rscript <ROOT>/relay.R vouch <run id>` and
   `Rscript <ROOT>/relay.R continue <run id>`. The new `relay.R vouch <run>` runs the guard's own vouch script
   (`guard/oc_data_guard_vouch.mjs`, unchanged; its dialog confirms each file) for every hit file of the run's last gate
   stop that a vouch can clear (a tree or packet file inside the run folder), and prints counts only, including the hits
   a vouch cannot clear (lines added in the diff). No paths in the briefing: Claude sessions read it.

## 13. Fable review of v1 and what changed

| Finding                                                                                       | Action                                                                                                                            |
| --------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| 1. Benign rows accepted mid-round let Qwen vouch for itself (gate by sha, data guard by path) | Carl's decision: silent only for gate-stop rows with the bytes at the path (checks A, B); other outside rows by dialog (6.3, 6.6) |
| 2. A planted row for the gate-hit file passes at `continue`                                   | Check A added; `continue` prints the count (6.7 step 4); remaining risk in section 9                                              |
| 3. State writes inside the bracket flag `run_state`                                           | State-write rule; before-record retaken; nothing written in the lock (6.4)                                                        |
| 4. Cut rounds: non-goal contradicted Part 1                                                   | Acceptance switched off for cut rounds and dead drivers (6.4)                                                                     |
| 5. CRLF vouch writes two rows                                                                 | Both line-ending forms in checks A and gate shas (6.3, 6.5)                                                                       |
| 6. Takeover gate stops missing; wrong citation                                                | Added; citations fixed (6.5)                                                                                                      |
| 7. Top-level `.venv` would go unhashed                                                        | Only below a skill folder (6.8)                                                                                                   |
| 8. `continue` re-based `outside_chain` only                                                   | Also `fingerprints` (6.7 step 6)                                                                                                  |
| Q2. Claude stop sessions could pass `--accept-outside`                                        | Flag replaced by the dialog (Carl)                                                                                                |
| Q6. `.venv` cost                                                                              | Path, size and time fingerprint (Carl)                                                                                            |
| Q7. `outside_allow.txt` readable by stop sessions                                             | Dropped: row numbers and counts only; paths only in the dialog                                                                    |
| Q8. Harness stop already naming outside labels                                                | Today's path (6.7)                                                                                                                |
