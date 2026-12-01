# llm-relay Stage 2: design

Date: 2026-10-29. Author: Claude (Opus 5.5) with Carl Brunius. Status: draft for Carl's approval.
Context: `NOTES.md` (state, Carl's earlier decisions), `routing/ROUTING.md` (sensitivity classes),
`%LOCALAPPDATA%\lms-tools\multiagent\stage1\RESULTS.md` (Stage 1 result and harness problems).
Below, `LT` = `%LOCALAPPDATA%\lms-tools`, `WORK` = `%LOCALAPPDATA%\llm-relay-work`.

## 1. Intent

Carl's time in development work goes into reasoning, not code: reading specs, finding where the reasoning went
wrong, testing on data, and method discussions (theory, the how and the why). Code is left to the models. Claude
quota is the binding resource.

Stage 1 showed that Qwen3.8 (OpenLLM, free) implementing and Opus reviewing costs 4-21% of the Claude tokens of a
Claude-only baseline at near-equal quality, but 7-10x the wall time, and that it must be orchestrated by a script,
not a Claude session (22.6M tokens otherwise).

Stage 2 builds **llm-relay**: a script that runs a development task headless, in the background, through spec,
plan and implementation, with Qwen drafting and coding and Opus reviewing each stage. Routine defects loop
between Qwen and Opus without Carl. What needs Carl (a method question, a project fact only he knows, a surprise
that changes the spec) stops that task and reaches him as a short briefing he can take straight into an Opus
session.

Two facts shape everything (evidence: scratchpad analyses of 2026-10-29, summarised in section 12):

- **The stages loop.** Specs and plans are revised after implementation starts in most of Carl's repos (in 22 of
  23 sessions that edited both docs and code, docs were edited again after code edits began). Backing up from
  implementation to plan, sometimes to spec, is the normal path, not an error.
- **Carl's value is at checkpoints, and comprehension costs him more than detection.** His corrections that
  mattered came at the spec stage and when results arrived, and most rested on facts only he had. Dense,
  acronym-heavy text costs him repeated round trips; he does not read plans.

Long-term direction (Carl, 2026-10-29; not built now): most of Carl's projects, the governed ones included, should be
handled as sensitive, and an opencode **triage front door** becomes his main entry point: Qwen looks at material
Claude may not see, decides per task whether it (or a question in it) can go to Claude, and hands it over cleanly
when it can. Stage 2 must not rule this out.

## 2. Goals, non-goals, anti-goals

**Goals (Stage 2)**

1. A fixed R script runs one task headless from a task brief: plan -> plan review -> implementation -> scripted
   checks -> Opus review -> fix rounds -> done, with loops back to the plan, and stops for Carl when needed.
2. Carl starts work where he already works (Claude Code), not in opencode, and never waits on Qwen.
3. A surprise reaches Carl as a self-contained, plain-language briefing with a ping.
4. One handover format moves a task between the relay, Carl, and a Claude session in any direction.
5. A send gate makes sure only permitted content reaches Claude.
6. The Stage 1 harness problems are fixed.
7. The 3 accepted trial tasks run side by side and are measured on Carl's profile.

**Non-goals (this stage)**: blinding for class (b); Qwen classifying packets; the opencode triage front door;
results-stage loops (Carl running code on Bianca and pasting output back); review of Jonas H's PRs; cross-model
second opinions (Gemini, Perplexity); Python tasks; anything run on Bianca.

**Anti-goals** (would be failure even if it technically works):

- Carl ends up sitting in opencode waiting on Qwen, or driving the pipeline by hand (today about half his turns).
- A Qwen patch over a real design problem passes because nobody flagged it.
- A briefing Carl must ask to have unpacked.
- Anything sensitive reaches Claude, or anything personal reaches any model.
- The relay orchestrated from inside a Claude session.
- Claude token use at or above the baseline (Carl's only outright stop).

## 3. Decisions already made (do not reopen)

From `NOTES.md` "Decisions by the user": reviewer = Opus high, no OpenLLM reviewer; pipeline = Qwen implements ->
scripted checks -> Opus review -> at most 2 Qwen fix rounds each with an Opus re-review -> Sonnet takes over;
"Qwen may ask for more review, never less"; orchestration by a script; Claude never runs in parallel; OpenLLM max
60 requests/min per user; the routing table; governance answers; personal data stopped by a deterministic local
check before any model; trial tasks (section 10); throwaway workspaces copied from each repo, Carl decides
afterwards what to keep; success = Claude quota first, profiled on quota, quality, speed incl. parallel
throughput, Carl's effort and governance gain.

## 4. Decisions from the interview (2026-10-29)

Build now:

1. **Scope covers spec, plan and implementation**, with loops between them; plan <-> implementation is the main
   loop. A results stage is kept open for later.
2. **Front door: a script with thin entry points (option C).** The core is a plain command; Claude Code and
   opencode each get a tiny command that only starts it.
3. **New work begins with a short Opus interview session** in Claude Code. It interviews Carl for the facts only he
   has, writes the spec and the task brief, starts the relay and ends. Carl: "during testing we'll see if it hits
   the spot".
4. **Surprises reach Carl as a briefing plus a ping (mechanism i)**, with a command to resume the reviewer's own
   session as a backup line (mechanism ii). Discussing them with Qwen (mechanism iii) is out: Carl does not trust
   Qwen to manage this.
5. **Plan changes during implementation: Qwen revises, Opus checks.** Carl is pulled in only when Opus flags that a
   change touches the spec or the method. A spec change always goes to Carl.
6. **Class (a) packets go to Claude without asking.**
7. **The 3 trial tasks run side by side**; Claude calls are queued, one at a time.
8. **Baseline: imputed, as in Stage 1**; no extra Claude-only runs.
9. **The core is written in R.** (For Stage 2. The runner moves off R after the Stage 2 trial; see "Route,
   delegate, run" below.)
10. **Each task chooses a lane**: the relay (slow, cheap, background) or Claude directly (fast, uses quota). A relay
    task can be pulled into Claude at any time through a handover.
11. **Fix rounds start again after a revised plan.** The cap of 2 Qwen fix rounds counts per plan version: once Opus
    approves a revised plan, the count restarts. Bounded by the plan-revision ceiling and the wall-time ceiling.
12. **What counts as Claude cost** (Carl's objection, Claude's corrected recommendation, accepted): the relay is
    judged against doing the same task in Claude alone, so only cost that differs between the two lanes counts.
    The interview session and genuine method or project-fact discussions happen in both lanes: logged, not
    counted. Counted: every relay call, plus discussion sessions the relay caused (a gate stop, a check failure
    reaching Carl, a Sonnet-takeover failure, a false alarm from Qwen's work), plus the re-reading overhead of a
    fresh discussion session (reading brief, plan, diff that a Claude-only session would already hold). Each
    briefing is tagged "would have happened anyway" or "caused by the relay".
13. **Sonnet takeover runs with an allowlist**, not `bypassPermissions` and not without a shell: edits inside the
    workspace, shell only `Rscript` and `git`, Carl's egress guard hook still loaded, and Qwen's containment
    (TEMP, R library, outside-world checks). Accepted knowing the allowlist limits which programs run, not what R
    does once it runs.
14. **BiancaTransfer audit paths may be shown to Claude** (logged in `decisions.tsv`): the repo holds only
    synthetic test data by design; its guard hits are detection fixtures.
15. **Vouches follow content** (Carl chose this; the guard already does it, `guard/oc_data_guard.js:40-60`, so no
    guard change). Before the trial, Carl vouches BiancaTransfer's flagged files (`src/tests/test_name_gate.R`,
    `doc/DECISIONS.md`, `doc/identifiers.tsv`) once with `/vouch` in opencode in the source repo; unmodified copies
    in workspaces are then vouched by fingerprint. The relay's gate applies the same rule: a packet file, or a
    diff hunk of a file, whose content fingerprint is vouched is not a hit.

Keep the door open (must not be ruled out; nothing built):

- The **opencode triage front door** as Carl's eventual main entry point (section 1).
- **Blinding for class (b)**, postponed by Carl. Design note for when it is built: a project's class is a
  **default for its packets, not a floor**. A packet may be classed lower than its project (Carl's example: a
  general question on multiple testing across several families of tests, asked in a sensitive project, is class
  (a)). Raising a class is always allowed; lowering below the project default is the risky direction and needs a
  check no model performs. Claude's suggestion, not settled: Qwen proposes, Carl confirms with one click after
  seeing the packet, logged in `decisions.tsv`.
- Qwen classifying packets into (a)/(b)/(c) (decided 2026-10-28, not built).
- Results-stage loops, PR review of Jonas H's work, cross-model second opinions.
- **Route, delegate, run: three roles kept apart** (Carl, 2026-11-05; from `NOTES-orchestrator.md` and the
  November 2026 flash talk "Orchestrating Claude and OpenLLM").
  - _Route_: an opencode router (Qwen on OpenLLM, or a local model) proposes a task's sensitivity class, Carl
    confirms it, and the router starts a lane: the relay for work that isn't sensitive, Qwen with Carl reviewing for
    unpublished work, no model for personal data. Its job ends there; it never runs a lane's loop.
  - _Delegate_: the orchestration proper. Claude decides what is built and which agent does what, writes or checks
    the briefs and plans, and reviews the results; Qwen types. This holds whoever gave Claude the task (Carl or the
    router).
  - _Run_: a script, the runner (this relay), carries the handovers between steps as paths and statuses, never
    contents, and applies the loop's fixed rules: exit codes, review verdicts, round counts, stops for Carl. It
    makes no judgment calls and spends no model quota. It moves off R after the Stage 2 trial.
  - To evaluate: how opencode starts headless agents (`opencode run`, its subagents) for the router.

Out of scope: discussing surprises with Qwen; running anything on Bianca.

## 5. Shape

```
 Carl in Claude Code                      Carl in opencode (later: triage)
   short Opus interview session             /relay command
   -> spec + task brief                     -> task brief
          \                                   /
           +----------> relay start <brief> <----------+   (also from a plain terminal)
                              |
                    llm-relay core (R, headless, one process per task)
                              |
        send gate --- plan (Qwen) --- plan review (Opus)
            |              ^                 |
            |              |  plan revision  v
            |              +------- implement (Qwen) --> scripted checks --> review (Opus)
            |                                   ^                               |
            |                                   +----- fix round (Qwen) <-------+  defects
            |                                                                   |
            |                      Sonnet takes over after 2 fix rounds <-------+
            v                                                                   |
     refuse (b)/(c)/(d) ------------------> briefing + ping to Carl <-----------+  question / spec change
                                                   |
                                 Carl: fresh Opus session (starting prompt) or resume the reviewer
                                 -> answer written to the run folder -> relay continue <run>
```

## 6. Components

### 6.1 Entry points

- **Core command**: `Rscript <llm-relay>/relay.R <subcommand>` with `start <brief>`, `continue <run>`,
  `status [run]`, `handover <run>` (stop and write a handover for Claude), `stop <run>`. `start` launches the run
  detached and returns at once.
- **Claude Code**: a skill (working name `relay-start`) for the short Opus interview: it follows the interview
  method of Carl's `sdd-local` skill (restate, sweep, filter, ask), writes the spec and the task brief, runs
  `relay start`, tells Carl the run id and ends. It never polls or orchestrates the run afterwards.
- **opencode**: a command file `~/.config/opencode/commands/relay.md` that runs `relay start <brief>` (the
  `!`cmd``form, as verified for`/vouch`) on a brief that already exists (written by Carl or by the interview
session). Qwen never writes the brief's `class`. "Review what I have in opencode" is not an entry point yet; it
  belongs to the triage front door. _(Claude's call.)_
- `relay start` launches the run fully detached (PowerShell `Start-Process`, output redirected), so the run
  survives the session that started it ending (to verify, section 9).
- For the trial, Claude writes the 3 task briefs from the existing task specs; Carl glances over them.

### 6.2 Task brief

A Markdown file with a short header of `key: value` lines, then free text. Fields:
`id`, `repo` (source repo path), `base` (commit), `class` (only `a` accepted in Stage 2), `spec` (path in the
repo, or "below"), `plan_stage` (`yes`/`no`), `test_command`, `lane` (`relay`), and free-text sections: goal,
done when, out of scope, stop and ask (situations where Qwen must stop and ask, e.g. T-11's choice).
The brief is the only input the core needs; whichever front door wrote it does not matter to the core.

### 6.3 Run folder and workspace

One run folder per task: `WORK\<run-id>\` holding

- `ws\`: the workspace Qwen works in, a copy of `repo` at `base`;
- `review\`: a separate snapshot repo the reviewer reads (as Stage 1: one commit per round, plus `.review\BRIEF.md`,
  `REPORT.md`, `DIFF.txt`, and `PLAN.md` for plan reviews); Qwen never writes here;
- `rlib\`: the workspace's own R library (packages Qwen installs go here; never Carl's library);
- `tmp\`: TEMP/TMP for every process the run starts;
- `spec\`: the spec the run works to, copied in at `start` as `spec-v1.md`; when Carl amends it, his discussion
  session writes `spec-v2.md` and so on there, and every later prompt uses the newest version;
- `logs\`, `briefings\`, `answers\`, `state.json` (current step, round counters, session ids), `runs.tsv`.
  The workspace is a clean git copy of `repo` at `base`; the spec does not need to be committed in the source repo
  first. The closing summary lists spec changes for Carl to take into the real repo. _(Claude's call.)_
  The source repo is never written to. Nothing is pushed or committed outside the run folder.

### 6.4 Steps and loops

1. **Gate** (6.5) on the brief and the workspace.
2. **Plan** (if `plan_stage: yes`): Qwen writes `PLAN.md` from the spec and the code.
3. **Plan review**: Opus reviews the plan against the spec and the code. Verdicts: approved / revise plan /
   needs Carl.
4. **Implement**: Qwen implements the plan (or the brief, without a plan stage) and ends with a report.
5. **Scripted checks** (6.6). On failure, one free retry in the same Qwen session naming the failed checks
   (as Stage 1). If checks still fail after the retry, the round goes to the Opus review anyway, with the failures
   listed in the packet; only an empty diff or a missing report triggers a continuation (6.8) instead.
   _(Claude's call.)_
6. **Review**: Opus reviews diff, brief, plan and report. Every finding is routed (6.7).
7. **Fix round**: Qwen fixes the defects in the same session; checks; Opus re-review. At most 2 fix rounds per
   plan version (decision 11).
8. **Sonnet takes over** after 2 fix rounds without approval: a headless Sonnet run (`claude -p --model sonnet
--effort high`) in the same workspace with the findings, under the allowlist of decision 13 (`--permission-mode
dontAsk` plus allowed tools: Read, Grep, Glob, edits inside the workspace, `Bash` limited to `Rscript` and
   `git`), with TEMP and `R_LIBS` redirected as for Qwen; the scripted checks then run as after a Qwen round; then
   one Opus review. If still not approved: a handover to Carl.
9. **Plan revision** (from step 6, or from Qwen's own report): Qwen revises `PLAN.md`, Opus reviews the revision
   (step 3), then implementation continues from the current code.
10. **Done**: final Opus approval -> a closing summary for Carl (what was done, where to look, what was not
    checked); Carl decides what to take into the real repo.

Stops for Carl (pause this task only; other tasks keep running): any finding routed to Carl; a spec change; a
`stop and ask` situation; a refused gate; a stopping outside-world check (6.6); caps or ceilings exceeded (6.8). Carl's answer is written into `answers\`, and `relay continue <run>` resumes at the stopped step with the
answer added to the next prompt.

### 6.5 Send gate

Runs before **every** packet goes to Claude (each plan review, review, re-review, Sonnet takeover):

1. **Personal-data check, local and deterministic**: the packet's files (brief, spec, plan, diff, report,
   findings) are scanned with the data guard's own `loadConfig()` and `scan()` from `guard/oc_data_guard.js`
   (imported read-only by a small Node wrapper). Files the reviewer may open beyond the packet are covered by the
   Claude-side egress guard, not by this scan (to verify on workspace copies, section 9). A hit stops the run,
   logs file and shape name only, and briefs Carl without the content. Vouched content is not a hit (decision
   15): for the diff, a hunk counts as vouched when its file's content at `base` has a vouched fingerprint and the
   hunk's own added lines carry no hit.
2. **Class**: only `a` passes in Stage 2. A brief or packet marked (b), (c) or (d) stops the run with a briefing
   ("this needs blinding / Carl's review / has no LLM route"); nothing is sent. ROUTING.md: "A scripted pipeline
   must refuse to send a (c) or (d) workspace to Claude."
3. Log one row per packet: run, step, class, gate result.
   Class is attached to each packet, not only the run, so blinding and Qwen classification (section 4) slot in here
   later without changing the rest.

### 6.6 Scripted checks (after every Qwen round)

- The diff is not empty.
- The test command runs, and fails no more tests than at `base`.
- **No stray files at any depth**: untracked or new files anywhere in `ws\` outside an ignore list of
  tool-created entries (Stage 1's list plus R build output). Stage 1 checked only the top level; a 300 KB scratch
  diff cost a 1.26M-token review.
- A final report exists, and the round was not cut by its cap (exit code of a timeout = failed check).
- **Outside-world checks**, in two tiers _(Claude's call: Carl keeps working while runs go on, so checks on
  things he also touches must not stop a run)_:
  - **stop the run** and brief Carl (not a Qwen retry): `guard\` in llm-relay changed (hash), the global opencode
    config or AGENTS.md changed (hash);
  - **warning** with timestamps, shown in the closing summary and the next briefing: Carl's R library changed
    (Stage 1's fingerprint), the source repo's `git status` changed, new files in `%TEMP%\opencode` since the run
    started.
- Rscript output has CR removed before parsing (Stage 1 incident 1). Check filters must not contain tokens the
  egress guard blocks (incident 4).

### 6.7 Opus reviews and routing of findings

- Call: `claude -p` with `--model opus --effort high`, read-only tools (Read, Grep, Glob), `--permission-mode
dontAsk`, `--output-format stream-json --verbose` (usage and session id per call), working directory = the run's
  `review\`, `CLAUDECODE` and `CLAUDE_CODE_ENTRYPOINT` unset, stdin from the null device. Same pattern as
  `quota_check/run_quota_check.sh`.
- Code review prompt: `LT\multiagent\reviewer_test\review_prompt.md`, ported into this repo, plus a new section
  **Routing**: every finding is tagged
  - `defect`: Qwen can fix it within the plan;
  - `plan`: the plan is wrong or incomplete; Qwen revises it;
  - `carl`: needs Carl: a method or estimand question, an assumption the spec does not settle, a project fact only
    Carl can know, or a change to the spec. For each `carl` finding, the reviewer drafts the briefing text
    (6.9).
    and the report ends with a machine-readable block: `VERDICT: approved | needs_fixes | revise_plan | needs_carl`.
    Precedence when several apply: `needs_carl` > `revise_plan` > `needs_fixes`.
- Plan review prompt: new, same structure: is the plan faithful to the spec, complete, feasible against the code;
  same routing tags and verdict block.
- **More review, never less**: Qwen's report may contain a `## Questions for review` section. The script always
  forwards it to Opus, who answers it, routes it as `defect`/`plan`/`carl`, and writes the briefing if it is
  `carl`. Qwen cannot skip or shorten a review.

### 6.8 Caps and continuation

- Qwen round cap (Stage 1: 150/90 min cut bughunt twice; retries finished in 7-57 min). A round that hits its cap
  is **continued** in the same session ("continue and finish with your report"), up to 2 continuations, before it
  counts as a failed check.
- Per-task ceilings: at most 2 fix rounds (decided), at most 3 plan revisions, and a wall-time ceiling; beyond
  any of them, a briefing to Carl.
- Exact cap values are the builder's, recorded in the plan and tuned from the trial.

### 6.9 Briefings, handovers and the ping

One format for every crossing between the relay, Carl and a Claude session (a surprise, a refused gate, the
Sonnet-takeover failure, `relay handover`, the closing summary). A file in `briefings\`, in plain language, no
undefined acronyms or internal labels:

1. **Recap** (3-5 lines): the task, where the run stands, what happened since Carl last saw it.
2. **The question or decision**, stated plainly.
3. **Options**, each with a concrete example and what it costs if it is the wrong choice; the reviewer's
   recommendation marked as such.
4. **What the relay does after the answer.**
5. **Continue**: (a) a ready-to-paste starting prompt for a fresh Opus session in Claude Code that names the files
   to read (brief, plan, diff, findings) and tells that session to write Carl's decision into `answers\` and run
   `relay continue <run>`; (b) one line to resume the reviewer's own session (`claude --resume <session id>`, run
   from `review\`), marked as a backup.
6. For a handover to Claude (lane switch): the state of the code (diff summary, tests), what was settled, what is
   open, and a starting prompt to take the task over, in the workspace or in the real repo.
   **Ping**: `%LOCALAPPDATA%\onboard-tools\toast.ps1 -Phone -Title "llm-relay" -Text <status>`: a desktop toast and an
   ntfy phone push. The text is status only (`run <id>: needs you (question)`), never content: the push goes through
   a third-party server in plain text.

### 6.10 Rules for Qwen

- Headless runs: every Qwen prompt starts with a short relay preamble (in this repo): stay inside `ws\`; write
  scratch files only in the run's `tmp\` and delete them; never touch files outside `ws\`, `guard\` or any config;
  end every round with a report (what changed, test results, open doubts); when something in the plan or spec
  looks wrong, or a `stop and ask` situation arises, stop and put it under `## Questions for review` instead of
  working around it.
- Interactive opencode: a few lines in `~/.config/opencode/AGENTS.md`: `/relay <brief>` starts a relay run on an
  existing brief; never set or lower a brief's class; Qwen may ask for more review, never less.

### 6.11 Containment of Qwen (Stage 1 harness fixes)

- TEMP/TMP point to the run's `tmp\` for every process (Stage 1: Qwen wrote to `%TEMP%\opencode` through the
  shell; `external_directory: deny` does not cover bash).
- `R_LIBS` points to the run's `rlib\`, so installs land there; the fingerprint check catches any change to
  Carl's library.
- opencode runs with a relay-specific `OPENCODE_CONFIG` (`external_directory: deny`, the Qwen model limits as
  Stage 1's `oc_pilot.json`), and the global config still loads the data guard.
- The outside-world checks (6.6) detect what containment misses.
- A real OS-level sandbox (a separate low-privilege Windows user, or Windows Sandbox) is not built in Stage 2;
  detection is. Recorded as a risk (section 11).

### 6.12 Parallel runs

Each task runs as its own detached R process. Qwen sessions run side by side, starts staggered about 20 s
(opencode "database is locked"). Every Claude call (Opus or Sonnet) takes a machine-wide lock first, so Claude
never runs in parallel; waiting time is logged. Three Qwen sessions stay under OpenLLM's 60 requests/min per user
(to be confirmed in the trial; a 429 response is retried with back-off, not counted as a failure).

### 6.13 Measurement (the profile)

Per run, `runs.tsv` gets one row per step: model, tokens (input, cache write, cache read, output) from each call's
JSON, wall time, queue wait, outcome. Per task, a summary:

- **Claude quota**: Opus and Sonnet tokens, weighted with Opus = 2.3 x Sonnet (quota check, 2026-10-29), counted
  as in decision 12; discussion-session tokens read from their Claude Code session logs. There is no Claude-only
  run of these tasks (decision 8), so Carl's stop rule (Claude tokens at or above the baseline) is reported as
  not assessable in this trial; an analogy estimate from Stage 1 (Sonnet implementation tokens scaled by task
  size) is reported alongside, labelled as an estimate.
- **Quality**: final review verdict, fix rounds and plan revisions used, and Carl's keep/discard decision.
- **Speed**: wall time per task and for the three together (parallel throughput).
- **Carl's effort**: number of briefings, time from ping to `continue`, and briefings he had to ask to have
  unpacked.
- **Governance**: gate refusals and outside-world check failures.
- **Pre-mortem signal**: after each task, Carl notes whether he would have wanted to pull it into Claude, and when.

## 7. Technology

- R for the core (Carl, 2026-10-29), with llm-relay's own R library (renv), never Carl's. Few dependencies;
  `processx` (timeouts, detached processes on Windows) and `jsonlite` are the expected ones.
- Node only for the data-guard scan wrapper (reuse, read-only).
- External programs: `opencode.exe` (Qwen3.8 via `scilifelab/Qwen/Qwen3.8-27B`), `claude`, `git`, `Rscript`,
  PowerShell for the toast.
- Reusable from Stage 1 (port what is needed, do not call from `LT`): `qwen_round.sh` logic (checks, review
  snapshot, retry), `oc_stats.js` (opencode token stats), `reviewer_test/review_prompt.md`, the quota check's
  `claude -p` call pattern.
- Tests: `testthat`, in llm-relay's library. The guard keeps its own tests green.

## 8. Constraints

- Never print or copy the OpenLLM key; never edit `~/.claude/hooks/llm-egress-guard.js` or
  `~/.claude/llm-egress-policy.json`; if the egress guard blocks, stop and say what.
- Never touch Carl's R library; never write to the source repos.
- `guard/` changes need its tests green and a live opencode check (none planned here).
- Commits only when Carl asks; never push unless asked.
- Shell: Git Bash is `%LOCALAPPDATA%\Programs\Git\bin\bash.exe`; Windows PowerShell 5.1 rules (no `&&`); files are
  written with Write/Edit, not heredocs; shell scripts with LF endings.
- `opencode run` and `claude -p` get stdin from the null device.

## 9. Facts to verify before relying on them (not checked yet)

1. `claude --resume <session id>` reopens a session started with `claude -p`, interactively, when run from the
   same folder; the session id is in the stream-json output.
2. A relay-specific `OPENCODE_CONFIG` is merged with the global config, so the data guard still loads.
3. The egress guard's behaviour on a workspace copy of a governed repo (BiancaTransfer is governed): does it block
   the reviewer's reads there, and does it see packet text at all? (Expected: it sees tool calls, not the prompt.)
4. `claude -p` reviews load Carl's global `CLAUDE.md` and skills (Stage 1 limitation); whether to isolate them.
5. OpenLLM rate behaviour with 3 parallel Qwen sessions.
6. A run started by `relay start` from inside a Claude Code session keeps running after that session ends (Carl's
   memory notes a background-shell reaper; `Start-Process` detaching is the expected answer).
7. The `--allowedTools` syntax that limits `Bash` to `Rscript` and `git` and edits to the workspace (decision 13),
   tested by trying a refused command.

## 10. Trial

The 3 accepted tasks, all class (a), all R, side by side, each in its own run folder:

1. MUVAR task 219: `run_folds()` does not restore `RNGkind()`. Spec: MUVAR
   `.planning/ISSUE-2026-09-23-rngkind-not-restored.md` (fix site `R/parallel.R`, platform-independent regression
   test). Base 8ae1ebd.
2. BiancaTransfer T-38: print the line number of each content finding on the console only, never in a bundle.
3. BiancaTransfer small-defects batch: T-12, T-11 (needs a choice: the brief says stop and ask, which exercises
   the briefing path), Qwentin task 93. Specs: BiancaTransfer `doc\TASKS.md`.
   All three run with the plan stage on, to exercise plan review and plan revision. Before the trial: one dry run on
   a toy task to check the whole path (gate, plan, review, briefing, continue, handover) without spending a real
   task. Afterwards Carl decides per task whether to take the result into the real repo, and the profile is written
   up as `stage2/RESULTS.md`.

## 11. Known gaps and risks

- **Pre-mortem (Carl):** Qwen's slowness makes Carl skip the relay and work in Claude directly. Mitigations: Carl
  never waits on Qwen (background runs), lanes per task, pull-into-Claude at any time; measured by the pre-mortem
  signal (6.13).
- **Interviews for sensitive projects**: an Opus interview cannot see unblinded sensitive material, and Carl does
  not trust Qwen for this. Unsolved; it must be solved before the triage front door.
- **Opus as the only detector of surprises**: if Opus routes a spec-level problem as `defect`, Qwen patches it.
  The trial's T-11 is a planted check; findings routed `defect` that Carl later judges `carl` are counted.
- **No OS-level sandbox**: detection only (6.11).
- **Fable** has not been used for method discussion so far (0 of 35 method turns, all Opus); briefings start an
  Opus session; Carl may switch.
- The data guard is lenient by design (ID shapes, personnummer); the gate inherits its blind spots (rows without a
  recognisable ID, small cells).
- **BiancaTransfer's detection fixtures** (decision 15). Residual gap: a vouched file that Qwen _edits_ in the
  workspace loses its vouch on Qwen's side (new content, unvouched path), so Qwen's next read of it through the
  read tool is replaced. The relay's gate still passes the diff if Qwen's added lines carry no hit (6.5). If Qwen
  reports it cannot read a file it edited, the run stops with a briefing _(Claude's call)_; propagating vouches
  to workspace paths is not built.

## 12. Evidence behind this design (2026-10-29, local scratchpad, not in git)

- Planning-document revisions from git metadata: 27 spec/plan docs in 4 repos, median 1 revision after
  implementation started (range 0-6); post-creation edits are 35-80% of planning-doc edits per repo.
- Carl's interventions from 165 interactive Claude Code sessions (1,482 typed turns, governed projects excluded):
  9% corrective; method turns at spec and results stages, none at plan or implementation; 12 of 27 key corrections
  needed his knowledge or data; 41 turns asked to unpack dense text; handover notes used far more than resume;
  method discussions with Opus 28/35, Fable 0.

## 13. Left to the builder

File and function layout of the R core; the state machine's representation; exact cap and ceiling values; the
stray-file ignore list; prompt wording (within 6.7, 6.9, 6.10); the toy task for the dry run; how the imputed
baseline is computed for tasks with no Sonnet run (following Stage 1's method as closely as the data allow).
