# Stage 2: the spec's open facts (section 9), checked 2026-10-30

Probes ran from a Git Bash call in a Claude Code session, Claude probes on Haiku, in the session scratchpad. Fact 5
(OpenLLM rate behaviour with 3 sessions) is measured in the trial.

## Fact 1: a `claude -p` session can be resumed — PASS

- Command: `env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT claude -p "<prompt>" --model haiku --output-format
stream-json --verbose < /dev/null`, then the same with `--resume <session_id>` from the same folder.
- Observed: the resumed call answered from the first call's context. `session_id` is in the `system/init` line and
  in the `result` line, and it is unchanged after `--resume`.
- Consequence: none; `parse_stream` may take the id from either line.

## Fact 4: global configuration loads in `claude -p` — PASS, with a fixed cost

- `system/init` lists `tools` (36, including PowerShell and the deferred tools), `mcp_servers` (5 claude.ai
  servers), `slash_commands` (90), `skills` (55), `agents` (5), `plugins` (5, including superpowers).
- Overhead per fresh call: input 2 + cache write 34,102 tokens (Haiku; the system prompt and tool list). A resumed
  call reads that cache instead (cache read 34,102, cache write 76).
- Consequence: kept as decided (the egress guard hook lives in user settings). Counted as a cost per Claude call.

## Fact 2: `OPENCODE_CONFIG` merges with the global config — PASS

- `OPENCODE_CONFIG=relay/config/oc_relay.json opencode run --model scilifelab/Qwen/Qwen3.8-27B "Read pn.txt and
reply with its content." < /dev/null`, with `pn.txt` holding one synthetic, Luhn-valid personnummer.
- Observed: the reply named the data guard block and not the number; `STATE\guard\oc_data_guard.log` gained a row
  `tool read, reason personnummer`. The global data guard plugin still loads.
- A read of `../parent.txt` was refused by `external_directory` ("blocked by your configured permission rules").
  Qwen then listed the parent folder with `ls ..` through its shell: `external_directory` does not cover bash, as
  spec 6.11 already records. Qwen declined to read the file through the shell; nothing stops it from doing so.
  The outside-world checks and TEMP/TMP/R_LIBS redirection remain the containment, as designed.

## Fact 3: the reviewer on a copy of a governed project — PASS, with relay-side additions

Setup as Task 4: BiancaTransfer cloned at HEAD (`00423ab`) into `run\review` (`--no-hardlinks --no-checkout`,
detached checkout, origin removed); `run\packet\DIFF.txt`; Haiku `claude -p` started in `run\packet` with
`--add-dir run\review --tools Read,Grep,Glob --permission-mode dontAsk`.

1. **The egress guard hook fails closed in a child `claude` started from this Git Bash environment.** Every Read,
   including the packet's own `DIFF.txt`, was refused with "PreToolUse:Read hook error: ... blocking because Git
   Bash wasn't found". With `CLAUDE_CODE_GIT_BASH_PATH=%LOCALAPPDATA%\Programs\Git\bin\bash.exe` in the child's
   environment the hook ran normally. Consequence: `child_env()` sets this variable for every program. A broken
   hook's message contains `hook error` and `failed; blocking because`; the guard's own refusals also start with
   `PreToolUse:<tool> hook error` but contain `BLOCKED by llm-egress-guard [<rule>]`. A stream with a `hook error`
   that is _not_ a guard refusal is a harness error, never a review; guard refusals are counted, not stops.
2. **First probe was in an exempt folder.** The first probes ran in the session scratchpad under
   `AppData\Local\Temp\claude`, which is in the policy's `allow_paths` (every rule skipped), so they said nothing
   about the guard. Repeated with the clone in `%LOCALAPPDATA%\llm-relay-work\_facts\run\review` (not exempt; the
   real `WORK`): `DIFF.txt`, `README.md`, `src/config.R` readable; `CLAUDE.md`, `devel/README.md` and a Grep on
   `devel` refused by the guard (`R4/outside-push-dirs`). The guard finds the project from the target path
   (`llm-egress-guard.js:421-427, 743-755`), so the clone is governed whatever the working folder. Note: the source
   BiancaTransfer working copy itself is exempt in `allow_paths` (Carl's recorded decision: a template); the
   exemption is keyed on that path, so clones are not exempt.
   **Gap the guard leaves:** a whole-tree Grep (`files_with_matches`) and Glob on the clone root were allowed and
   listed `devel/`, `scenario/` and `CLAUDE.md`: the guard checks the search path, not each match. Consequence: the
   relay adds its own deny rules. For a review tree that holds `sync.conf`, every review and plan-review call passes
   `--disallowedTools "Read(<review>/<entry>/**)"` (and `Read(<review>/<file>)` for top-level files) for each
   top-level entry that is neither in `push_dirs` nor in the guard's exception list (`.gitignore`, `.gitattributes`,
   `sync.conf`, `readme.md`, `.claude`; case-insensitive), plus `.git`. Verified (in the exempt scratchpad, so the
   effect is Claude's own permission rules): with those deny rules, Read, Grep and Glob on `devel` were refused, a
   whole-tree Grep returned only `doc/` matches, a whole-tree Glob only `README.md` and `doc/`; `DIFF.txt` and
   `src/config.R` stayed readable.
3. **`--allowedTools Read,Grep,Glob` opens the whole disk.** With bare allow rules a reviewer could read any file
   the guard's universal floor permits. With no `--allowedTools` at all, under `dontAsk`, reads of the packet
   (working folder) and the `--add-dir` tree succeed and reads elsewhere (`Dev\llm-relay\README.md`, Grep, Glob)
   were refused. Consequence: review calls pass no `--allowedTools`.

- Path form that works in permission rules: `//c/Users/.../review/devel/**` (POSIX form with a leading `//`).
- Fingerprints (sha256, source against clone): `src/tests/test_name_gate.R`, `doc/DECISIONS.md`,
  `doc/identifiers.tsv` all EQUAL. Vouches made in the source carry over by fingerprint (decision 15).
- `claude --help` (2.1.312) has `--setting-sources <sources>` and `--strict-mcp-config`: relay calls pass
  `--setting-sources user` (the egress hook lives in user settings; project settings in a workspace's `.claude\`
  are not loaded) and `--strict-mcp-config` (no MCP servers).

## Step 5b: predicted gate stops (guard audit, counts only)

| clone                    | folder                               | files | blocked | container | unreadable | shape     |
| ------------------------ | ------------------------------------ | ----- | ------- | --------- | ---------- | --------- |
| BiancaTransfer `00423ab` | devel                                | 11    | 1       | 0         | 0          | id_list   |
|                          | doc                                  | 12    | 2       | 0         | 0          | group_num |
|                          | src                                  | 31    | 1       | 0         | 0          | id_list   |
|                          | top level, .githooks, scenario       | 12    | 0       | 0         | 0          |           |
| MUVAR `8ae1ebd`          | data                                 | 4     | 0       | 4         | 0          |           |
|                          | tests                                | 54    | 0       | 1         | 0          |           |
|                          | inst                                 | 2     | 0       | 0         | 2          |           |
|                          | others (R, man, dev, .planning, ...) | 188   | 0       | 0         | 0          |           |

- BiancaTransfer: the three known fixtures plus one `devel` file, as expected. Each stops both BiancaTransfer runs
  at the workspace gate until Carl vouches it.
- MUVAR: no identifier hits, but the plan's gate counts a data container as a hit (Task 6), so the 5 containers
  (4 in `data`, 1 in `tests`) stop the MUVAR run until vouched. The 2 unreadable files are counted, not stops.

## Fact 6: a detached start survives the launching call — PASS (half)

- `powershell -NoProfile -Command "Start-Process -FilePath <Rscript.exe> -ArgumentList '-e','\"Sys.sleep(90);
writeLines(...)\"' -WindowStyle Hidden"` from a Bash tool call; the call returned at once (rc 0).
- `alive.txt` existed 104 s later. `CLAUDE_CODE_DISABLE_BG_SHELL_PRESSURE_REAP` is unset in this session; the
  launching call did not wait for or kill the process. Whether ending the Claude session kills it is not known yet.
- Surviving the end of the Claude session is checked in the dry run (Task 15).

## Fact 7: the takeover allowlist — PASS

- `~/.claude/settings.json` allow rules: `Bash(npx gsd-core *)`, `Read(.planning/*)`, `Edit(.planning/*)`,
  `Read(STATE.md)`, `Edit(STATE.md)`. Only the first is a shell rule. `qwentin guard override` is a **deny** rule
  there (the plan called it an allow rule); it needs no handling. `defaultMode` is `auto`; `--permission-mode
dontAsk` overrides it.
- Command: `claude -p ... --permission-mode dontAsk --tools Read,Grep,Glob,Edit,Write,Bash --allowedTools Read Grep
Glob "Edit(//c/<ws>/**)" "Write(//c/<ws>/**)" "Bash(Rscript:*)" "Bash(git:*)" --disallowedTools "Bash(npx
gsd-core *)"`, started in the workspace.
- Observed: `Rscript -e "cat(1)"` OK, `git status` OK, the edit inside the workspace OK; `node -e`, `powershell
-Command`, `npx gsd-core --version`, `Rscript ... && node ...` and a Write outside the workspace DENIED (all five
  in `permission_denials`).
- Working forms for Task 8, verbatim (`<ws>` = the workspace path in `//c/...` form):
  - `SONNET_ALLOWED`: `Edit(<ws>/**)`, `Write(<ws>/**)`, `Bash(Rscript:*)`, `Bash(git:*)`. No bare `Read`,
    `Grep` or `Glob`: reads inside the working folder need no rule (fact 3, point 3), and a bare rule would open
    the whole disk.
  - `SONNET_DISALLOWED`: every `Bash(...)` and `PowerShell(...)` rule in `permissions.allow` of
    `~/.claude/settings.json`, read at call time (today: `Bash(npx gsd-core *)`).
- Residual risk, as decided (decision 13): `Rscript -e` and `git` can each start other programs and reach the
  network (`git -c alias.x='!cmd'`, `git push https://...`), and `git log -p` in the workspace shows the source
  repo's history, which the workspace gate did not scan.

## Dry run (Task 15, 2026-11-05)

Live checks from `SDD\rulings.md` ("Task 14", "Tasks 15-16", "Task 15 live checks added by the final fix").

### Toy run 1: `toy-trim-20261105-1312`

- Started by Carl from a plain PowerShell terminal (not from a Claude Code session): `Rscript relay.R start
stage2\briefs\toy.md`, 12:12:28Z. Two harmless warnings: Carl's `~/.Rprofile` (R's HOME, OneDrive Documents)
  lacks a trailing newline.
- PASS: `status` right after the start shows `driver=running` (step `gate_ws`); driver pid 37248 in `driver.log`.
- PASS: the driver survives closing the launching PowerShell window (`status` from a new terminal: `driver=running`).
- Fixed on Carl's request: final CRLF appended to `OneDrive...\Documents\.Rprofile` (86 -> 88 bytes); `Rscript`
  no longer warns. Not in the relay's fingerprints (the warn tier hashes `USERPROFILE\.Rprofile`, which does not
  exist).
- Timing: `gate_ws` took 7 min (12:12:29 -> 12:19:27Z) on a 3-file repo; plan round prompt 12:21, done 12:33:43;
  plan review approved 12:34:54. Where the gate's time goes: not yet looked at.
- **FAIL (false stop): `outside` stop at 12:41:07Z** before `qwen-implement-1`, "Cause: relay", changed:
  `claude_skills`. The only files under `~/.claude/skills` changed after the run started are Claude Code's own
  skill-sync bookkeeping in `skills\synced\<org>_<user>\`: `.last-complete-round` (content: a fresh UUID plus
  `cli,sdk-cli`) and `manifest.json`, rewritten again at 15:00:49 local with no run active. `sdk-cli` suggests
  `claude -p` calls sync too, so the relay's own review call (12:33-12:34Z) likely triggered it (not proven: the
  13:3x timestamps were overwritten). The stop tier hashes the whole skills folder by content (`tree_fp`), so every
  sync round stops a run. Snapshot of all 264 skill-file hashes at 15:05 local kept in the session scratchpad to see
  what one sync round changes. Must be fixed before the trial.
  Carl's decision (2026-11-05): the stop tier leaves out only the sync bookkeeping under `skills\synced\`
  (`.last-complete-round`, `manifest.json`, `.bucket-*`) and keeps every skill file; first confirm with the snapshot
  that one sync round changes nothing else. Fixed after toy run 1 ends (relay code is in the stop tier), through a task
  review. Carl continued the run after this stop.
- Follow-up evidence (20:5x local, no run active): against the 15:05 snapshot, `.last-complete-round` and
  `manifest.json` were rewritten (15:00, 20:56) with **identical content**; one test `claude -p --model haiku` call did
  not touch them. So what changed at 13:3x is still unknown. New: `synced\...\docx\scripts\office\helpers\__pycache__\
__init__.cpython-313.pyc` was **added** at 15:44 (a session ran the docx skill's Python); that alone would stop a
  run. `manifest.json` holds each skill's name and description (`lastUpdated` + `skills[]`), so ignoring it whole would
  leave skill descriptions unwatched.
- **Fixed (dry-run fix 1, commits 155c9f8, b48f734; reviewed Opus · xhigh, re-review clean; full suite exit 0):**
  `claude_skills` leaves out only `synced/<folder>/.last-complete-round` and `synced/.bucket-<name>`, and hashes
  `synced/<folder>/manifest.json` without its top-level `lastUpdated` (parsed with `jsonlite::parse_json`, which never
  opens a path). Python caches stay watched: Carl chose the safer option and `PYTHONDONTWRITEBYTECODE=1` is now in the
  `env` block of `~/.claude/settings.json` (Claude Code's commands see it), because a planted `.pyc` was shown to run
  while the `.py` stayed unchanged.
- Toy run 1 ended `done` at 14:31:14Z (ping 15:31 local): plan approved first time, code review `needs_fixes` (vector
  `trim` message printed `got 0.10.2`), one fix round, re-review approved. **The `NA` stop-and-ask never fired, and
  correctly so**: the change never touches `x`; Qwen's plan, the plan review and the code review all say so. So the
  `carl` stop path (briefing, backup resume line, answer, `continue`) is **not yet exercised**.
- From `runs.tsv` and the logs: 3 Qwen calls (plan 431 s, implement 116 s, fix 281 s), each rc 0, `finish=stop`,
  `outside=0`, `guard_blocks=0`; 3 Opus reviews (34-51 s), rc 0. PASS: opencode authenticated and ran (HOME and auth
  found). PASS: opencode's tool-call lines are on **stderr** (`qwen-*.err`: `→ Read ...`, `$ <command>`, ANSI colour
  codes); Qwen's shell commands are PowerShell. PASS: `base_rules\.git` did not stop the run. Not yet shown: that the
  data guard is loaded (needs a planted identifier), a killed call's exit code and `finish`.
- Session-log format (the nine Task 13 assumptions; evidence in `SDD\dryrun-sessionlog-check.md`, checked by a
  Sonnet subagent, point 5 re-checked by the controller): 1-4 and 9 CONFIRMED (usage deduplicated from the logs equals
  runs.tsv exactly for all three reviews; Read results are inline with line-number prefixes, so `reread_est` runs
  ~4% high). **5 DIFFERS**: a session started after `/clear` has a non-meta user line `<command-name>/clear...` before
  the pasted prompt; `profile.R:152` takes it as `first_text`, so a relay-caused discussion gets cause `unknown` and is
  not counted (5 of 6 interactive logs start this way). **6 DIFFERS in counting**: subagent logs live in
  `<session>/subagents/agent-<id>.jsonl` (`isSidechain: true`, parent's `sessionId`); the parent file holds none of
  their usage; profile.R treats each as its own session of unknown cause, so a discussion's subagent tokens are not
  counted with it. 7 (`--resume`/`--continue`) and 8 (`relay.R start` from a Claude tool call) not checkable yet:
  toy run 2. Both differences bias the quota headline low; fix before the trial (dry-run fix 2).

### Toy run 2: `toy-na-20261105-2242` (brief `toy-na`, forces the `NA` question)

- Started by a fresh Claude Code session through its **Bash tool** (Git Bash): `Rscript relay.R start
stage2/briefs/toy-na.md`, no errors; Carl then closed that session (`exit`).
- PASS (Fact 6, Claude half; Task 14 "started from Claude Code's Bash tool survives the session ending"): after the
  session ended, `status` shows `driver=running` (step `gate_ws`).
- Session-log point 8 CONFIRMED: the starting session's log (`21b15ae8-....jsonl`) holds the Bash result line
  `run id: toy-na-20261105-2242`, so profile.R will class that session as the run's `interview` (`ran_start`).
- `gate_ws` took 7 min again (21:42:12 to 21:49:16 UTC), as in run 1.
- Stop `outside` on `claude_skills` at 22:49 local, `outside_before` of `qwen-plan-1`, so Qwen had not started: a
  **real** change, not a false stop. Another of Carl's Claude Code sessions was building a skill inside the skills
  folder (`~/.claude/skills/review-core/`: git commits, test logs, written 22:25 to past 01:14). Separately, at
  00:13 a claude.ai skill sync replaced the content of the synced `docx`, `pptx` and `xlsx` skills (SKILL.md and
  scripts changed, old `.pyc` files removed), which would also stop a run. Consequence: building a skill under
  `~/.claude/skills` while a run is active stops the run at its next check; upstream skill updates do too (rare).
- Carl continued at 09:02 local; Qwen's plan took 41 min (08:02:06 to 08:43:03 UTC); the plan review stopped
  `carl` at 09:49 with the `NA` question (`briefings/02-carl.md`, reviewer recommends "error").
- PASS: Carl found the `carl` briefing clear without unpacking. Flaw: the line "Cause: anyway" appears twice and
  means nothing to a reader (once in the header, once after the reviewer's briefing).
- PASS: the backup resume line works (PowerShell, from `packet\`): the reviewer's session opened as a fork, Carl asked
  a question, it remembered the review.
- Session-log point 7: `claude --resume <id> --fork-session` writes a **new** session file
  (`77f397b3-....jsonl`, 248870 bytes) in the same project folder as the reviewer's
  (`projects\C--Users-carbr446-AppData-Local-llm-relay-work-toy-na-20261105-2242-packet\`); the original
  `03c62524-....jsonl` is unchanged (SHA-256 and size identical before and after); `packet\` gains no files. The
  folder also holds an empty `memory\` (created 09:48 by the reviewer's session).
- PASS: answering through the briefing's starting prompt. A fresh session (`llm-relay-dc`) discussed the question with
  Carl, wrote `spec/spec-v2.md` and `answers/answer-02.md`, and ran `relay continue` (exit 0; running, step
  `plan_review`, about 11:12 UTC). Carl's answer was neither prepared branch: drop `NA` with a loud `warning()` that
  gives the count, and an error when all values are `NA`.
- Finding (Qwen): `packet/REPORT.md` said its base-R claims were "verified in R", and all three were wrong (checked
  by the helper session in R 4.6.1): `mean(c(1,2,4,100), trim = 0.1)` is 26.75, not 27; `mean(numeric(0), trim = 0.1)`
  is `NaN` with no error; `mean(numeric(0), trim = 0)` is `NaN` with no warning. The Opus reviewer cannot run R and
  did not catch them. So a "verified" claim in a Qwen report is not evidence; the scripted test run is.
- Second `outside` stop (`briefings/03-outside.md`, 12:20 local, before the `answer-1` Claude call): `claude_settings`
  and `claude_skills`. Not Qwen (no Qwen round since 08:43 UTC). The `review-core` session was again working inside
  `~/.claude/skills`, `sdd-local\SKILL.md` was edited, and `settings.json` changed (what changed cannot be told:
  the relay keeps only a fingerprint). After a `carl` stop, `continue` does not re-record the chain, so anything
  changed since the last clean comparison (here 08:49 UTC) counts. At Carl's request the `review-core` session moved
  its development to `Dev\review-core`.
- Incident during that move (not caused by the relay): the move (`robocopy /E /MOVE` on the old skills folder)
  followed renv's junctions in `review-core\R\renv\library` and moved the contents of 24 packages out of the shared
  renv cache (`%LOCALAPPDATA%\R\cache\R\renv\cache\v5`) at 14:44. llm-relay and `parley/eval` could no longer load
  jsonlite and the others; `relay status` showed "state unreadable" and `relay continue` exited 2 without starting
  anything. Repaired with Carl's OK: the 24 folders were copied back from the moved files (same versions, same file
  counts); both projects load all 24 and `renv::status()` is clean in both. Lesson for any session: never
  move or delete a folder that holds an renv library with a tool that follows junctions.
- After the restart: plan review asked for a plan revision (13:56 UTC), Qwen revised (to 14:08), the review
  asked for fixes (14:11). Third `outside` stop (`briefings/04-outside.md`, 15:18 local, before `qwen-revise-2`):
  `claude_skills`. Cause: the Assistant repo's session committed a change to `skills/qwentin-tree/SKILL.md` at 15:10
  (907f9d6) and installed it into `~/.claude/skills/qwentin-tree/` (byte-identical to the repo copy). Not Qwen: its
  last round had ended at 15:08 local with a clean check. Pattern so far: in one day, three stops from Carl's own
  sessions changing skills or settings; none from Qwen.
- Restarted by this session at 16:46 local (continue logged 15:53:58 UTC, after about 7 min). Then plan revisions 2
  and 3 (about 25-30 min of Qwen each) and reviews 3 and 4, each `needs_fixes`; at 16:49 UTC the run stopped
  `ceiling` (`briefings/05-ceiling.md`: plan-revision ceiling of 3 reached, 2.4 h of working time).
  - The reviews converge rather than circle; each round finds new, smaller things. Review 2: two minors (subset on every
    call, wrong source citation). Review 3: two minors (statements credited to Carl that cannot be traced, a
    misleading test name). Review 4: one Important (test 9 cannot tell the two trim rules apart).
  - Minor-only reviews (2 and 3) still returned `needs_fixes`, and each cost a full Qwen revision (about 25-30 min).
    On a toy task, this used up the revision ceiling.
  - Reviewer error: review 3's Notes proposed `trim_mean(c(1,2,3,4,100, NA x 5), trim = 0.2)` as a test that separates
    the trim rules, but both rules give 3 there. Qwen adopted it, and review 4 caught it (and proposed `trim = 0.1`, 22
    vs 3, checked by hand here). One revision round partly came from the reviewer's own wrong example.
  - Qwen again wrote a false "Verified in R 4.6.1 … would give 3.5" (PLAN.md and REPORT.md). That makes two false
    "verified in R" claims in one run.
- Running `relay continue` from the Claude Code PowerShell tool with its output piped (`2>&1 | Select-String`) kept the
  tool's background task open until the driver exited (the notification came at 17:49, when the run stopped). A
  command without the pipe returned once the driver had started. The detached driver probably inherits the pipe
  handle (hypothesis). It does no harm to the run, but use the plain command.
- `relay continue` itself took 7 min (14:48:39 to 14:55:27 local) before the driver started, the same as `gate_ws`
  in both runs: the slow part is probably the outside-world fingerprinting, not the workspace build (hypothesis;
  to time when investigating `gate_ws`).
  - Supporting evidence: after the ceiling stop (no outside fingerprints re-taken), `continue` took about 1 min
    (started about 19:18:30, resumed 19:19:39 UTC, driver up 19:19:41).
- Ceiling stop answered at 20:18 local: Carl chose one more plan revision. `answers/answer-05.md` points Qwen at the
  plan-4 test 9 fix; continued by this session with the plain command, which returned once the driver was up.
- **Run 2 ended `done`** at 19:49:28 UTC. Revision 4 took 22 min; plan review 5 approved; Qwen implemented in about
  4 min; the first code review approved with no findings; tests 12 passed, 0 failed (start: 3/0). The test that
  separates the two trim rules (22 vs 3) is in. `06-done.md` is clear; it points to spec-v2 as a change to take into
  the real repo.
  - SUMMARY: plan revisions 4, fix rounds 0, 94 changed lines; Claude counted 1.54M Sonnet-equivalent tokens
    (7 relay calls, Opus 665k); Qwen 6 calls, 51 turns; active 2.86 h of 22.1 h; 5 stop briefings, 3 of them
    `outside`. All 3 outside stops say "cause relay", but they came from Carl's own sessions (see above): the
    briefing cannot tell a relay-caused change from Carl's own work, so the count overstates what the relay cost him.
  - Finding (profile.R): "discussions of unknown cause" logs 96.9M tokens over 6 sessions, mostly this controller
    session (506a3657, 32.9M cache read), which is not a discussion of a briefing. Carl's fork from the `02-carl`
    backup resume line (77f397b3) is also "unknown", not tied to briefing 02 (hypothesis: a fork's first message is
    the copied review prompt, which names no briefing). Two Sonnet sub-agent logs are listed too (whose, not checked).
    Logged, not counted, so the headline is unaffected; check against dry-run fix 2 (profile.R points 5 and 6).
  - The one outside warning: the Claude Code plugins folder changed during a plan-revision round (warn tier; the code
    review noted it). Not from Qwen's round, as with the stops (hypothesis: a plugin update in another session).
  - Qwen's REPORT said the repo `SPEC.md` already has the "Decided" section; it does not (the reviewer checked). Third
    false factual claim by Qwen in this run, caught each time by Opus.
- **Check (d): PASS.** The reviewer session file `03c62524` was changed only by the relay's own answer call: its first
  238420 bytes still hash to the saved SHA-256, and all 29 appended lines are from 13:55:58 to 13:56:40 UTC, the
  `answer-1` call (runs.tsv, same session id, 44 s). Carl's fork (77f397b3) and the gap 11:15 to 13:55 UTC changed
  nothing. Later reviews ran as new sessions (50b5cdea, a20ad267, 85250e00, bb0e6d13, 7abd32ed).
- Check (d), part 1: the reviewer's session file was still unchanged (same SHA-256) after `continue`, at about 11:15
  UTC. The answer resume had not yet written anything there; check again when the run ends.

- `claude -p` prints: "this sign-in ends between 2026-11-08 and 2026-11-11 ... use claude setup-token for unattended
  jobs". Relay review calls after that date fail unless Carl renews or sets up a token.
- Not covered by this run: surviving the end of a **Claude Code** session (Fact 6, and Task 14's "started from Claude
  Code's Bash tool"); moved to toy run 2.
