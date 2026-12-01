# llm-relay (distributor track)

> **Snapshot.** A copy of llm-relay as of 2026-11-30 (its branch `fix/pre-hackathon`, commit `dd56138`: the "option A"
> vouch and continue checks plus a pre-hackathon fix round), curated for the hackathon: the owner's working notes
> (`NOTES*.md`), the measurement scripts (`analysis/`, `build1/`, the quota scripts) and his Claude rules are left out;
> the design documents in `docs/` still cite them. Paths such as `C:\Users\carbr446\...` refer to the original machine.

## 15-minute start

The relay itself runs only on Windows with Claude Code, opencode and a model key, so on the day you read it and port
it rather than run it. In 15 minutes:

1. Read "What a run does" below, then [`CODEMAP.md`](CODEMAP.md): every code file in one line, the path a run takes
   through the code, and what to keep or drop in a port.
2. Look at a task as the relay sees it: the example brief `stage2/briefs/toy.md` and the toy repository it works on,
   `stage2/toy/` (an R function and its spec, `stage2/toy/SPEC.md`). Run its tests, the command a run uses to decide
   whether Qwen's round is done (base R, any OS):
   ```
   cd distributor/stage2/toy
   Rscript tests/run_tests.R          # prints "3 passed, 0 failed"
   ```
3. See the send gate work: from the repository's top folder, `node guardrails/try_gate.mjs` (Node.js 22 or newer).
4. Read what Qwen and Claude are told: `relay/prompts/implement.md` and `relay/prompts/review_code.md`.

A Python port goes in `distributor/python/` (with a `pyproject.toml` and `pytest` tests); run 2-3 shared tasks both
ways, starting with the toy task, and log tokens, cost, time and test results per task.

Hands a coding task to a cheaper model (Qwen, through opencode) and lets Claude Opus review the result, so that
Claude quota goes to reviewing instead of writing. The run happens headless and in the background; the owner is
pinged only when the run needs a decision or is done.

**Status: a personal tool, built for and run on one Windows machine (Carl Brunius, NBIS).** It is not packaged
and has never been installed anywhere else. This README is for colleagues who want to read it, adapt it and get
it running on their own setup. Expect to change code, not just settings: the section "Getting it to run elsewhere"
lists where.

## What a run does

```
brief.md ──► relay.R start ──► send gate ──► Qwen (opencode) plans* and implements
                                                  │
                         scripted checks ◄────────┘  (tests vs. the starting code, stray files, report present)
                                │
                         Opus review (claude -p) ──► fix rounds (Qwen) ──► re-review ──► approved
                                │                                                         │
                     a stop: briefing + ping                               briefing + ping; relay.R take
```

\* only with `plan_stage: yes`; with an approved plan as the spec (`plan_stage: no`) Qwen implements directly.

1. **A brief** (`brief.md`) names the repo, the starting commit, a sensitivity class, the spec (or an approved plan),
   whether Qwen should plan first, and a test command that prints `<N> passed, <M> failed`. Examples:
   `stage2/briefs/`. Format and rules: `entry/relay-start/SKILL.md`, step 4.
2. **`Rscript relay.R start <brief.md>`** checks the brief, makes a run folder, clones the repo at the starting
   commit into a private workspace and starts a detached driver process. The command returns at once.
3. **The send gate** scans everything before it may go to a model: the workspace, then each review packet. It
   looks for participant identifiers (see "Data protection" below). A hit stops the run.
4. **Qwen** works in the workspace through `opencode run` (a fresh opencode session per round, resumed for
   continuations). After every round the relay runs the test command on a copy and compares the failure count with
   the starting code's.
5. **Opus** (`claude -p --model opus`) reviews a snapshot repo and a diff packet. "Needs fixes" sends the findings
   back to Qwen; the loop is capped. A Sonnet "takeover" can finish a stuck run.
6. **Stops and the end** produce a plain-language briefing in the run folder and a phone/desktop ping. The owner
   answers with `relay.R continue`, `handover`, `stop`, or, when it is done, `take` (puts the approved work on a new
   branch in the source repo). `relay.R status` lists runs.

Two front doors start runs from a chat: `entry/relay-start/SKILL.md` (a Claude Code skill: asks the class, writes
the brief, starts the run, ends) and `entry/opencode-relay.md` (an opencode `/relay <brief>` command).

## What it relies on

| Needed                                           | Used for                                                       | Where the code expects it                                                                                                     |
| ------------------------------------------------ | -------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| Windows, PowerShell 5.1                          | detached driver launch, pings, the vouch dialog                | `relay/R/commands.R` (`launch_detached`), `relay/R/programs.R`                                                                |
| R 4.6 with **renv**                              | the relay itself (about 7,300 lines in `relay/R/`)             | `renv.lock`; `relay.R` activates the project library                                                                          |
| Git for Windows (**Git Bash**)                   | the test command runs as `bash -c`                             | `%LOCALAPPDATA%\Programs\Git\bin\bash.exe` (per-user install), `programs.R`                                                   |
| git, Node.js                                     | git everywhere; Node runs the send gate                        | on `PATH`                                                                                                                     |
| **opencode** with a provider for the coder model | Qwen's rounds                                                  | newest WinGet install `SST.opencode_*`, `programs.R`                                                                          |
| An OpenAI-compatible model endpoint              | the coder: `scilifelab/Qwen/Qwen3.8-27B` on SciLifeLab OpenLLM | `QWEN_MODEL` in `relay/R/qwen.R`; limits in `relay/config/oc_relay.json`; the provider and key in your global opencode config |
| **Claude Code** CLI, logged in                   | reviews (Opus) and takeovers (Sonnet)                          | `%USERPROFILE%\.local\bin\claude.exe`, `programs.R`; flags in `relay/R/claude.R` (`claude_run`)                               |
| `~/.claude/llm-egress-policy.json`               | the send gate's list of governed projects                      | read by `guard/oc_data_guard.js` (`loadConfig`)                                                                               |
| `toast.ps1`                                      | the ping (desktop toast and phone push)                        | `%LOCALAPPDATA%\onboard-tools\toast.ps1`, `programs.R`; called in `relay/R/briefing.R`                                        |

Local state lives outside the repo: run folders in `%LOCALAPPDATA%\llm-relay-work\` (override: `RELAY_WORK`),
logs, briefs and the guard's allow list in `%LOCALAPPDATA%\llm-relay\` (override: `RELAY_STATE`).

## Data protection (the parts you may not need)

Carl works with GDPR-regulated human data, so the relay carries safeguards that a colleague without such data may
want to simplify rather than port:

- **Sensitivity classes a-d** (`routing/ROUTING.md`). Only class `a` (nothing sensitive) passes the gate; b-d are
  refused before anything is sent. A brief must still carry `class: a`.
- **The send gate** (`relay/node/gate_scan.mjs`, using `guard/oc_data_guard.js`) scans for identifier shapes taken
  from each governed project's `doc/identifiers.tsv`, plus Swedish personnummer with a valid check digit. **It fails
  closed:** without a readable `~/.claude/llm-egress-policy.json` every run stops at the gate. From reading
  `loadConfig` (not tried): a policy of `{"governed_projects": [], "deny_extensions": []}` leaves only the
  personnummer check. A false alarm is cleared with `/vouch <file>` in opencode (`guard/oc_data_guard_vouch.mjs`,
  a Windows dialog); the vouch is stored by the file's sha256.
- **The opencode data guard** (`guard/`) is a separate opencode plugin for everyday opencode use: it withholds tool
  output that holds an identifier. The relay does not need it to run, only the gate code it shares.
- **Outside-world fingerprints** (`outside_stop_tier()` in `relay/R/checks.R`): the run stops if guards, the egress
  policy, `~/.claude` settings, hooks, skills, agents, commands, opencode config, git config or the relay's own code
  change during a run. On Carl's machine Claude Code's own skill sync once tripped this. On a machine without those
  safeguards, consider trimming the list.

## Getting it to run elsewhere

Nothing below has been tried; it is where to look, from reading the code.

**On another Windows machine** (likely the smaller job):

- Install R 4.6, then in the repo folder `Rscript -e "renv::restore()"`.
- Git: a system-wide Git install is not found; change `git_bash_path()` in `relay/R/programs.R`.
- opencode: if not installed through WinGet, change `opencode_path()` (for example to `on_path("opencode")`).
- Claude Code: if `claude.exe` is not in `%USERPROFILE%\.local\bin`, change `real_program()`.
- The coder model: define your provider (SciLifeLab OpenLLM, or a local server such as LM Studio or Ollama
  through an OpenAI-compatible endpoint) in your global opencode config, then set `QWEN_MODEL` in
  `relay/R/qwen.R` and the model's context/output limits in `relay/config/oc_relay.json`. The relay passes that
  file as `OPENCODE_CONFIG`, which merges with the global config (`stage2/FACTS.md`, fact 2). A local model is
  slower and weaker than Qwen3.8-27B on OpenLLM: raise the round caps (`QWEN_CAPS_MIN`, `QWEN_CONTINUE_CAP_MIN`,
  `QWEN_MAX_CONTINUATIONS` in `qwen.R`; the implement round now gets 120 min plus two 60-min continuations).
- Pings: put your own notifier in place of `toast.ps1` (the `toast` entry in `real_program()`), or let it fail: from
  the code, a failed ping is logged, not fatal (not tried).
- The gate: give it an egress policy file (above), or change the gate.
- The front door: `entry/relay-start/SKILL.md` names Carl's paths (`C:/Users/carbr446/...`); copy it to
  `~/.claude/skills/relay-start/` and change them.
- Line endings: the relay clones with `core.autocrlf=false`. A vouch made on a CRLF checkout now also records the LF
  form (commit `1e4f390`).

**On a Mac** (a port, not a configuration):

- Paths are built as Windows paths throughout: `native_path()` in `relay/R/paths.R` turns `/` into `\`, and
  `local_app_data()` is required by `programs.R`. Both need a platform switch; `RELAY_WORK` and `RELAY_STATE` can
  already point the state elsewhere.
- Programs: `Rscript.exe`, `claude.exe`, Git Bash and `powershell.exe` are looked up by Windows names and places
  (`programs.R`). On a Mac, `bash`, `Rscript`, `opencode` and `claude` are on `PATH`.
- The detached driver is started with PowerShell `Start-Process` (`launch_detached()` in `commands.R`); replace it
  with a detached `processx` process or `nohup`.
- `PATH` is joined with `;` when the test command runs (`test_counts()` in `checks.R`) and split on `;` in
  `points_into_root()` (`programs.R`); a Mac needs `:`.
- Claude permission rules for reviews are built from Windows paths (`perm_path()` and `review_deny_rules()` in
  `claude.R`; background in `stage2/FACTS.md`, facts 3 and 7).
- Pings and the vouch dialog are PowerShell; the guard keeps its state under `~/AppData/Local/llm-relay`.
- Process handling uses `processx` and `ps`, which are cross-platform.
- The tests (`relay/tests/testthat/`) assume Windows in places; expect to adapt them along with the code.

## Results so far

- **Stage 2 trial** (2026-11-14 to 16, three real tasks with a plan stage; `stage2/RESULTS.md`): the code passed its
  tests and reviews, but the relay did **not** save Claude quota (1.7 times a Claude-only estimate, pooled), mostly
  because Opus reviewed Qwen's plans many times. It also stopped too often (10 stops over 3 runs).
- **Step 0** (2026-11-23, one approved 8-task plan run both ways: the relay with `plan_stage: no`, and Claude Code's
  normal subagent-driven development):
  - both branches pass the same 589 tests;
  - Claude usage: the relay made one Opus review call (0.79M tokens, 16k output) against about 104M tokens for the
    Claude-only run (652k output); by the relay's weighting (an Opus token counts 2.3) 1.8M against about 228M. The
    Claude-only figure is inflated by its controller carrying the whole planning conversation;
  - Qwen used 37.9M input tokens over 297 turns, and the run took 3.5 h of working time against about 2 h;
  - quality: the relay's single end review missed a race (a 30-second refresh could undo a settings change in
    flight) that the per-task reviews of the Claude-only run caught;
  - the relay stopped three times, all for causes outside the task (two gate false alarms, one outside change).
- **Build 1 period** (2026-11-17 to 30): about 50 runs on real tasks in several repositories. A count over the first
  14 (to 2026-11-28): 71 h working, 95 h waiting at stops (60 stops: outside 21, gate 12, harness 12, a question for
  the owner 9, a ceiling 6); size was the clearest signal: 7 of 9 runs up to 600 changed lines merged as they were,
  0 of 5 over 1000.
- The quota weight behind "an Opus token counts 2.3": `quota_check/PLAN.md`.

## Reading guide

| To understand                                                            | Read                                                                                                                          |
| ------------------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------- |
| Why it exists and the design decisions (classes, gate, stops, takeovers) | `docs/superpowers/specs/2026-10-29-stage2-relay-design.md`                                                                    |
| What is planned next (checkpoint reviews, Python support)                | `docs/superpowers/specs/2026-11-17-relay-build1-design.md`, `docs/superpowers/plans/2026-11-17-relay-build1.md`               |
| Facts about opencode and Claude Code behaviour the code relies on        | `stage2/FACTS.md`                                                                                                             |
| How it performed, incidents, accepted risks                              | `stage2/RESULTS.md`                                                                                                           |
| The sensitivity classes                                                  | `routing/ROUTING.md`                                                                                                          |
| The vouch rule and the check at `continue` (option A, the newest work)   | `docs/superpowers/specs/2026-11-27-option-a-vouch-rule-design.md`, `docs/superpowers/plans/2026-11-27-option-a-vouch-rule.md` |
| Rules for agents working in this repository                              | `../AGENTS.md`                                                                                                                |

Code comments cite rulings ("ruling T6.2", "round 1, I3"); they refer to review rounds recorded during the build
and are explained in the comment itself.

## Tests

```
Rscript -e "testthat::test_dir('relay/tests/testthat', stop_on_failure = TRUE)"    # the relay (Windows only), from distributor/
node --test guard/test_oc_data_guard.mjs                                            # the data guard (any OS, Node 22+)
node --test relay/node/test_gate_scan.mjs                                           # the send gate (any OS, Node 22+)
```

The relay tests never start the real opencode, Claude or toast: they use the fakes in `relay/tests/fakes/`
(`RELAY_FAKE_<PROGRAM>`), and test mode refuses the real programs.

## Folders

| Path                         | What                                                                                          |
| ---------------------------- | --------------------------------------------------------------------------------------------- |
| `relay.R`, `relay/R/`        | the relay: entry point and code (`commands.R` for the commands, `driver.R` for the run steps) |
| `relay/prompts/`             | the prompts sent to Qwen and Claude                                                           |
| `relay/node/`                | the send gate scanner and opencode usage statistics                                           |
| `relay/config/oc_relay.json` | opencode settings for the relay's rounds                                                      |
| `relay/tests/`               | `testthat` tests and fake programs                                                            |
| `entry/`                     | the two front doors (Claude Code skill, opencode command)                                     |
| `guard/`                     | the opencode data guard and `/vouch`                                                          |
| `routing/`                   | the sensitivity classes                                                                       |
| `stage2/`                    | facts, trial results, example briefs, the toy task (`stage2/toy/`, `stage2/make_toy_repo.R`)  |
| `quota_check/PLAN.md`        | how the quota weight of an Opus token was measured                                            |
| `docs/superpowers/`          | design specs and implementation plans                                                         |
