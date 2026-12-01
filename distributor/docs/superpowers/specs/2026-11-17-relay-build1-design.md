# llm-relay build 1: delegate an approved plan to Qwen (design)

Date 2026-11-17. Written by Claude (Opus 5.5) from a brainstorming session with Carl (session 9f25bd7e), revised the
same day after a builder check (Opus) and an independent review (Fable). Builds on the Stage 2 relay: its spec
(`docs/superpowers/specs/2026-10-29-stage2-relay-design.md`, "the Stage 2 spec"), its trial results
(`stage2/RESULTS.md`), Carl's redesign input (`NOTES-token-split.md`, 2026-11-16) and the orchestrator decisions
(`NOTES-orchestrator.md`). Where this document says nothing, the Stage 2 spec and the built R core still hold.
Items marked _(Claude's call)_ were not discussed with Carl. **Approved by Carl on 2026-11-17**, with Claude's
recommendations on the stop tier, the Python takeover, stop tabs, run limits and recaps.

Terms:

- **Run**: one delegated task, from `relay start` to Carl taking or discarding the result.
- **Plan**: an implementation plan written with `superpowers:writing-plans` in Carl's Claude session (`### Task N:`
  sections).
- **Checkpoint**: a point in the plan after which Opus reviews the work so far (6.3). **Segment**: the tasks between
  two checkpoints; the unit one review approves.
- **Takeover**: Claude (Sonnet or Opus, headless) finishes a segment Qwen could not get approved.
- **Stop**: the run pauses because it needs Carl. **Stop tab**: the Terminal tab the runner opens for a stop (6.6).
- **Class**: the sensitivity class of `routing/ROUTING.md` (a nothing sensitive; b sensitive but can be blinded
  locally; c unpublished results that cannot be blinded; d personal data).
- **SDD**: subagent-driven development in Claude, Carl's alternative to the relay.
- **Quota yardstick**: as Stage 2, the four token classes summed, Opus weighted 2.3 against Sonnet; cache reads also
  reported separately, since their plan-quota weight is unknown.

## 1. Intent

Carl works in Claude several hours a day and is limited by his Claude quota. He wants to hand implementation work to
Qwen on OpenLLM (free, hosted in Sweden) from inside his normal Claude workflow, keep several tasks running at once
across projects, and hear from them only when needed. More OpenLLM use is also part of a move towards better data
security; that payoff comes mostly with class b (build 2, section 9).

Build 1 serves class a: Carl brainstorms and plans a task in Claude as usual, says "send this plan to the relay",
and the relay implements the plan with Qwen, has Opus review it at checkpoints, and brings the result back.

**The test is Claude quota.** Carl: on average the relay must cost no more than doing the task in Claude; if it eats
tokens, that is a dealbreaker. His pre-mortem names two failures: no quota saving, or management clunkier than
working in Claude (too many pings, recaps too condensed to follow, context lost when sessions close).

Why Stage 2 failed the test: 74-97 % of its Claude cost was Opus reviewing Qwen's plans (RESULTS.md). Build 1 has no
plan stage; the plan comes from Carl's session, where he plans anyway. What remains for Claude is code review at
checkpoints, occasional takeovers, and the stop tabs Carl chooses to open.

## 2. Goals, non-goals, anti-goals

Goals:

1. On average, a delegated run costs less Claude quota than SDD on the same plan: judged by Carl from step 0
   (section 3), then followed run by run through the post-run estimate (6.9).
2. Delegating is one sentence in Carl's planning session; the session can then close.
3. No more stops than SDD in Claude would have needed on the same plan; fewer is the aim (Carl, 2026-11-17: the
   relay is not held to a stricter standard than SDD). Counted: every stop that pings Carl (6.6), done excluded;
   step 0's SDD arm counts the times SDD asked Carl, for comparison.
4. When the relay asks Carl something, the message makes sense on first read, without him having to ask "please
   expand" (6.7). If he wants more, the run's full history is on disk, so the session looks it up instead of
   guessing.
5. Several runs at once, in several repositories, without waiting on each other.
6. One overview of all runs: `relay status` and a worker-viz panel.
7. R and Python repositories (6.11).
8. Build 2 (class b) can be added without reworking build 1 (section 9).

Non-goals (build 1):

- A plan stage in the relay; the Stage 2 interview path of `relay-start` where Qwen planned.
- Porting the runner off R (Carl, 2026-11-17: deferred; a later port could itself be delegated to the relay).
- Classes b, c, d (refused at the gate, as Stage 2); the opencode router, blinding, de-blinding (build 2).
- A per-run Claude budget that stops a run (door open: every run records its quota).

Anti-goals:

- On average, costs more Claude quota than SDD on the same plan.
- Pings Carl for what the relay or the reviewer could settle.
- A long-lived Claude session supervising runs (Stage 2's trial: ~97M quota tokens, twice the relay's own calls).
- A Claude session acting as Carl: answering, continuing or taking a run without his click.
- Undoes any of Stage 2's protections: Qwen runs commands on Carl's computer, and Stage 2 made sure Qwen cannot
  quietly act outside its folder, make the reviewer take Qwen's text as Carl's, or get work accepted without an
  approving review. The one exception is the loosening Carl chose (decision 3, section 4).

## 3. Step 0: the measured run (no build; this week)

Before build 1 is implemented, one real class-a task runs **both ways from the same plan**: through the existing
Stage 2 relay without its plan stage, and through SDD in Claude in a separate git worktree. Carl keeps the better
result. This is also the Claude-alone run Carl decided on 2026-11-16. `relay-start` has the approved-plan path for
it (added and installed 2026-11-17: class first, no interview, `spec:` points at the plan file, `plan_stage: no`).

**Estimand**: the Claude quota of getting the plan to the same end state (work on a branch, full suite passing, last
review approved) by Carl's normal SDD, against the relay. Both arms start from the planning session:

- **Relay arm**: "send this plan to the relay" in the planning session; counted from that turn on: the relay-start
  turns, every relay `claude -p` call, every stop tab Carl opens, and any Claude hand work after a handover.
- **SDD arm**: a fork of the planning session (`claude --resume <id> --fork-session`), so it carries the same
  context Carl's SDD normally does; counted from the fork on: the session and all its subagents, and the number of
  times it stopped to ask Carl (for goal 3).
- Fable tokens are counted at the Opus weight and flagged as a lower bound (Stage 2's scripts drop non-Opus/Sonnet
  models; fix that first). Any remaining unweighted model is reported, never dropped.
- Debug cost (a relay harness bug in the run) on its own line, as NOTES-token-split asks.
- Carl's cache-read quota check (2026-11-16) runs in the same go; the method follows `quota_check/PLAN.md`, fixed in
  the plan.

**Decision rule** (Carl, 2026-11-17): no automatic threshold. Claude reports both arms and a **projection of build
1's cost** on the same task, as a range:

- **Low**: the relay arm's cost, plus (the number of checkpoints the planner would place, minus one) times the
  measured cost of one review, plus one stop session.
- **High**: as low, with each segment taking the trial's code-stage reviews per run (2-3) and one takeover per run.
- The stop-session cost is measured separately in step 0: one fresh Opus session reading a briefing, as a stop tab
  would start it (Stage 2 has no stop tabs).
  With and without cache reads, with the trial's spread (relay/estimate ratios 0.52-2.94) stated beside it. Carl
  decides whether to implement build 1. Later benchmarks refine the projection.

In use, the cost line (6.9) compares each run with an SDD rate from step 0 (Claude quota per changed line),
labelled an estimate; more paired runs are benchmarks Carl may order.

## 4. Decisions

### Already made (do not reopen)

- Opus plans with Carl in his own session; the relay starts at implementation (2026-11-16).
- The reviewer picks the takeover model (Sonnet or Opus) and may call a takeover early (2026-11-16). Carl's rule: not
  finished at the second review, hand over to a more capable coder.
- No long-lived supervising session; one session per stop, retired when done (2026-11-16).
- Classes a and b now, c later; build 1 = class a, build 2 = router and class b (2026-11-16/17).
- Route, delegate and run are separate roles; the runner is a script passing paths and statuses; the gate is the only
  route to Claude (`NOTES-orchestrator.md`).
- Stage 2's spec sections 3-4, build, reviews, rulings and accepted residual risks.

### From this session (Carl, 2026-11-17)

1. **Extend the R core; the port is deferred.** Reason: the Stage 2 build cost about 2.4 billion quota tokens
   (NOTES-token-split: parent 502M, subagents 1,946M); a port of 7,236 lines of R plus 11,014 lines of tests would
   plausibly cost hundreds of millions, against a saving of a few million per run. (Revises the 2026-11-04 "move off
   R" decision, whose reason was auditability; Carl no longer needs to audit the code.)
2. **Checkpoints placed by the Opus planner**, never by Carl; the rule goes into `sdd-local` (6.3).
3. **Stop tier only during Qwen's turns.** A change to a stop-tier item while a Qwen round runs stops that run; a
   change between Qwen rounds is a warning, shown to the next review and in the briefings. Revises the 2026-11-06
   rule that sessions keep clear of `~/.claude` while a relay test runs. Residual, accepted: a process Qwen's shell
   left running past its round (already an accepted Stage 2 risk) can change a stop-tier item between rounds.
   _Claude's call, from the second Fable review (Carl confirms):_ the narrowing applies only to what Carl edits in
   daily work: skills, CLAUDE.md, agents and commands. Items his sessions do not edit (the egress hook and policy,
   Claude hooks and settings, allow rules, `guard\`, the relay's code, git configs) stop the run whenever they change,
   as today, since a call made after such a change would load it. Takeover rounds count as Qwen's turns.
4. **No machine-wide Claude lock**; the checks it wrapped stay (6.8).
5. **Overview**: `relay status` plus a worker-viz panel.
6. **R and Python repositories now** (6.11).
7. **Step 0 ends with a projection, and Carl decides** (section 3).
8. **Stop sessions**: fresh, from a full briefing, not a copy of the planning session; the briefing's first line
   reopens the planning session for scrolling.
9. **Plugins**: a plugin change never stops a run; the warning narrows to files changing inside an installed plugin
   version during a Qwen round.
10. **From Stage 2's open decisions**: refuse a Minor-only approval while the egress guard denied reviewer reads
    (scope in 6.4); the grade in the finding's tag; a minimum count of passed tests in the brief; edits outside
    `push_dirs` handled (6.5); briefings in plain language, decision first. Fix 9 dropped.

## 5. Shape

```
Carl's Claude session: brainstorm -> spec -> plan (planner places checkpoints) -> "send this plan to the relay"
   relay-start: class (from Carl) -> brief -> `relay start` -> prints "N tasks, checkpoints after ..." -> ends
        v
runner (R, one detached process per run)
  gate -> for each segment:
            per task: Qwen round -> scripted checks (one free retry)
                      failing checks or a Qwen question -> segment ends early
            checkpoint review (Opus, claude -p): approved -> next segment
              needs fixes -> Qwen fix round -> second review
                not approved, or the reviewer calls it earlier -> takeover (Sonnet/Opus) -> checks -> review
                  approved -> next segment, fresh Qwen session; not approved, or a second takeover -> stop
              [carl] question -> stop
  last segment approved -> done
        v
stop or done -> ping (status text only) -> stop tab: briefing shown, Claude starts only when Carl types c
             -> Carl approves each write of an answer and each `relay continue` / `relay take`
```

## 6. Components (changes to the R core)

### 6.1 Entry: `relay-start` and the brief

- The approved-plan path (2026-11-17) is the only path. The interview path, where Qwen planned, is removed. A small
  task without a superpowers plan gets a short spec written in the session; it runs as one task, one segment.
- `relay-start` never re-types the plan: `spec:` points at the plan file and `relay start` copies it (Stage 2
  behaviour, `relay/R/brief.R`).
- New brief fields:
  - `origin_session`: the planning session's id (`CLAUDE_CODE_SESSION_ID`, present in sessions, checked 2026-11-17).
    Optional; validated as a UUID, since it ends up in a command Carl runs.
  - `min_passed`: optional; fewer passed tests than this is a failed check (RESULTS incident 7: about 325 skipped
    assertions passed unseen). Applied to every check run after the first task.
  - `language`: `r` or `python` (6.11).
  - `frontend`: `claude` (build 1) or `opencode` (build 2): which program the stop tab starts (section 9). Build 1
    refuses `opencode` at `start`.
- `plan_stage` is removed.
- `relay start` prints what it parsed ("N tasks, checkpoints after tasks i, j"), and relay-start shows it to Carl, so
  a wrong parse is seen before the session closes. It also warns when the plan names files outside `push_dirs`
  (6.5), since such a run cannot finish.
- relay-start toasts "run <id> started" and ends; it never polls (unchanged).

### 6.2 Runner

The R core as built (Stage 2 spec 6.2-6.13 as implemented), with the changes in this section. Commands unchanged:
`start`, `continue`, `status`, `handover`, `stop`, `take`. Python is not used for the runner.

### 6.3 Segments and checkpoints

- **Format**: a line `**Checkpoint:** <reason>` inside a `### Task N:` section marks a review after task N. The last
  task always ends a segment. A plan without `### Task N:` headings is one task.
- **Parsing** _(Claude's call)_: lines inside fenced code blocks are ignored (plans contain example code). The plan is
  parsed once, at `start`, from the run's copy; the task list, checkpoints and the plan's sha256 are stored in the
  state fields the runner puts back when Qwen's shell alters them (Stage 2 hardening). A plan is refused at `start`
  when its task numbers repeat or do not increase, or a checkpoint line stands outside a task section.
- **`sdd-local` rule** (writing-plans): the planner places checkpoints itself: after a task that sets something later
  tasks depend on (an interface, a data format, a shared helper) and after a task touching a guard, a data boundary
  or what leaves the machine; otherwise about every three routine tasks; **at most one checkpoint per two tasks**
  _(Claude's call)_. Each task keeps its tests in the plan, since the checks after each task rely on them.
- **Qwen rounds**: one round per task, continuing the same Qwen session. The diff-not-empty check applies per
  segment, not per task (Qwen may do a later task early, or a task may only verify) _(Claude's call)_.
- **Early segment end** _(Claude's call)_: a task whose checks still fail after the free retry, or a Qwen report with
  `## Questions for review`, ends the segment there. The review sees the failures or the question. The remaining
  tasks keep their own checkpoints; the tasks between the early end and the next checkpoint form the next segment.
  **Cap**: the second early end in a run sends that segment to a takeover; a third hands the rest of the plan to
  Claude, as a second takeover does (6.4).

### 6.4 Reviews, findings and takeover

- One review per segment (`claude -p`, read-only tools, as Stage 2), on the segment's diff since the last approved
  segment, the segment's tasks from the plan (not the whole plan), open Minor points, and the run's **deviation
  record**: plan deviations earlier reviews accepted, so they are not flagged again _(Claude's call)_.
- **Tags carry the grade**: `[defect:critical]`, `[defect:important]`, `[defect:minor]`, `[carl]`. The runner reads
  grades from tags only. `[plan]` goes. A deviation from the plan the reviewer accepts goes into the deviation record
  through a `[deviation]` line; one it cannot settle from the plan, spec and code is `[carl]`.
- **Verdict block**: `VERDICT: approved | needs_fixes | needs_carl` and `TAKEOVER: none | sonnet | opus`, each read
  by Stage 2's last-line rule (`relay/R/review.R`). Precedence: `needs_carl` over a takeover over `needs_fixes`. A
  missing or unknown `TAKEOVER` value, or `approved` with a takeover named, is a malformed review (Stage 2's
  handling) _(Claude's call)_.
- **Minor-only approval**: as fix 7, refused (treated as `needs_fixes`) when the egress guard denied a read of a file
  **in the segment's diff** _(Claude's call: denials of files outside the diff, routine in governed repos, do not
  count, or every governed-repo review would end in a takeover)_. The denied path comes from the guard-block records
  of the review's stream (`relay/R/claude.R`); a denial by `--disallowedTools` does not count. Such a refusal does not
  count towards the takeover rule; if the second review is denied the same file again, the run stops. The briefing
  gives the count only; the path is shown by `relay status` in Carl's terminal (a Qwen-chosen name never goes into a
  Claude prompt, as `relay/R/claude.R` already rules).
- **Takeover**: after the second review of a segment without approval, or earlier when the reviewer sets `TAKEOVER`,
  the named model finishes the segment (headless `claude -p` under the allowlist of 6.11, in the workspace); a second
  review without a named model means Sonnet. Then checks and one review. Approved: the next segment starts with a
  **fresh Qwen session** that gets the plan and the approved diff so far _(Claude's call)_. Not approved: stop.
  **A second takeover in one run hands the rest of the plan to Claude** (Carl, 2026-11-17: fewer stops; such a run
  still costs no more than SDD, where Claude does all of it): the takeover model finishes every remaining segment,
  each reviewed at its checkpoint, without a stop. The done briefing says so, and the post-run record (6.9) counts it.
  A takeover segment that is not approved is a stop (handover).
- `[carl]` only for a method or estimand question, a fact only Carl knows, or a change to the spec (as Stage 2).
  When Carl's answer changes the plan, the stop tab writes the new plan version (as Stage 2's `spec-v2`); `continue`
  re-parses it and shows the new checkpoints. A new version that changes an approved task is refused; it may change
  or add only tasks not yet approved _(Claude's call)_.

### 6.5 Scripted checks

As Stage 2 (Stage 2 spec 6.6), with:

- `min_passed` (6.1); a test-count parser per `language` (6.11).
- **Edits outside `push_dirs`** (files the egress guard hides from the reviewer; RESULTS incident 6): a failed
  check naming the files, so the retry reverts them. Any that remain are named to the review and in the done
  briefing as unreviewed, and `take` leaves them at base _(Claude's call between the two options Carl approved)_.
- **Outside-world checks**: decision 3 (stop tier) and decision 9 (plugins narrowed). Changes the relay itself causes
  (its `claude -p` calls and stop tabs) are not counted against other runs, to the extent fact 3 in section 8 shows
  they move fingerprints.
- **Outcome of a stop-tier difference** found before a Qwen round or a Claude call: an item Carl does not edit (decision
  3), or any item changed during this run's Qwen or takeover round: no call is made, the run stops (as today,
  `claude_call()`). A skills, CLAUDE.md, agents or commands change between rounds: a warning, the chain record is
  re-based on the new state, and the call goes ahead. A change during run B's Qwen round is B's stop; run A, between
  rounds, only warns.

### 6.6 Stops, pings and stop tabs

- **Stop kinds** (each pings Carl): a `[carl]` finding; a stop after a takeover segment is not approved; a refused gate; a
  stop-tier change during a Qwen round; a harness failure the runner cannot recover. Stage 2's ceiling stops go.
- **Ping**: Stage 2's toast and phone push, status text only (`run <id>: needs you (question)`). Stops of several runs
  with the same cause within a minute (a stop-tier change) give one ping and one tab, and `relay continue` accepts
  several run ids _(Claude's call)_.
- **Stop tab** _(Claude's call, from the Fable reviews)_: the runner opens a new Windows Terminal tab (`wt.exe
new-tab`, no `;` in arguments; inherited `CLAUDE_CODE_*`, `CLAUDECODE`, `CLAUDE_PID` removed, Carl's normal
  environment, not the run's TEMP or library). The tab runs a small script that prints the briefing's decision lines,
  the planning-session command and, for done, the `relay take` command (taking needs no Claude session), then waits
  for a typed key (`c` and Enter; a bare Enter does nothing, since a new tab can take focus while Carl types):
  - `c` starts Claude: `claude --session-id <uuid> -n <run id> --model opus --permission-mode default --settings
<file>` with a fixed prompt holding only the shape-checked run id and the briefing path. `--permission-mode
default` is required: Carl's user settings set `"defaultMode": "auto"`, under which a classifier, not Carl,
    would approve the writes. The `--settings` file adds ask rules for writes to `answers\` and for `relay
continue`, `relay take` and `relay handover`, so each needs Carl's click (fact 8). Stage 2's `answer_is_carls`
    still decides which answer counts as his.
  - **Working folder**: a new, empty folder per stop, `STATE\stop-sessions\<run id>-<n>\`, created by the runner,
    which first checks that neither it nor a parent holds a `CLAUDE.md` or `.claude` folder (Qwen's shell could
    write there; no sandbox prevents it). A fresh folder per stop also keeps a "don't ask again" from carrying over.
  - Closing the tab costs nothing; Carl can answer later with `relay continue`.
  - **Gate stops and stop-tier stops never start Claude**: their tab shows a plain-text briefing only, without
    content (Stage 2 6.5). After a stop-tier stop, the `~/.claude` hooks, settings or skills a session would load
    may be the changed ones.
- No Claude turn runs before Carl types `c`, so an unopened stop costs no quota.
- A second stop of a run opens a new tab; nothing is delivered into an open session.
- The runner records each stop session's id; the run's Claude count includes it (6.9).
- The answer scan and the answer review stay as Stage 2.

### 6.7 Briefings

Stage 2's format (Stage 2 spec 6.9), with these requirements (Carl: Claude's recaps are often too condensed; "please
expand" is among his most frequent prompts):

- **Who writes what** _(Claude's call)_: the runner writes the factual parts (what was asked, segments done, reviews
  and verdicts, tests, cost); the reviewer drafts the question text of a `[carl]` stop (as Stage 2). The readable
  recap is written by the stop tab's session when Carl starts it, from the briefing and the record, so no extra
  Claude call is made for a briefing Carl never opens. The session's fixed prompt carries the briefing requirements.
- **First line**: `claude --resume <origin_session>` and the folder to run it in, to reopen the planning session for
  scrolling (fact 1, section 8).
- **Decision first**, plain language; a recap a reader who last saw the task days ago can follow; no internal labels
  or undefined abbreviations; options with a concrete example and the cost if wrong; the reviewer's recommendation
  marked; length follows content.
- **Paths to the record** limited to files the gate scanned (packets, reviews, approved diffs) _(Claude's call, from
  the Fable review: Qwen's raw reports, logs and test output are not gate-scanned)_.
- **Cost line**: the run's Claude quota until the briefing was written (the done session's own cost is added at
  `take`).

### 6.8 Parallel runs and overview

- No machine-wide Claude lock. What ran inside it stays, immediately before each call: the packet sha re-check, the
  user-settings check, the stop-tier comparison and the clone-changed check (`relay/R/claude.R`,
  `claude_call()`).
- **Usage limits**: a `claude -p` call that ends on a Claude usage limit waits and retries; it is not a harness stop.
  The run shows `waiting_quota` in `relay status`, and Carl gets one ping per limit, not per run _(Claude's call)_.
- The stagger between Qwen session starts stays (opencode "database is locked").
- `relay status`: one line per run: run id, repository, state, segment n of m, waiting since, Claude quota so far.
- **worker-viz**: one content-free status file per run (run id, state, waiting since), written atomically; never
  read back by the relay. worker-viz is governed (deny-all, Carl 2026-11-08): its reader is a separate small task
  done under worker-viz's own rules, with shape validation of what it reads.

### 6.9 Measurement

- `runs.tsv` per call as Stage 2, plus one row per stop session, read from its transcript after it ends.
- The profile weights Fable as Opus and reports any other model's tokens instead of dropping them.
- `relay status` and every done briefing show the run's Claude quota, beside the step-0 SDD rate (section 3).
- **Post-run estimate** (Carl, 2026-11-17): after each run, the relay estimates what SDD in Claude would have cost
  on the same plan and writes one row to a machine-wide table (`STATE\delegation-record.tsv`): the task's features
  (tasks, files, changed lines, language, reviews, takeovers, early ends, stops), the relay's actual Claude quota,
  the SDD estimate and the difference. The first estimator uses step 0's SDD rate per changed line, refined by any
  later paired runs; it is always labelled an estimate. No task text or repository path in the table, only the run
  id and the features.
- **Learning which tasks to delegate** (door open, not built): once the table holds enough runs (about five), the
  planner in `sdd-local` reads it while planning and advises "delegate" or "keep in Claude" for the plan at hand.

### 6.10 Carried over unchanged

The send gate, containment of Qwen, the review packet and snapshot repo, `take`, and every hardening item of
RESULTS.md "What to tune" item 8, with their tests. The plan stage, plan reviews, plan revisions and the
plan-revision ceiling are removed with their tests. Accepted residual risks stay accepted.

### 6.11 Python repositories _(Claude's call on the details; Carl chose Python now)_

- **Scope**: uv projects (a `pyproject.toml`) only; other Python repos are refused at `start`.
- `language: python` in the brief selects:
  - a per-run environment outside `ws\` and the check copy `chk\` (`UV_PROJECT_ENVIRONMENT` in the run folder), so the
    checks do not copy or rebuild it;
  - uv's cache, tool, tool-bin and Python-install folders in the run folder (`UV_CACHE_DIR`, `UV_TOOL_DIR`,
    `UV_TOOL_BIN_DIR`, `UV_PYTHON_INSTALL_DIR`; names to verify, fact 7), never Carl's; `PIP_REQUIRE_VIRTUALENV=1`.
    Cost: every run downloads its packages afresh;
  - a pytest count parser: pytest's last summary line, counts in any order, a missing count read as 0, `errors`
    counted as failed (pytest prints e.g. "1 failed, 12 passed in 0.5s" or "12 passed in 0.5s"; Stage 2's
    `parse_counts()` reads only R's "N passed, M failed").
- Containment as for R: the outside-world checks fingerprint the `dist-info` folders of Carl's global Python and uv
  installs (not whole folders, which `__pycache__` writes would keep changing), as warnings.
- **Takeover allowlist for Python**: `git` and `uv`. Said plainly: `uv run <anything>` runs any program, as
  `Bash(Rscript:*)` already does for R, and the takeover can install packages from the network into the run's
  environment. The uv folder variables above keep `uv tool install` and `uv python install` inside the run folder;
  `uv pip install --system` remains possible and is caught only as a warning. A security decision Carl confirms at
  approval.
- Qwen's rules (preamble) get the Python equivalents: install only into the run's environment.

## 7. Constraints

- Never print or copy the OpenLLM key. Never edit the egress guard hook or policy; if it blocks, stop and say what.
- No personal data to any model. Never read under OneDrive except the BiancaTransfer repo; never any governed project's folder.
- Never touch Carl's R library or the renv cache; R test children in scratch worktrees stay out of
  `%LOCALAPPDATA%\R\cache`. The same for Carl's Python and uv caches.
- `guard/` changes need its tests green and a live opencode check (none planned).
- Files written with Write/Edit, not heredocs. Git Bash is `%LOCALAPPDATA%\Programs\Git\bin\bash.exe`; PowerShell
  5.1 has no `&&`.
- Commit only when Carl asks; never push llm-relay.
- Never orchestrate a Qwen pipeline from a long Claude session.

## 8. Facts to verify before relying on them

1. Opening `claude --resume <id>` without typing costs no Claude tokens.
2. A stop tab started by the runner (not by a Claude session) works, and its Claude session registers in worker-viz.
3. Concurrent `claude -p` calls and stop sessions do not corrupt shared Claude Code files (`~/.claude.json`), and
   whether they move another run's stop-tier fingerprints (hypothesis from the Fable review).
4. One continued opencode session per segment keeps Qwen's context across task rounds (`opencode run --session`).
5. A stop session's tokens can be read from its transcript by session id.
6. How a `claude -p` usage-limit ending shows in its output, so the runner can tell it from a failure.
7. `uv` honours the folder variables of 6.11 on Windows for every command the takeover may run, and an editable
   install in the run's environment does not make the check copy `chk\` test the code in `ws\`.
8. An ask rule passed by `--settings` holds against Carl's user allow rules, with `--permission-mode default`
   overriding his `"defaultMode": "auto"`; tested by trying a write to `answers\` in a stop session.
9. Which Claude Code actions write `~/.claude/settings.json` by themselves (changing the default model or effort, for
   example): each such write stops active runs (decision 3), so the plan lists them and Carl knows which to avoid
   while runs are active.

## 9. Build 2 (class b), designed for, not built

Flow (Carl, 2026-11-17): an opencode front end (local model or OpenLLM) classifies the task; Carl confirms (Carl
2026-11-04: Qwen proposes, Carl confirms until a trial shows the sorting works); opencode blinds the task locally and
opens a Claude session with superpowers on the blinded task for brainstorming, spec and plan; the plan is delegated
as in build 1; when the run is done, the result goes back to opencode, which de-blinds it. Claude never sees the
mapping.

What build 1 does so this fits: `origin_session` is optional and `relay start` runs from a terminal or opencode;
the class is attached to each packet (Stage 2), so the gate can pass blinded class-b packets later; a finished run's
result is files in the run folder; the stop tab's program is the brief's `frontend` field.

## 10. Risks

- **Quota**: checkpoint reviews cost more than step 0's single review; each `claude -p` call has a fixed cost of
  about 34k cache-write tokens. Mitigations: step 0's projection before building, the cost line on every run, the
  checkpoint cap, the post-run record. A run whose rest goes to Claude after a second takeover saves less.
- **Building build 1 itself costs quota** (changes to a hardened R core and its tests); the plan states an estimate
  and the number of runs to pay it back.
- **Clunkiness**: the stop budget, stop tabs that cost nothing until opened, the briefing requirements, the
  scroll-back command. Measured: stops per run, and how often Carl asks to expand.
- **Stop tier narrowed** (decision 3): a planted skill change between Qwen rounds warns instead of stopping. And since
  Qwen rounds are most of a run's wall time, one skill edit by Carl still stops every run then in a Qwen round (one
  ping and one tab for all of them, 6.6).
- **Python takeover** may install from the network into the run's environment.
- **Qwen per task**: a long plan may strain one Qwen session; the builder may renew the session per segment, with the
  plan and the approved diff as input.
- **No OS-level sandbox** (unchanged): detection, not prevention.

## 11. Left to the builder

Code layout of the changes; exact checkpoint-parsing edge cases beyond 6.3; Qwen round caps; the stop-tab script; how
the runner learns a stop session has ended; the worker-viz status-file format; prompt wording within 6.4 and 6.7;
whether a Qwen session is renewed per segment; the cache-read check's method (section 3); the order of the work.
