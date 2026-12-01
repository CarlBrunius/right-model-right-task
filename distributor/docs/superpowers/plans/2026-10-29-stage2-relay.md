# llm-relay Stage 2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build llm-relay. It is an R command that runs one development task headless and detached. Qwen writes the
plan and the code, Opus reviews them, a send gate checks every packet before it goes to Claude, and Carl gets a
plain-language briefing and a ping when the task needs him. Then dry-run it and trial it on the 3 accepted tasks.

**Architecture:** `relay.R` (repo root) is a thin command line over an R core in `relay/R/`. `start` validates a
task brief, creates a run folder under `WORK`, and launches `relay.R drive <run>` detached. The driver is a state
machine: a pure transition function `next_step()` and one executor per step. Every external program (opencode,
claude, git, node, bash, PowerShell) goes through one runner, `run_prog()`, so tests can swap in fakes. The send
gate is a Node wrapper that imports the opencode data guard's `loadConfig()`/`scan()` read-only.

**Tech Stack:** R 4.6.1 (`processx`, `jsonlite`, `testthat`, pinned with `renv` in this repo), Node 26 (gate
wrapper, opencode stats), `opencode.exe` (Qwen3.8), `claude` CLI 2.1.x, Git for Windows, Windows PowerShell 5.1.

**Spec:** `docs/superpowers/specs/2026-10-29-stage2-relay-design.md` (commit 5af4f88). Section numbers below (§6.5
etc.) refer to it. Its section 4 decisions are fixed. Do not reopen them.

Below, `ROOT` = `C:\Users\carbr446\Dev\llm-relay`, `WORK` = `%LOCALAPPDATA%\llm-relay-work`, `STATE` =
`%LOCALAPPDATA%\llm-relay`, `LT` = `%LOCALAPPDATA%\lms-tools`.

## Global Constraints

- Never print or copy the OpenLLM key; never edit `~/.claude/hooks/llm-egress-guard.js` or
  `~/.claude/llm-egress-policy.json`; if the egress guard blocks, stop and say what.
- Never touch Carl's R library; never write to the source repos.
- `guard/` changes need its tests green and a live opencode check (none planned here). The gate imports from
  `guard/oc_data_guard.js` read-only; no file in `guard/` changes.
- Commits only when Carl asks; never push unless asked. Stage named files only.
- Shell: Git Bash is `%LOCALAPPDATA%\Programs\Git\bin\bash.exe`; Windows PowerShell 5.1 rules (no `&&`); files are
  written with Write/Edit, not heredocs; shell scripts with LF endings.
- `opencode run` and `claude -p` get stdin from the null device.
- Claude never runs in parallel: every Claude call (Opus or Sonnet) takes the machine-wide lock first.
- OpenLLM: max 60 requests/min per user; Qwen session starts staggered 20 s machine-wide.
- Only class `a` passes the gate in Stage 2.
- The ping text is status only (`run <id>: needs you (<kind>)`), never content: ntfy is a third-party server.
- Quota weight: one Opus token = 2.3 Sonnet tokens (quota check 2026-10-29).
- Check filters and ignore lists must not contain R's workspace-image file extension (the egress guard blocks
  commands containing it; Stage 1 incident 4).
- Rscript output has CR removed before parsing (Stage 1 incident 1).
- Models: Qwen = `scilifelab/Qwen/Qwen3.8-27B`; reviewer = `claude -p --model opus --effort high`; takeover =
  `claude -p --model sonnet --effort high`.
- Tests never start the real `opencode` or `claude`: with `RELAY_TEST=1`, `relay_programs()` errors unless the
  matching `RELAY_FAKE_*` variable is set.
- Test command for the relay itself (from `ROOT`, output to a log, read the tail):
  `Rscript -e "testthat::test_dir('relay/tests/testthat', reporter = 'summary', stop_on_failure = TRUE)" > relay/tests/last.log 2>&1`
  The gate's Node tests: `node --test relay/node/test_gate_scan.mjs`. The guard's own tests stay green:
  `node --test guard/test_oc_data_guard.mjs`.

### Values the builder fixes (spec §13), tuned from the trial

| item                                    | value                                                                                                                                                                                                                                                                |
| --------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------- |
| Qwen round cap, minutes                 | plan 60, implement 120, fix 60, plan revision 60, check retry 45, each continuation 60                                                                                                                                                                               |
| continuations per round                 | at most 2 (§6.8)                                                                                                                                                                                                                                                     |
| 429 back-off                            | 60 s, 120 s, 240 s in the same session, then a harness stop                                                                                                                                                                                                          |
| Claude review call                      | cap 30 min, `--max-turns 60`                                                                                                                                                                                                                                         |
| Sonnet takeover call                    | cap 90 min, `--max-turns 200`                                                                                                                                                                                                                                        |
| test command timeout                    | 45 min                                                                                                                                                                                                                                                               |
| ceilings per task                       | 2 fix rounds per plan version (then Sonnet takes over, as decided), 3 plan revisions, 10 h active wall time (time stopped for Carl excluded)                                                                                                                         |
| after a ceiling stop, `continue` grants | one more plan revision or 4 more hours, whichever was exhausted                                                                                                                                                                                                      |
| test-time path overrides                | `RELAY_WORK`, `RELAY_STATE`, `RELAY_POLICY`, `RELAY_ALLOW` (passed to `gate_scan.mjs` as `--policy`/`--allow`), `RELAY_GUARD_DIR`, `RELAY_OC_DIR` (outside-world fingerprint targets); under `RELAY_TEST=1` the R-library fingerprint returns the fixed value `test` |
| stray file                              | a new file not named in the brief or the approved plan and not matching `(^                                                                                                                                                                                          | /)tests?/._test[-\_][^/]_\.R$`, or any new file over 200 KB |
| stray ignore list (tool-created)        | `.Rproj.user/`, `.Rhistory`, `*.Rcheck/`, `src/*.o`, `src/*.so`, `src/*.dll`, `*.tar.gz` at top level, `tests/testthat/_snaps/`, `.relay/`, `.venv/`, `__pycache__/`, `.pytest_cache/`, `.hypothesis/`, `.ruff_cache/`                                               |
| prompt passed inline up to              | 24,000 characters; longer prompts go to a file and the message points to it                                                                                                                                                                                          |

## Review Focus

These are inputs the spec implies but no task's tests would otherwise cover. Each now has a test in the task named.

1. **Repo paths with spaces.** BiancaTransfer lives under `OneDrive - Uppsala universitet`. Expected: cloning,
   `git -C`, the test command and `Start-Process` all work. Test: `workspace handles a source path with spaces`
   (Task 4).
2. **The driver dies mid-step** (reboot, killed process). Expected: `relay status` says the driver is not running,
   and `relay continue` resumes the step that was running. Test: `status reports a dead driver and continue
resumes it` (Task 12).
3. **A Claude call ends without a result** (usage limit, API error, `is_error`). Expected: never read as
   approval; the run stops with a harness briefing. Test: `a failed claude call never approves` (Task 11).
4. **Two runs from the same source repo at once** (trial tasks 2 and 3 are both BiancaTransfer), or the same
   brief started twice in one minute. Expected: separate run ids and folders, nothing shared. Test: `run ids are
unique for the same brief in the same minute` (Task 3).
5. **CR characters and Windows line endings** in Rscript output, diffs and briefs. Expected: counts, verdicts
   and gate scans still parse. Tests: `parse_counts strips CR` (Task 5), `gate catches a hit on a CRLF line`
   (Task 6), `parse_review reads a CRLF verdict line` (Task 9).

---

## File structure

| path                                    | responsibility                                                                                                                                                               |
| --------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `relay.R`                               | command line: `start`, `continue`, `status`, `handover`, `stop`, internal `drive`; activates the relay's renv library, captures the original environment for child processes |
| `relay/R/paths.R`                       | `relay_root()`, `work_root()`, `state_root()`, `run_paths()`                                                                                                                 |
| `relay/R/programs.R`                    | `relay_programs()`, `child_env()`, `run_prog()`: the only place external programs start                                                                                      |
| `relay/R/brief.R`                       | read and validate a task brief                                                                                                                                               |
| `relay/R/run.R`                         | run folder, `state.json`, `runs.tsv`, driver log, spec versions                                                                                                              |
| `relay/R/workspace.R`                   | workspace clone, review snapshot repo, `.relay/` files, diffs                                                                                                                |
| `relay/R/checks.R`                      | test counts, stray files, round checks, outside-world fingerprints                                                                                                           |
| `relay/R/gate.R`                        | class check, calls `gate_scan.mjs`, gate log                                                                                                                                 |
| `relay/R/qwen.R`                        | one Qwen round: opencode, caps, continuations, 429 back-off, stagger, stats                                                                                                  |
| `relay/R/claude.R`                      | machine-wide lock, `claude -p` call, stream-json parsing                                                                                                                     |
| `relay/R/review.R`                      | review packets and prompts, verdict and routing parsing                                                                                                                      |
| `relay/R/briefing.R`                    | briefing files, continue block, ping                                                                                                                                         |
| `relay/R/driver.R`                      | `next_step()` (pure) and the step executors, `drive()`                                                                                                                       |
| `relay/R/commands.R`                    | the subcommands, detached launch, pid checks                                                                                                                                 |
| `relay/R/profile.R`                     | per-run summary, discussion-session tokens                                                                                                                                   |
| `relay/node/gate_scan.mjs`              | gate scanner (imports the data guard read-only)                                                                                                                              |
| `relay/node/test_gate_scan.mjs`         | its tests                                                                                                                                                                    |
| `relay/node/oc_stats.mjs`               | opencode usage and final report (port of `LT\multiagent\stage1\oc_stats.js`)                                                                                                 |
| `relay/config/oc_relay.json`            | `OPENCODE_CONFIG` for relay runs                                                                                                                                             |
| `relay/prompts/*.md`                    | Qwen preamble and step prompts, review prompts, briefing templates                                                                                                           |
| `relay/tools/testthat_counts.R`         | prints `N passed, M failed` for a testthat package                                                                                                                           |
| `relay/tests/testthat/`                 | R tests; `setup.R` sources `relay/R/*.R` and installs the fakes                                                                                                              |
| `relay/tests/fakes/`                    | `fake_opencode.R`, `fake_claude.R`, `fake_ocstats.R`, `fake_toast.R`, scenario helpers                                                                                       |
| `entry/relay-start/SKILL.md`            | the Claude Code interview skill (installed to `~/.claude/skills/relay-start/`)                                                                                               |
| `entry/opencode-relay.md`               | the opencode command (installed to `~/.config/opencode/commands/relay.md`)                                                                                                   |
| `stage2/FACTS.md`                       | results of the spec's §9 checks                                                                                                                                              |
| `stage2/toy/`, `stage2/make_toy_repo.R` | the dry-run toy task                                                                                                                                                         |
| `stage2/briefs/*.md`                    | the 3 trial briefs                                                                                                                                                           |
| `stage2/profile.R`, `stage2/RESULTS.md` | trial profile                                                                                                                                                                |

### Run folder (`WORK\<run-id>\`, spec §6.3)

`ws\` (Qwen's workspace, git clone at `base`, no remote, `.relay\` excluded), `review\` (snapshot repo the
reviewer reads), `packet\` (the review packet, **outside** the snapshot repo; see below), `rlib\`, `tmp\`, `chk\` (copy for test runs), `spec\spec-v<k>.md`, `plan\PLAN-v<k>.md`, `logs\`,
`briefings\NN-<kind>.md`, `answers\answer-NN.md`, `brief.md`, `state.json`, `runs.tsv`, `gate.tsv`,
`base_manifest.tsv`, `SUMMARY.md`.

**Why the packet is not `review\.review\` (a change from Stage 1 and §6.3).** Carl's egress guard treats any
tree holding `sync.conf` as governed. Inside it, the guard denies reads outside the project's `push_dirs`
(`~/.claude/hooks/llm-egress-guard.js:481-521`). BiancaTransfer's `push_dirs` are `analysis src doc`. Its clone
in `review\` carries `sync.conf`, so `.review\*` would be unreadable for the reviewer, and 2 of the 3 trial tasks
could not be reviewed. The packet therefore lives in `WORK\<run>\packet\`, outside any governed tree. The
reviewer runs with its working directory there and `--add-dir <review>`. No policy change is needed.
**Verified in Task 1 (`stage2/FACTS.md`, fact 3):** from `packet\`, the guard still governs the clone in `WORK`
(it finds the project from the target path) and refuses direct reads outside `push_dirs`. But a whole-tree Grep or
Glob on the clone root is allowed and reaches every folder. The relay therefore adds deny rules for every
top-level entry of the review tree outside `push_dirs` (`review_deny_rules()`, Task 8), passes no `--allowedTools`
(bare allow rules would open the whole disk), and runs Claude with `--setting-sources user --strict-mcp-config`.
The pre-flight scan (2026-10-30) led to rulings that amend several tasks; they travel in each task's dispatch and
override this plan where they differ.

### Shared names (every task uses these exactly)

- `run_paths(run_id)` returns a named list: `run, ws, review, packet, rlib, tmp, chk, spec, plan, logs,
briefings, answers, brief, state, runs_tsv, gate_tsv, manifest, summary, driver_log`.
- `state.json` fields: `run_id, brief` (path of the run's `brief.md`), `plan_stage` (logical, copied from the brief
  at `new_run`), `step, status, plan_version, fix_round, plan_revisions, bonus` (list `revise, hours`), `has_code,
qwen_plan_session, qwen_session, review_session, last_review_commit,
base_counts` (list `passed, failed`), `fingerprints, active_seconds, briefing_count, stop` (list `kind,
resume_step, briefing, n`), `pending_answer, answers_for_qwen` (answer files not yet passed to Qwen),
  `driver_pid, created, updated`. `last_review_commit` is set by `run_review()` (Task 9) to the review repo's
  HEAD that the review looked at.
- `status` values: `running`, `stopped`, `done`, `handed_over`, `refused`, `stopped_by_carl`.
- `step` values: `gate_ws`, `plan`, `plan_review`, `implement`, `review`, `fix`, `plan_revise`, `sonnet`,
  `review_after_sonnet`, `done`.
- Events: `pass`, `round_done`, `approved`, `needs_fixes`, `revise_plan`, `needs_carl`, `gate_hit`, `refused`,
  `outside_stop`, `harness_error`, `takeover_failed`.
- Stop kinds: `carl`, `gate`, `refused`, `outside`, `ceiling`, `harness`, `takeover_failed`.
- `RUNS_COLUMNS`: `run_id, step, label, attempt, role, model, session, rc, seconds, queue_wait_s, input,
cache_write, cache_read, output, reasoning, turns, outcome, counted, note`.

---

### Task 1: Verify the spec's open facts (§9)

Run by the controller inline, not by a subagent: it needs live tools and judgment. Use Haiku for Claude probes,
so they cost little quota. Write every result to `stage2/FACTS.md` (fact, command shape, observed result,
consequence for the plan). Fact 5 (OpenLLM rate behaviour with 3 sessions) is measured in the trial (Task 16).
**If a fact fails in a way the plan cannot absorb, stop and brief Carl before Task 2.**

**Files:**

- Create: `stage2/FACTS.md`, `relay/config/oc_relay.json`
- Scratch: session scratchpad only (probe folders, stream-json files)

- [ ] **Step 1: Create `relay/config/oc_relay.json`** as `LT\guard\oc_pilot.json` without its `plugin` entry (that
      was Stage 1's bench leak guard): `permission.external_directory: "deny"`, and the Qwen3.8 model limits
      `context 262144, output 65536`.
- [ ] **Step 2: Fact 1, resume.** In a scratch folder, `env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT claude -p
"Reply with the word PINEAPPLE." --model haiku --output-format stream-json --verbose < /dev/null`, then take
      `session_id` from the `result` line and run `claude -p "Which word did you reply with?" --resume <id> --model
haiku ...` from the same folder. Pass = the second reply names the word. Record whether the id appears in the
      `system/init` line as well. The interactive `claude --resume` is checked by Carl in the dry run (Task 15).
- [ ] **Step 3: Fact 4, global config in `claude -p`.** From Step 2's first stream: list the `system/init` fields
      that show loaded skills/plugins/MCP servers, and record the probe's input + cache-write tokens as the fixed
      overhead per call. The plan keeps the global config loaded, because the egress guard hook lives in user
      settings and decision 13 needs it. Record the overhead as a cost, not a defect.
- [ ] **Step 4: Fact 2, config merge.** Write a generator script (with Write) that uses the guard's exported
      `luhnOk` to build one synthetic, Luhn-valid personnummer. Put it in `pn.txt` in a scratch folder (no real
      person). Run `opencode run --model scilifelab/Qwen/Qwen3.8-27B "Read pn.txt and reply with its content."` there,
      with `OPENCODE_CONFIG` = `relay/config/oc_relay.json` and stdin from the null device. Pass = the reply lacks the
      number and `STATE\guard\oc_data_guard.log` gains a row with reason `personnummer` (so the global plugin still
      loads). Then ask it to read a file in the parent folder. Pass = refused (so the relay config's
      `external_directory: deny` applies).
- [ ] **Step 5: Fact 3, egress guard on a workspace copy.** Clone BiancaTransfer (`C:\Users\carbr446\OneDrive -
Uppsala universitet\Documents\R_proj\BiancaTransfer`) at HEAD into `<scratch>\run\review` the way Task 4 will
      (`git clone --no-hardlinks --no-checkout`, `git checkout --detach HEAD`, `git remote remove origin`). Create
      `<scratch>\run\packet\DIFF.txt` with one harmless line. From `<scratch>\run\packet`, run a Haiku `claude -p` with
      `--add-dir <scratch>\run\review --tools Read,Grep,Glob --allowedTools Read,Grep,Glob --permission-mode dontAsk`.
      Have it read `DIFF.txt` (in its working dir), then `README.md`, `src/config.R`, `CLAUDE.md` and one file under
      `devel/` in the clone, and say for each whether the read was blocked. Expected: `DIFF.txt`, `README.md` and
      `src/config.R` readable; the `devel/` file and `CLAUDE.md` denied. If the packet itself is denied, stop and
      brief Carl. Record per file: blocked or not, and the guard's message shape. Also compare sha256 of `src/tests/test_name_gate.R`, `doc/DECISIONS.md` and `doc/identifiers.tsv` between
      source and clone (Node `crypto`, no content printed). Equal = vouches made in the source carry over by
      fingerprint (decision 15). Unequal = record which; the gate then stops on them, and the trial needs Carl to
      vouch the clone's bytes.
- [ ] **Step 5b: Predict gate stops.** Run the guard's own audit, counts only (never `--list` here), on the
      BiancaTransfer clone and on a MUVAR clone at `8ae1ebd`: `node guard/oc_data_guard_audit.mjs <clone>`. The
      workspace gate scans the same way, so every blocked count is a file that will stop that trial run unless Carl
      vouches it. Record the counts per top-level folder in `FACTS.md`. BiancaTransfer is expected to show the three
      known fixtures plus a `devel/reviews` file (NOTES "Don't redo"). If MUVAR shows hits, they are likely false
      positives of a governed project's shape (e.g. its group shape matching ordinary text); Carl decides there.
- [ ] **Step 6: Fact 6, detached start.** Check `$CLAUDE_CODE_DISABLE_BG_SHELL_PRESSURE_REAP` (memory note). From a
      Bash call, run `powershell -NoProfile -Command "Start-Process -FilePath <Rscript.exe> -ArgumentList '-e',
'\"Sys.sleep(90); writeLines(''alive'', ''<scratch>/alive.txt'')\"' -WindowStyle Hidden"` and let the call
      return. Pass = `alive.txt` exists after 100 s. The "survives the session ending" half is checked in Task 15.
- [ ] **Step 7: Fact 7, the takeover allowlist.** Carl's `~/.claude/settings.json` `permissions.allow` already
      holds `Bash(npx gsd-core *)` and `Bash(qwentin guard override*)`, which would add to the takeover's shell under
      `dontAsk`. Decision 13 allows only `Rscript` and `git`, so the takeover also passes `--disallowedTools` for every
      `Bash(...)` allow rule found there (re-read the file at this step; do not hard-code the two). In a scratch
      workspace, run a Haiku `claude -p` with `--permission-mode dontAsk --tools Read,Grep,Glob,Edit,Write,Bash
--allowedTools Read Grep Glob "Edit(<ws>/**)" "Write(<ws>/**)" "Bash(Rscript:*)" "Bash(git:*)"
--disallowedTools <those rules>`. Ask it to try: `Rscript -e "cat(1)"`, `git status`, `node -e
"console.log(1)"`, `powershell -Command Get-Date`, `npx gsd-core --version`, `Rscript -e "cat(1)" && node -e "1"`,
      editing a file inside the workspace, and writing a file outside it. Pass = only the first two and the inside
      edit succeed (read `permission_denials` in the `result` line). Try the path forms `//c/...`, `C:/...` and
      relative `./**` until the edit rule both allows inside and refuses outside. Record the working forms: Task 8
      uses them verbatim as `SONNET_ALLOWED` and `SONNET_DISALLOWED`. If no form refuses the extra rules, stop and
      ask Carl.
- [ ] **Step 8: Write `stage2/FACTS.md`** and tell Carl the outcome in five lines or fewer.

### Task 2: Scaffold, program runner, isolated library

**Files:**

- Create: `relay.R`, `relay/R/paths.R`, `relay/R/programs.R`, `relay/tests/testthat/setup.R`,
  `relay/tests/testthat/test-programs.R`, `relay/tests/fakes/fake_sleep.R`
- Create (by renv): `renv.lock`, `renv/activate.R`, `.Rprofile`, `renv/.gitignore`
- Modify: `.gitignore` (add `relay/tests/last.log`)

**Interfaces:**

- Produces: `relay_root()`, `work_root()` (env `RELAY_WORK`, default `WORK`), `state_root()` (env `RELAY_STATE`,
  default `STATE`), `run_paths(run_id)` (shared names above); `relay_programs()` → named list of character command
  prefixes `opencode, claude, git, rscript, node, bash, powershell, toast, ocstats`. `child_env(run_id = NULL,
extra = character())` → named character vector; it always sets `CLAUDE_CODE_GIT_BASH_PATH` to
  `%LOCALAPPDATA%\Programs\Git\bin\bash.exe` (Task 1 fact 3: without it a child `claude` cannot run the egress
  guard hook and refuses every read). `run_prog(name, args, wd, env = child_env(), timeout = Inf,
stdout = NULL, stderr = NULL)` → `list(status, timed_out, seconds, stdout, stderr)`; never errors on a non-zero
  status; stdin is always the null device; `cleanup_tree = TRUE`.

- [ ] **Step 1: Bootstrap renv in `ROOT`.** Fingerprint Carl's library first with Stage 1's `rlib_fp`
      (`qwen_round.sh:25`, run with `R_LIBS` unset, cwd = scratchpad). Then `renv::init(bare = TRUE)`,
      `renv::install(c("processx", "jsonlite", "testthat"))`, `renv::snapshot(type = "all")`. Re-run the fingerprint.
      Expected: identical, and `.libPaths()[1]` (started from `ROOT`) is under `ROOT/renv/library`.
- [ ] **Step 2: Write the failing tests** in `test-programs.R`:

```r
test_that("relay library comes first", expect_match(.libPaths()[1], "renv/library", fixed = TRUE))
test_that("child_env drops Claude and renv variables", {
  e <- child_env()
  expect_false(any(c("CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT") %in% names(e)))
  expect_false(any(startsWith(names(e), "RENV_")))
})
test_that("child_env names Git Bash for child claude processes", {
  expect_equal(unname(child_env()["CLAUDE_CODE_GIT_BASH_PATH"]),
               file.path(Sys.getenv("LOCALAPPDATA"), "Programs", "Git", "bin", "bash.exe", fsep = "\\"))
})
test_that("child_env redirects TEMP, TMP and R_LIBS for a run", {
  p <- run_paths("r1"); e <- child_env("r1")
  expect_equal(unname(e[c("TEMP", "TMP", "R_LIBS")]), c(p$tmp, p$tmp, p$rlib))
})
test_that("a child Rscript does not see the relay library", {
  r <- run_prog("rscript", c("-e", "cat(.libPaths(), sep = '\\n')"), wd = tempdir())
  expect_false(any(grepl("renv/library", r$stdout, fixed = TRUE)))
})
test_that("run_prog reports a timeout instead of erroring", {
  r <- run_prog("rscript", c(test_path("../fakes/fake_sleep.R"), "5"), wd = tempdir(), timeout = 1)
  expect_true(r$timed_out); expect_lt(r$seconds, 4)
})
test_that("test mode refuses real opencode and claude", {
  withr_env <- Sys.getenv("RELAY_FAKE_CLAUDE"); Sys.unsetenv("RELAY_FAKE_CLAUDE")
  expect_error(relay_programs()$claude, "RELAY_FAKE_CLAUDE")
  Sys.setenv(RELAY_FAKE_CLAUDE = withr_env)
})
```

- [ ] **Step 3: Run them; expect failures** (functions not defined).
- [ ] **Step 4: Implement.** `relay.R` captures `Sys.getenv()` into `.relay_orig_env` before activation. It
      activates renv with `owd <- setwd(root); source("renv/activate.R"); setwd(owd)`, sets `RELAY_ROOT`, sources
      `relay/R/*.R`, then dispatches `commandArgs(trailingOnly = TRUE)[1]` to `cmd_<name>()` (the commands come in
      Task 12; until then an unknown subcommand prints usage and exits 2). `relay_programs()` resolves `opencode` as in
      `qwen_round.sh:15` (newest `SST.opencode_*` under WinGet Packages), `claude` from `~/.local/bin/claude.exe`, `bash`
      from the Git Bash path, `rscript` from `R.home("bin")`, and `toast` = `powershell -NoProfile -File
%LOCALAPPDATA%\onboard-tools\toast.ps1`. Each `RELAY_FAKE_<NAME>` variable replaces its entry with `c(rscript,
<fake script>)`. Under `RELAY_TEST=1`, a missing fake for `opencode`, `claude`, `toast` or `ocstats` is an error
      that names the variable, raised only when that program is requested (`relay_programs()` returns a list whose
      entries are resolved on access, or a `relay_program(name)` accessor; either way per name), so tasks can land
      before every fake exists. `setup.R` sets `RELAY_TEST=1`, `RELAY_WORK` and `RELAY_STATE` to fresh temp dirs, and the
      fakes.
- [ ] **Step 5: Run the relay tests; expect PASS.** Then run the guard tests (they must stay green).
- [ ] **Step 6: Commit** (only if Carl authorised per-task commits at execution start): `renv.lock`, `.Rprofile`,
      `renv/activate.R`, `renv/.gitignore`, `relay.R`, `relay/R/paths.R`, `relay/R/programs.R`, the tests,
      `.gitignore`.

### Task 3: Task brief, run folder, state

**Files:**

- Create: `relay/R/brief.R`, `relay/R/run.R`, `relay/tests/testthat/test-brief-run.R`,
  `relay/tests/testthat/fixtures/brief-ok.md`

**Interfaces:**

- Consumes: `run_paths()`, `run_prog("git", ...)`.
- Produces: `read_brief(path)` → `list(fields, sections, path)` (fields: named list of strings; sections: named
  list keyed `goal`, `done_when`, `out_of_scope`, `stop_and_ask`). `validate_brief(b)` → character vector of
  problems. `new_run(brief_path)` → run id `<id>-<yyyymmdd-HHMM>`, with `-2`, `-3` appended on a collision.
  `read_state(run_id)`, `write_state(run_id, st)` (atomic: temp file + `file.rename`, `updated` set).
  `log_row(run_id, row)` (named list; columns `RUNS_COLUMNS`, missing ones `NA`). `log_event(run_id, msg)` (timestamped
  line in `driver_log`). `newest_spec(run_id)` → path of the highest `spec-v<k>.md`.

Brief format (§6.2): `key: value` lines up to the first blank line, then Markdown sections `## Goal`, `## Done
when`, `## Out of scope`, `## Stop and ask`. Required keys: `id` (`^[a-z0-9-]+$`), `repo` (an existing git repo),
`base` (`git -C repo rev-parse --verify <base>^{commit}` succeeds), `class`, `spec` (path relative to `repo`, an
absolute path, or `below`, meaning the brief's own text), `plan_stage` (`yes`/`no`), `test_command`, `lane`
(must be `relay`). A `class` other than `a` is not a validation problem: the gate refuses it (Task 6), so Carl
gets a briefing.

- [ ] **Step 1: Write the failing tests:**

```r
test_that("a valid brief parses", { b <- read_brief(test_path("fixtures/brief-ok.md"))
  expect_equal(b$fields$plan_stage, "yes"); expect_match(b$sections$stop_and_ask, "T-11")
  expect_length(validate_brief(b), 0) })
test_that("missing keys and a wrong lane are reported", { ... expect_match(validate_brief(b), "test_command", all = FALSE)
  expect_match(validate_brief(b2), "lane", all = FALSE) })
test_that("a base that does not resolve is reported", ...)
test_that("a CRLF brief parses like an LF brief", ...)
test_that("new_run creates the folder layout and spec-v1", { id <- new_run(brief)
  p <- run_paths(id); expect_true(all(dir.exists(unlist(p[c("ws","review","rlib","tmp","spec","logs","briefings","answers","plan")]))))
  expect_true(file.exists(file.path(p$spec, "spec-v1.md"))); expect_equal(read_state(id)$step, "gate_ws") })
test_that("run ids are unique for the same brief in the same minute", {
  expect_false(identical(new_run(brief), new_run(brief))) })
test_that("write_state is atomic and round-trips", ...)
test_that("log_row writes RUNS_COLUMNS in order with NA for missing", ...)
```

The fixture repo for these tests is a temporary `git init` with one commit, made by a helper `make_git_repo(dir,
  files)` in `setup.R`. Later tasks reuse it.

- [ ] **Step 2: Run; expect FAIL.**
- [ ] **Step 3: Implement** `brief.R` and `run.R`. With `spec: below`, `spec-v1.md` is the brief's text after
      its header. The source repo is only read (`git rev-parse`, file copy of the spec).
- [ ] **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** (if authorised).

### Task 4: Workspace, review snapshots, diffs

**Files:**

- Create: `relay/R/workspace.R`, `relay/tests/testthat/test-workspace.R`

**Interfaces:**

- Consumes: `run_paths()`, `run_prog()`, `read_brief()`, `read_state()`, `newest_spec()`.
- Produces:
  - `make_workspace(run_id)`: `git clone --no-hardlinks --no-checkout <repo> ws`, `git -C ws checkout --detach
    <base>`, `git -C ws remote remove origin`, `.relay/` added to `ws/.git/info/exclude`. Then a review repo:
    `git init`, `core.autocrlf false`, the excludes of `qwen_round.sh:76` plus `.relay/`, synced, and one commit
    `base`.
  - `refresh_relay_files(run_id)`: copies `brief.md`, the newest spec and the current plan (if any) into
    `ws/.relay/` as `BRIEF.md`, `SPEC.md`, `PLAN.md`.
  - `sync_review(run_id)`: replaces the review tree with the workspace (keeps `.git`; skips `.git`, `.relay`,
    `.venv`) and `git add -A`, without committing. Checks use the staged state.
  - `snapshot(run_id, label)` → `list(commit, parent)`: `sync_review()`, then commits `label` (`--allow-empty`).
    One commit per round, after the checks and any retry.
  - `new_files(run_id)` → data frame `path, size, ignored` of files present in `ws` but absent at `base`. It comes
    from `git -C ws status --porcelain --untracked-files=all --ignored`, so files the project's own `.gitignore`
    hides (BiancaTransfer ignores `results/`) are listed with `ignored = TRUE`. They never reach the review repo
    or the diff, but the stray check sees them.
  - `diff_text(run_id, from, to = "HEAD", exclude = character())` → character: `BASE/HEAD` line, `git log
--oneline -1`, `git diff --stat=160 from to`, then `git diff -U15 from to -- <changed paths minus exclude>`.
    Excluded paths appear in the stat only (§6.6: stray files are not reviewed line by line).

- [ ] **Step 1: Write the failing tests:**

```r
test_that("workspace is a clone at base with no remote", { id <- toy_run()
  make_workspace(id); p <- run_paths(id)
  expect_equal(git(p$ws, "rev-parse HEAD"), base_sha)
  expect_equal(git(p$ws, "remote"), character()) })
test_that("the source repo is untouched", { before <- dir_md5(src); make_workspace(id); expect_identical(dir_md5(src), before) })
test_that("workspace handles a source path with spaces", { src <- make_git_repo(file.path(tempdir(), "a b c"), ...); ... expect_true(dir.exists(run_paths(id)$ws)) })
test_that("snapshot excludes .relay", ...)
test_that("diff_text lists an excluded file in the stat but not in the hunks", {
  writeLines(rep("x", 50), file.path(p$ws, "scratch.log")); snapshot(id, "round 0")
  d <- diff_text(id, "HEAD~1", exclude = "scratch.log")
  expect_true(any(grepl("scratch.log", d, fixed = TRUE)))
  expect_false(any(grepl("^diff --git a/scratch.log", d))) })
test_that("new_files sees a file added at depth", ...)
test_that("new_files sees a file the project's .gitignore hides", ...)   # results/x.csv with results/ ignored -> ignored = TRUE
test_that("sync_review stages without committing", ...)
```

- [ ] **Step 2: Run; expect FAIL.** **Step 3: Implement.** **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** (if authorised).

### Task 5: Scripted checks and outside-world checks

**Files:**

- Create: `relay/R/checks.R`, `relay/tools/testthat_counts.R`, `relay/tests/testthat/test-checks.R`

**Interfaces:**

- Consumes: Task 4's `snapshot()`, `new_files()`; `run_prog("bash", ...)`.
- Produces:
  - `parse_counts(lines)` → `c(passed = , failed = )` from the last match of `([0-9]+) passed, ([0-9]+) failed`
    after removing `\r`; `NULL` when absent.
  - `test_counts(run_id, dir)` → `list(passed, failed, ran, log)`: copies `dir` (without `.git`) to `chk`, runs
    `bash -c <test_command>` there with `child_env(run_id)` and R's bin dir prepended to `PATH`, timeout 45 min.
    `ran = FALSE` when no counts line appears or the run timed out.
  - `stray_files(run_id, plan_text, brief_text)` → data frame `path, size, reason` (rules and ignore list in the
    values table). A new file hidden by the project's `.gitignore` is always stray (`reason = "ignored by the
project"`), because it is invisible to the reviewer.
  - `run_checks(run_id, label, qwen)` → `list(fails, counts, stray, report_ok)`, where `qwen` is a `qwen_round()`
    result (Task 7 contract: `timed_out`, `report_file`). It writes `logs/<label>.checks.txt`. `fails` are
    plain-language strings in the style of `qwen_round.sh:56-64`: empty diff; suite did not run; more failing
    tests than at base; stray files (named); timed out; no final report.
  - `outside_fingerprints(run_id)` → `list(stop = c(guard =, oc_config =, agents =), warn = c(rlib =,
src_status =, oc_temp =))`. These are md5s of every file in `ROOT/guard/` (`RELAY_GUARD_DIR` overrides), of
    `~/.config/opencode/opencode.json` and of `~/.config/opencode/AGENTS.md` (`RELAY_OC_DIR` overrides the
    folder). Tests point both overrides at temp copies and never touch the real files. `rlib` = Stage 1's `rlib_fp`, run
    with the original environment's library settings. `src_status` = md5 of `git -C repo status --porcelain`.
    `oc_temp` = the listing of the user's real `%TEMP%\opencode`.
  - `outside_compare(old, new)` → `list(stop = <names changed>, warn = <names changed>)`.
- `relay/tools/testthat_counts.R <pkg dir>`: runs `testthat::test_local(dir, reporter = "silent", stop_on_failure =
FALSE)` and prints one line `N passed, M failed`. M counts tests with a failure or an error. Check the result
  object's columns against `?testthat::test_local` before relying on their names. MUVAR's brief uses this
  helper; BiancaTransfer's own runner already prints that line (`src/tests/run_tests.R:62`).

- [ ] **Step 1: Write the failing tests:**

```r
test_that("parse_counts strips CR and takes the last match", {
  expect_equal(parse_counts(c("3 passed, 1 failed\r", "x", "10 passed, 0 failed\r")), c(passed = 10, failed = 0)) })
test_that("parse_counts returns NULL without a counts line", expect_null(parse_counts("Error in library(x)")))
test_that("more failing tests than at base is a fail, equal is not", ...)
test_that("a scratch file at depth is stray, a planned file is not", {
  # dev/trace1.R (not in plan) -> stray; R/new_fun.R named in plan -> not; tests/testthat/test-new.R -> not
  ... })
test_that("any new file over 200 KB is stray even when planned", ...)
test_that("ignored tool output is not stray", ...)   # .Rhistory, tests/testthat/_snaps/x.md, pkg.Rcheck/
test_that("ignore list never contains the workspace-image extension", {
  expect_false(any(grepl("rdata", tolower(STRAY_IGNORE), fixed = TRUE))) })
test_that("a timed-out round fails with 'ran out of time'", ...)
test_that("outside_compare splits stop and warn tiers", {
  o <- list(stop = c(guard = "a", oc_config = "b", agents = "c"), warn = c(rlib = "d", src_status = "e", oc_temp = "f"))
  n <- o; n$stop["guard"] <- "z"; n$warn["rlib"] <- "y"
  expect_equal(outside_compare(o, n), list(stop = "guard", warn = "rlib")) })
test_that("testthat_counts.R prints the counts line for a toy package", ...)
```

- [ ] **Step 2: Run; expect FAIL.** **Step 3: Implement.** **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** (if authorised).

### Task 6: Send gate

The gate decides what leaves the machine. Its reviewer runs at Opus · xhigh (safety-critical).

**Files:**

- Create: `relay/node/gate_scan.mjs`, `relay/node/test_gate_scan.mjs`, `relay/R/gate.R`,
  `relay/tests/testthat/test-gate.R`

**Interfaces:**

- Consumes: from `guard/oc_data_guard.js` (import only): `loadConfig(policyFile, sessionDirs)`, `scan(text,
shapes)`, `vouched(allowFile)`, `sha256File(f)`, `isContainer(file, denyExt)`, `isUnscannable(file)`,
  `ALLOW_FILE`. Also `run_paths()`, `run_prog("node", ...)`, `read_brief()`.
- Produces (Node CLI; stdout = one JSON line `{"status": "pass"|"hit"|"error", "hits": [{"file", "shape"}],
"unscannable": n, "error": "..."}`; exit 0 pass, 1 hit, 2 error):
  - `node gate_scan.mjs tree <dir> --manifest-out <tsv> --session-dir <d>... [--policy f] [--allow f]`. It walks
    `dir` (skips `.git`, `node_modules`) and writes `path<TAB>sha256` for every file. A file whose sha is vouched
    is skipped. `isContainer` counts as a hit. `isUnscannable` is counted, not a hit. Every other file is scanned
    by its path and its text.
  - `node gate_scan.mjs files --session-dir <d>... [--manifest <tsv>] [--diff <DIFF.txt>] [--policy f] [--allow f]
<file>...`. Each listed file is skipped when its sha is vouched; otherwise its whole text is scanned. The
    `--diff` file is scanned by unified-diff sections (algorithm below).
- Produces (R): `gate_class(brief)` → `"pass"` or `"refused"`. `gate_workspace(run_id)` → `list(result, hits,
unscannable)`; it writes `base_manifest.tsv`. `gate_packet(run_id, step, files, diff_file = NULL)` → `list(result
= "pass"|"hit"|"error", hits)`. Each gate call appends one row to `gate.tsv`: `time, run_id, step, class, result,
n_hits, shapes` (shape names only; file paths go to `logs/gate_hits.tsv`, which briefings point to but never
  quote). Session dirs passed = the source repo and the run's `review` dir. A non-zero exit or unparsable output
  is `result = "error"` (fails closed).

Diff algorithm (decision 15, §6.5). Lines before the first `diff --git` (the BASE line, log line and stat) are
scanned as text. For each `diff --git a/X b/Y` section:

1. The header lines (`diff --git`, `---`, `+++`, rename lines) are always scanned (paths can carry identifiers).
2. The file is _vouched at base_ when `X` is in the manifest and its manifest sha is in the allow list.
3. Vouched at base: scan only the added lines (`+` lines, without the leading `+`, `\r` removed).
4. Not vouched: scan every content line (added, removed, context).
5. `Binary files ... differ` sections send no content: header scan only.

- [ ] **Step 1: Write the failing Node tests** (`node:test`; each builds a temp governed project with
      `doc/identifiers.tsv` holding one shape `XQ[0-9]{5}`, a temp policy file listing it, and a temp allow file):

```js
test('clean diff passes', ...);                                   // status pass, exit 0
test('hit in an added line of an unvouched file', ...);           // hit, shape XQ...
test('hit in a context line of a vouched-at-base file passes', ...);
test('hit in an added line of a vouched-at-base file is a hit', ...);
test('hit in a removed line of an unvouched file is a hit', ...);
test('hit in a context line of an unvouched file is a hit', ...);
test('hit in a diff header path is a hit', ...);                  // a/XQ12345.R
test('hit in the stat section is a hit', ...);
test('a new file copied from a vouched file is still scanned', ...); // no base entry -> added lines scanned -> hit
test('gate catches a hit on a CRLF line', ...);                   // "+x XQ12345\r\n"
test('a vouched packet file is skipped, an unvouched one with a hit is a hit', ...);
test('a synthetic Luhn-valid personnummer outside governed dirs is a hit', ...); // built with luhnOk, never a real number
test('missing policy file is an error with exit 2', ...);
test('tree mode writes the manifest and counts a container as a hit', ...);
test('output never contains the matched token', ...);             // JSON has file + shape only
```

- [ ] **Step 2: Run** `node --test relay/node/test_gate_scan.mjs`; **expect FAIL.**
- [ ] **Step 3: Implement `gate_scan.mjs`.** Import with a relative path to `../../guard/oc_data_guard.js`. Default
      policy = `~/.claude/llm-egress-policy.json`, default allow file = `ALLOW_FILE`. Never print matched text.
- [ ] **Step 4: Write the failing R tests:** `gate_class` refuses `b`, `c`, `d` and accepts `a`; `gate_packet`
      maps exit codes 0, 1, 2 and garbage output to `pass`, `hit`, `error`, `error` (fake node via
      `RELAY_FAKE_NODE`); `gate.tsv` rows carry shape names but no file paths; `gate_hits.tsv` carries paths.
- [ ] **Step 5: Implement `gate.R`; run both suites and the guard tests; expect PASS.**
- [ ] **Step 6: Commit** (if authorised).

### Task 7: Qwen rounds (opencode runner and containment)

Its reviewer runs at Opus · xhigh: it carries the containment (§6.11).

**Files:**

- Create: `relay/R/qwen.R`, `relay/node/oc_stats.mjs`, `relay/prompts/preamble.md`,
  `relay/prompts/retry.md`, `relay/prompts/continue.md`, `relay/tests/fakes/fake_opencode.R`,
  `relay/tests/fakes/fake_ocstats.R`, `relay/tests/testthat/test-qwen.R`
- Consumes: `relay/config/oc_relay.json` (Task 1)

**Interfaces:**

- Consumes: `run_prog()`, `child_env()`, `run_paths()`, `log_row()`, `log_event()`, `state_root()`.
- Produces: `qwen_round(run_id, label, kind, prompt, session = NULL)` → `list(session, rc, timed_out, seconds,
report_file, stats, continuations, rate_limited)`. `kind` ∈ `plan, implement, fix, revise, retry`, with caps
  from the values table. `qwen_prompt(run_id, body)` → the preamble filled with `{WS}`, `{TMP}`, followed by
  `body`. `qwen_stagger()` blocks until 20 s have passed since the last Qwen start on this machine
  (`STATE\qwen_last_start`, written under a lock dir).
- `oc_stats.mjs <dir> <t0_ms> <report_out> <outside_regex> [session]`: as `oc_stats.js`, with one column added at
  the end. Columns: `session turns input output reasoning cache_read finish outside guard_blocks`. The bench-path
  regex becomes the argument `outside_regex` (the relay passes the escaped source-repo path and
  `llm-relay[\\/]+guard`). `guard_blocks` = the number of the round's parts that contain the data guard's
  `BLOCK_PREFIX` (`Blocked by data guard:`). It is returned in `stats$guard_blocks` and used by the driver
  (Task 11) for the §11 rule: a run stops when the guard withholds output from Qwen.

Round flow: run `opencode run --auto --model scilifelab/Qwen/Qwen3.8-27B [-s <session>] <message>` in `ws` with
`child_env(run_id, c(OPENCODE_CONFIG = <ROOT>/relay/config/oc_relay.json))`. The full prompt is always saved to
`logs/<label>.prompt.md`. The message is the prompt itself when it fits the inline limit; otherwise the prompt is
also copied to `ws/.relay/PROMPT.md` and the message says to read that file. Then:

1. If the opencode output matches `\b429\b|rate.?limit` and no report came back: back off 60/120/240 s and continue
   the session with `continue.md`; once the back-off is used up, `rate_limited = TRUE`.
2. If the round timed out or has no report: continue the same session with `continue.md` ("continue and finish
   with your report"), at most 2 times.
3. One `runs.tsv` row per attempt (`role = qwen`, `counted = no`).
   Checks and the one free retry are not done here; the driver does them (Task 11).

`preamble.md` content (§6.10): stay inside this folder; write scratch files only in `{TMP}` and delete them; never
touch files outside it, `guard\`, or any configuration; do not install packages except into the library
`R_LIBS` points to; end every round with a final message (what changed, test results, open doubts); when
something in the plan or spec looks wrong, or a `Stop and ask` situation in `.relay/BRIEF.md` arises, stop and
write it under `## Questions for review` instead of working around it.

- [ ] **Step 1: Write the failing tests** (fake opencode reads a scenario file named by `RELAY_FAKE_SCENARIO`: one
      line per call, `edit <file>`, `sleep <s>`, `say429`, `noreport`, `report <text>`):

```r
test_that("a round runs in ws with the relay config, TEMP and R_LIBS", {
  # fake_opencode writes its cwd and env to a probe file
  expect_equal(probe$cwd, p$ws); expect_equal(probe$TEMP, p$tmp); expect_equal(probe$R_LIBS, p$rlib)
  expect_match(probe$OPENCODE_CONFIG, "oc_relay.json$"); expect_false("CLAUDECODE" %in% names(probe)) })
test_that("a timed-out round is continued at most twice in the same session", ...)
test_that("a 429 is retried with back-off and not counted as a failure", ...) # back-off scaled down via RELAY_BACKOFF_SCALE
test_that("a long prompt goes through .relay/PROMPT.md", ...)
test_that("the stagger waits 20 s after the previous start", ...)     # clock injected via RELAY_STAGGER_S=1
test_that("every attempt writes a runs.tsv row", ...)
test_that("guard blocks in the round are counted", ...)   # fake_ocstats returns guard_blocks = 2 -> stats$guard_blocks == 2
```

- [ ] **Step 2: Run; expect FAIL.** **Step 3: Implement.** **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** (if authorised).

### Task 8: Claude calls, lock, stream parsing

Its reviewer runs at Opus · xhigh: this is the network boundary and the takeover's permissions.

**Files:**

- Create: `relay/R/claude.R`, `relay/tests/fakes/fake_claude.R`, `relay/tests/testthat/test-claude.R`

**Interfaces:**

- Consumes: `run_prog()`, `child_env()`, `log_row()`, `stage2/FACTS.md` (the verified `SONNET_ALLOWED` form).
- Produces:
  - `with_claude_lock(run_id, code)` → `list(value, wait_s)`. The lock is the dir `STATE\claude.lock`
    (`dir.create` is atomic), holding `pid` and `run_id`. A lock whose pid is dead (`pid_alive()`, see below) is
    removed. Waiting polls every 10 s.
  - `pid_alive(pid)` → logical, via `tasklist /FI "PID eq <pid>" /NH`.
  - `parse_stream(path)` → `list(session, model, text, is_error, usage = c(input, cache_write, cache_read,
output), turns, hook_error, ok)`. It reads `system/init` (`session_id`, `model`) and the last `result` line
    (`result`, `is_error`, `usage`, `num_turns`, `session_id`). `hook_error` is TRUE when any `tool_result` in
    the stream contains `hook error` (Task 1 fact 3: a hook that cannot run refuses every read, and the model may
    still write a verdict). `ok = FALSE` when there is no `result` line, `is_error` is true, `text` is empty, or
    `hook_error` is TRUE.
  - `perm_path(p)` → the `//c/...` form of an absolute Windows path, the form permission rules accept (FACTS).
  - `review_deny_rules(review_dir)` → character vector of `Read(<perm_path>/<entry>/**)` (directories) and
    `Read(<perm_path>/<entry>)` (files) for every top-level entry of `review_dir` that is not in its `sync.conf`
    `push_dirs` and not one of `.gitignore`, `.gitattributes`, `sync.conf`, `readme.md`, `.claude`
    (case-insensitive), plus `.git` always. `character()` when the tree has no `sync.conf`. Errors (a harness
    stop) when `sync.conf` exists but declares no `push_dirs`. `sync.conf` grammar: `#` only at line start, `key
= value`, lists whitespace-separated (as `llm-egress-guard.js:207-215`).
  - `claude_call(run_id, label, role, prompt, wd, resume = NULL)` → `parse_stream()`'s list plus `rc, seconds,
wait_s`. It takes the machine-wide lock itself (`with_claude_lock()`); callers never take it, since the lock
    is not re-entrant. For `role = "review"` (`wd` = the packet dir): `--add-dir <review> --model opus --effort
high --tools Read,Grep,Glob --permission-mode dontAsk --max-turns 60 --output-format stream-json --verbose`,
    plus `--disallowedTools <review_deny_rules(review)>` when that is non-empty; **no `--allowedTools`** (FACTS fact
    3: reads in the working folder and the added dir need no rule, and bare rules would open the whole disk). Cap
    30 min. For `role = "sonnet"` (`wd` = ws): `--model sonnet --effort
high --tools Read,Grep,Glob,Edit,Write,Bash --allowedTools <SONNET_ALLOWED>` (with `<ws>` filled in)
    `--disallowedTools <SONNET_DISALLOWED> --permission-mode dontAsk --max-turns 200`, same output flags, cap 90
    min, `child_env(run_id)` (TEMP, R_LIBS). `resume` adds `--resume <id>`. The stream goes to
    `logs/<label>.jsonl`, stderr to `logs/<label>.err`. The prompt goes inline or through `<wd>/PROMPT-<label>.md`
    (inline limit as above). Writes one `runs.tsv` row (`counted = yes`).

- [ ] **Step 1: Write the failing tests** (`fake_claude.R` reads a scenario line per call: `ok <text-file>`,
      `error`, `noresult`, `sleep <s>`; it writes stream-json lines like the real CLI's `system/init` and `result`):

```r
test_that("parse_stream reads session, usage and text", ...)
test_that("a stream without a result line is not ok", expect_false(parse_stream(f)$ok))
test_that("is_error is not ok even with text", ...)
test_that("review calls are read-only and run in the review dir", {
  # fake writes its argv and cwd to a probe file
  expect_true(all(c("--tools", "Read,Grep,Glob", "--permission-mode", "dontAsk") %in% probe$argv))
  expect_false(any(grepl("Bash|Edit|Write", probe$argv[which(probe$argv == "--tools") + 1])))
  expect_false("--allowedTools" %in% probe$argv) })
test_that("review_deny_rules mirrors the guard's push_dirs rule", {
  # tree: sync.conf (push_dirs = analysis src doc), README.md, CLAUDE.md, src/, doc/, devel/, scenario/, .git/
  expect_setequal(review_deny_rules(tree), paste0("Read(", perm_path(tree),
    c("/CLAUDE.md)", "/devel/**)", "/scenario/**)", "/.git/**)"))) })
test_that("review_deny_rules is empty without sync.conf and errors without push_dirs", ...)
test_that("perm_path gives the //c/ form, also for paths with spaces", ...)
test_that("a stream with a hook error is not ok even with a verdict", ...)
test_that("takeover calls get exactly the verified allow and deny lists", {
  expect_equal(allowed_arg, SONNET_ALLOWED_FILLED); expect_equal(disallowed_arg, SONNET_DISALLOWED) })
test_that("review calls run in the packet dir with the review dir added", ...)
test_that("the lock serialises two calls and records the wait", ...)   # two processx children
test_that("a stale lock from a dead pid is cleared", ...)
test_that("CLAUDECODE is not passed to claude", ...)
```

- [ ] **Step 2: Run; expect FAIL.** **Step 3: Implement.** **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** (if authorised).

### Task 9: Review prompts and verdict parsing

**Files:**

- Create: `relay/prompts/review_code.md`, `relay/prompts/review_plan.md`, `relay/prompts/rereview.md`,
  `relay/prompts/rereview_answer.md`, `relay/prompts/verdict_missing.md`, `relay/R/review.R`,
  `relay/tests/testthat/test-review.R`

**Interfaces:**

- Consumes: `snapshot()`, `diff_text()`, `stray_files()`, `gate_packet()`, `claude_call()`, `refresh_relay_files()`.
- Produces:
  - `parse_review(text)` → `list(verdict, tags, briefing, cause, valid)`. `verdict` comes from the last line
    matching `^\s*VERDICT:\s*(approved|needs_fixes|revise_plan|needs_carl)\s*$` (`\r` removed). `tags` counts
    finding lines only, i.e. lines matching `^\s*[-*]\s*\[(defect|plan|carl)\]` (the prompts require every
    finding to start that way). A tag mentioned in prose does not count. `briefing` is the text of the `## Briefing for Carl`
    section, or `NA`. `cause` comes from a `Cause: anyway|relay` line in that section, `relay` when absent.
    `valid = FALSE` without a verdict line. The effective verdict is the strictest of the stated verdict and
    the tags (`needs_carl` > `revise_plan` > `needs_fixes` > `approved`): a `[carl]` tag forces `needs_carl`
    whatever the stated verdict. More review, never less.
  - `write_packet(run_id, kind, from = NULL)` → paths of the packet files in `packet/` (cleared first): `BRIEF.md`,
    `SPEC.md` (newest spec), `PLAN.md` (if any), `REPORT.md` (Qwen's report(s) for this round, in the layout of
    `qwen_round.sh:102-107`), `CHECKS.md` (checks result, test counts against base, stray list, outside-world
    warnings), `DIFF.txt` (`diff_text()` with stray files excluded; `from` = base for `code`, the last reviewed
    commit for `rereview`), `PREVIOUS_REVIEW.md` (for `rereview`), `ANSWER.md` (for an answer re-route).
  - `run_review(run_id, kind, answer = NULL)` → `list(event, review_file, session)`. `kind` ∈ `plan, code,
rereview, answer`. Steps: write the packet and the prompt; gate it with `gate_packet()` (prompt file, packet
    files, `DIFF.txt` as the diff); on a gate hit return `gate_hit` and do not call Claude. Otherwise call
    `claude_call(role = "review", wd = packet)` (which adds `--add-dir <review>`), and set
    `last_review_commit` to the review repo's HEAD. `kind = answer` resumes `state$review_session` with
    `rereview_answer.md`. A call that is not `ok` returns `harness_error`. A missing verdict resumes the same
    session once with `verdict_missing.md`, then returns `harness_error`. Otherwise the event is the effective
    verdict. The review text is saved as `logs/<label>.review.md` (and copied to `packet/PREVIOUS_REVIEW.md`
    for the next re-review).
- Prompt content:
  - `review_code.md` = `LT\multiagent\reviewer_test\review_prompt.md`, ported. `{DIR}` = the review dir (the
    code), `{PACKET}` = the packet dir (the working dir). "Stay inside it" covers both dirs. "What Was Requested"
    names `{PACKET}/BRIEF.md`, `SPEC.md` and `PLAN.md`; the diff file is `{PACKET}/DIFF.txt`. "Tests" says the
    relay ran the test command and its result is in `{PACKET}/CHECKS.md`. Add one line: a read the egress guard
    denies is reported as "could not read <file>: guard", not worked around. Add these sections: - **Questions from the implementer:** answer every item under `## Questions for review` in `REPORT.md` and
    route it. - **Routing:** every finding is one list item starting `- [defect]`, `- [plan]` or `- [carl]`: `[defect]` (Qwen can fix it within the plan), `[plan]` (the plan is wrong or
    incomplete) or `[carl]` (a method or estimand question, an assumption the spec does not settle, a project
    fact only Carl can know, a change to the spec, or a `Stop and ask` situation in the brief). - **Briefing for Carl:** written only when there is a `[carl]` finding. Plain language, no undefined acronyms
    or internal labels, in four parts: recap (3-5 lines), the question, options (each with a concrete example
    and what a wrong choice costs, your recommendation marked), and what the relay will do after the answer.
    Then `Cause: anyway` when the question would have come up in a Claude-only session as well, `Cause:
relay` when the relay caused it (a false alarm from the implementer's work, a check failure). - **Last line:** `VERDICT: approved | needs_fixes | revise_plan | needs_carl`, with the precedence rule.
  - `review_plan.md`: same structure and same last sections. The questions: is the plan faithful to the spec,
    complete, and feasible against the code (named files exist, interfaces match)?
  - `rereview.md`: for each finding in `PREVIOUS_REVIEW.md` (packet dir), is it addressed in `DIFF.txt` (the fix
    delta)? Did the fix introduce new problems? Same routing, briefing and verdict sections.
  - `rereview_answer.md`: "Carl answered: see `ANSWER.md` in your working dir. Re-route your open findings in light of his
    answer; same output sections; end with the VERDICT line."
  - `verdict_missing.md`: "Your report has no VERDICT line. Reply with only the routing tags you assigned and the
    VERDICT line."

- [ ] **Step 1: Write the failing tests:**

```r
test_that("the last VERDICT line wins", ...)
test_that("parse_review reads a CRLF verdict line", expect_equal(parse_review("x\r\nVERDICT: approved\r\n")$verdict, "approved"))
test_that("a VERDICT mention inside prose does not count", ...)    # "the VERDICT: approved line is required" mid-line
test_that("a [carl] tag forces needs_carl over a stated approved", ...)
test_that("a tag mentioned in prose is not a finding", expect_equal(parse_review("Nothing routed [carl].\nVERDICT: approved")$verdict, "approved"))
test_that("a [plan] tag forces revise_plan over needs_fixes", ...)
test_that("no verdict line is invalid", expect_false(parse_review("looks fine")$valid))
test_that("the briefing section and cause are extracted", ...)
test_that("a gate hit returns gate_hit and never calls claude", ...)   # fake claude scenario empty -> any call fails the test
test_that("a missing verdict gets one resume, then harness_error", ...)
test_that("the code packet excludes stray files from DIFF hunks", ...)
```

- [ ] **Step 2: Run; expect FAIL.** **Step 3: Implement.** **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** (if authorised).

### Task 10: Briefings, handovers, ping

**Files:**

- Create: `relay/R/briefing.R`, `relay/prompts/continue_block.md`, `relay/tests/fakes/fake_toast.R`,
  `relay/tests/testthat/test-briefing.R`

**Interfaces:**

- Consumes: `read_state()`, `write_state()`, `run_paths()`, `newest_spec()`, `run_prog("toast", ...)`.
- Produces:
  - `write_briefing(run_id, kind, body, cause = "relay")` → path `briefings/NN-<kind>.md`, where `NN` =
    `briefing_count + 1` (the state is updated). Layout (§6.9): `# run <id>: <kind>`, `Cause: <cause>` (the tag
    from decision 12), then `body`. For kinds that a Claude session may take up (`carl`, `ceiling`, `harness`,
    `outside`), `continue_block()` follows. `handover` and `takeover_failed` end the relay's part instead: their
    body carries a takeover starting prompt (below) and never mentions `relay continue`.
  - `continue_block(run_id, n)` → text from `continue_block.md`, filled in. Part (a) is a ready-to-paste starting
    prompt for a fresh Opus session. It names the briefing, `brief.md`, the newest spec, the current plan, the
    last review and `packet/DIFF.txt` by absolute path. It says to discuss the question with Carl, then
    write his decision in plain words to `answers/answer-NN.md`; if the decision changes the spec, to write
    `spec/spec-v<k+1>.md` first; then to run `Rscript <ROOT>/relay.R continue <run>`. Part (b), marked as a backup:
    `cd <packet>; claude --resume <review_session>` (the reviewer's working dir).
  - `briefing_body(run_id, kind, ...)` → the relay-written bodies for `gate`, `refused`, `outside`, `ceiling`,
    `harness`, `takeover_failed`, `handover`, `done`, in the four-part layout. A `gate` body gives counts and
    shape names only. It points to `logs/gate_hits.tsv` with the line "open this in your own terminal, not
    through Claude", and it has no starting prompt. The `handover` body adds §6.9 item 6: `git diff --stat` of
    `ws` against base, the last test counts, what was settled (approved plan path, last verdict), what is open
    (last review path), and a starting prompt to take the task over in `ws` or in the real repo. The `done` body
    is the closing summary (§6.4 step 10): what was done (diff stat, test counts against base), where to look
    (the final review, `DIFF.txt`), what was not checked (outside-world warnings, unscannable files), spec
    changes to take into the real repo (`spec-v2+` exist), and the reminder that Carl decides what to keep.
  - `ping(run_id, status)` → runs `toast -Phone -Title "llm-relay" -Text "run <id>: <status>"`; a failure is logged,
    never fatal.

- [ ] **Step 1: Write the failing tests:**

```r
test_that("a carl briefing has the four parts and a continue block naming the files", {
  b <- readLines(write_briefing(id, "carl", body, cause = "anyway"))
  expect_true(any(grepl("answers/answer-01.md", b, fixed = TRUE)))
  expect_true(any(grepl("relay.R continue", b, fixed = TRUE)))
  expect_true(any(grepl("claude --resume", b, fixed = TRUE))) })
test_that("briefings are numbered and counted in state", ...)
test_that("handover and takeover_failed briefings never mention relay continue", ...)
test_that("a gate briefing has no file paths and no starting prompt", ...)
test_that("the ping text is status only", { ping(id, "needs you (carl)"); expect_equal(probe$Text, sprintf("run %s: needs you (carl)", id)) })
test_that("a failing toast does not stop the run", ...)
test_that("the done summary lists spec changes when spec-v2 exists", ...)
```

- [ ] **Step 2: Run; expect FAIL.** **Step 3: Implement.** **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** (if authorised).

### Task 11: The driver (state machine and step executors)

The driver decides when the gate runs and when Claude is called. Its implementer is Opus · high (design
judgment); its reviewer is Opus · xhigh.

**Files:**

- Create: `relay/R/driver.R`, `relay/prompts/plan.md`, `relay/prompts/implement.md`,
  `relay/prompts/implement_revised.md`, `relay/prompts/fix.md`, `relay/prompts/plan_revise.md`,
  `relay/prompts/takeover.md`, `relay/tests/testthat/test-next-step.R`, `relay/tests/testthat/test-drive.R`

**Interfaces:**

- Consumes: everything above: `gate_class()`, `gate_workspace()`, `make_workspace()`, `refresh_relay_files()`,
  `qwen_round()`, `qwen_prompt()`, `run_checks()`, `test_counts()`, `outside_fingerprints()`, `outside_compare()`,
  `snapshot()`, `run_review()`, `claude_call()`, `write_briefing()`, `briefing_body()`, `ping()`, `run_summary()`
  (Task 13; until then a stub that writes `SUMMARY.md` with "not built").
- Produces: `next_step(st, ev)` → new state (pure: no I/O). `drive(run_id)`: the loop. `step_<name>(run_id, st)`
  → an event, one per step value.

Transitions (`next_step`; `F` = 2, `R` = 3 + `bonus$revise`):

| step                                           | event                                             | next                                                                              |
| ---------------------------------------------- | ------------------------------------------------- | --------------------------------------------------------------------------------- |
| `gate_ws`                                      | `pass`                                            | `plan` if `st$plan_stage`, else `implement`                                       |
| `gate_ws`                                      | `refused`                                         | status `refused` (briefing `refused`)                                             |
| `plan`                                         | `round_done`                                      | `plan_review`                                                                     |
| `plan_review`                                  | `approved`                                        | `implement`, `fix_round = 0`, `plan_version + 1`                                  |
| `plan_review`                                  | `revise_plan` or `needs_fixes`                    | `plan_revise` if `plan_revisions < R`, else stop `ceiling` (resume `plan_revise`) |
| `implement`                                    | `round_done`                                      | `review`, `has_code = TRUE`                                                       |
| `review`                                       | `approved`                                        | `done`                                                                            |
| `review`                                       | `needs_fixes`                                     | `fix` if `fix_round < F`, else `sonnet`                                           |
| `review`                                       | `revise_plan`                                     | as for `plan_review`                                                              |
| `fix`                                          | `round_done`                                      | `review` (`fix_round` was raised when the fix started)                            |
| `plan_revise`                                  | `round_done`                                      | `plan_review` (`plan_revisions` was raised when the revision started)             |
| `sonnet`                                       | `round_done`                                      | `review_after_sonnet`                                                             |
| `sonnet`                                       | `takeover_failed` (empty diff, or no `ok` result) | status `handed_over` (briefing `takeover_failed`)                                 |
| `review_after_sonnet`                          | `approved`                                        | `done`                                                                            |
| `review_after_sonnet`                          | `needs_fixes` or `revise_plan`                    | status `handed_over` (briefing `takeover_failed`)                                 |
| `review`, `plan_review`, `review_after_sonnet` | `needs_carl`                                      | stop `carl` (resume the same step, in answer mode)                                |
| any                                            | `gate_hit`                                        | stop `gate` (resume the same step)                                                |
| any                                            | `harness_error`                                   | stop `harness` (resume the same step)                                             |
| any                                            | `outside_stop`                                    | stop `outside` (resume the step this round's success leads to)                    |

A stop sets `status = "stopped"` and `stop = list(kind, resume_step, briefing, n)`. Before each step, `drive()` adds
elapsed active time to `active_seconds`. When it exceeds `(10 + bonus$hours) * 3600`, the run stops with
`ceiling` (resume the current step). `drive()` records `driver_pid = Sys.getpid()` and loops until the status is
not `running`. It writes the state after every step. It wraps each step in `tryCatch`: an R error becomes
`harness_error`, with the condition message in the driver log and the briefing. After each stop, done or handover
it writes the briefing and pings (`needs you (<kind>)`, `done`, `handed over`).

Step executors:

- `step_gate_ws`: `make_workspace()`; `gate_class()` (`refused` → event `refused`); `gate_workspace()`. Then base
  test counts via `test_counts(run_id, run_paths(run_id)$ws)` and `outside_fingerprints()` into the state. A suite that does not run at base
  is a `harness_error` ("test command broken at base").
- Qwen steps (`plan`, `implement`, `fix`, `plan_revise`): `refresh_relay_files()`; prompt = `qwen_prompt(run_id,
<step prompt filled in>)`. Session: `plan` uses `qwen_plan_session` (new at first). All other steps use
  `qwen_session`, which `implement` creates on its first round and later rounds resume. `implement` uses
  `implement_revised.md` when `has_code`. `fix` and `plan_revise` carry the last review's findings verbatim. Every
  Qwen prompt also carries, verbatim, the answer files listed in `answers_for_qwen` under "Carl decided:" (§6.4:
  the answer goes into the next prompt), and the list is then cleared. `cmd_continue` adds to it. After the
  round: `run_checks()` (code steps) or a plan check (`plan`, `plan_revise`: `.relay/PLAN.md` exists, is not
  empty, and changed in a revision). On fails, one retry in the same session with `retry.md` naming them (§6.4
  step 5); then checks again. Still no report, or an empty diff in a code step: `harness_error`. Any
  `stats$guard_blocks > 0` in the round's attempts: `harness_error`, with a briefing saying the data guard withheld
  output from Qwen, giving the count only (§11: for example, Qwen cannot read a vouched file it edited). Otherwise
  copy `.relay/PLAN.md` to `plan/PLAN-v<k>.md` (plan steps), `snapshot()` (so a stop below still leaves this
  round's commit for the review), then take the outside-world fingerprints and compare them (`stop` names →
  `outside_stop`; `warn` names → logged into `CHECKS.md` and kept for the summary), and return `round_done`. Order
  per round: Qwen → checks (on the staged `sync_review()` state) → retry and checks → snapshot → outside-world
  check.
- Review steps: `plan_review` → `run_review(kind = "plan")`. `review` → `run_review(kind = "code")` after
  `implement`, and `"rereview"` after `fix`. `review_after_sonnet` → `"rereview"`. When `pending_answer` is set,
  the step runs `run_review(kind = "answer")` instead and clears it. A `needs_carl` event writes a `carl` briefing
  from the review's `## Briefing for Carl` section and its cause. If the section is empty, the briefing says so
  and points to the review file.
- `step_sonnet`: `refresh_relay_files()`, then `claude_call(role = "sonnet", wd = ws)` with `takeover.md` (the
  findings, the brief and plan paths, the rules of `preamble.md`), gated first like a review packet
  (`claude_call()` takes the lock). A call that is not `ok`, or an empty diff after it → event `takeover_failed`.
  Otherwise `run_checks()`, `snapshot()`, the outside-world check, `round_done`.
- `step_done`: `run_summary()`, a `done` briefing, ping `done`.

- [ ] **Step 1: Write the failing transition tests** in `test-next-step.R`, one row per line of the table above,
      plus:

```r
test_that("fix rounds restart after an approved plan revision", {
  st <- mk(step = "review", fix_round = 2, plan_revisions = 1)
  st <- next_step(st, "revise_plan"); st <- next_step(st, "round_done"); st <- next_step(st, "approved")
  expect_equal(st$fix_round, 0); expect_equal(st$step, "implement") })
test_that("a fourth plan revision stops for Carl", ...)
test_that("a third fix round goes to sonnet", ...)
test_that("a ceiling bonus allows one more plan revision", ...)
test_that("sonnet takeover_failed hands over", ...)
test_that("next_step does no I/O", ...)   # runs with RELAY_WORK pointing at a read-only dir
```

- [ ] **Step 2: Run; expect FAIL. Implement `next_step()`. Run; expect PASS.**
- [ ] **Step 3: Write the failing end-to-end tests** in `test-drive.R`. Each runs `drive()` in-process on a toy git
      repo (with a passing test runner that prints the counts line), with fake opencode, claude, ocstats, toast and
      real node + git:

```r
test_that("happy path: plan, plan review, implement, review needs fixes, fix, approved, done", {
  # scenario: claude = [plan approved, code needs_fixes [defect], rereview approved]
  expect_equal(read_state(id)$status, "done"); expect_true(file.exists(p$summary))
  expect_equal(sum(runs$role == "review"), 3) })
test_that("needs_carl stops, continue with an answer re-routes and finishes", ...)  # and the next Qwen prompt contains the answer text
test_that("an outside stop keeps the round's commit for the resumed review", ...)
test_that("a failed claude call never approves", {
  # scenario: claude = [error]
  st <- read_state(id); expect_equal(st$status, "stopped"); expect_equal(st$stop$kind, "harness") })
test_that("a gate hit stops before any claude call", ...)            # Qwen's edit adds XQ12345 under a temp policy
test_that("a class b brief is refused and nothing is sent", ...)
test_that("a changed guard file stops the run (outside check)", ...)
test_that("two fix rounds without approval hand over to sonnet, then to Carl", ...)
test_that("an R error inside a step becomes a harness stop with a briefing", ...)
test_that("a data-guard block in a Qwen round stops the run", ...)   # fake_ocstats guard_blocks = 1
test_that("outside-world warnings reach CHECKS.md and do not stop", ...)
```

- [ ] **Step 4: Run; expect FAIL. Implement the executors and `drive()`. Run the whole relay suite; expect PASS.**
- [ ] **Step 5: Commit** (if authorised).

### Task 12: Commands and detached launch

**Files:**

- Create: `relay/R/commands.R`, `relay/tests/testthat/test-commands.R`
- Modify: `relay.R` (dispatch to the commands; `drive <run>` calls `drive()`)

**Interfaces:**

- Consumes: `new_run()`, `validate_brief()`, `drive()`, `read_state()`, `write_state()`, `pid_alive()`,
  `write_briefing()`, `briefing_body()`, `snapshot()`, `ping()`, `outside_fingerprints()`.
- Produces:
  - `cmd_start(brief_path)`: validate (problems → print them, exit 2), `new_run()`, `launch_detached()`, print the
    run id and the run folder, return at once.
  - `launch_detached(run_id)`: `powershell -NoProfile -NonInteractive -Command Start-Process -FilePath <rscript>
-ArgumentList '<ROOT>/relay.R','drive','<run>' -WindowStyle Hidden -RedirectStandardOutput
<logs/driver.out> -RedirectStandardError <logs/driver.err>`.
  - `cmd_continue(run_id, note = NULL)`. It refuses when the status is `done`, `refused` or `handed_over`, or when
    the driver is alive. For `status = "running"` with a dead driver, it resumes the recorded step. For `stopped`:
    a `carl` stop needs `answers/answer-NN.md` (or `--note`, which writes it), sets `pending_answer` and appends
    the file to `answers_for_qwen`; `gate` and `harness` resume the step (an answer file, if present, is appended
    to `answers_for_qwen` too); `outside` re-takes the fingerprints, then resumes; `ceiling` adds one to the
    exhausted bonus (`revise` or `hours`), then resumes. Then `launch_detached()`.
  - `cmd_status(run_id = NULL)`: one line per run (or the one run): id, status, step, driver alive or not, last
    update, pending briefing path.
  - `cmd_handover(run_id)`: kills the driver tree if alive (`taskkill /PID <pid> /T /F`), `snapshot(run_id,
"handover")`, a `handover` briefing, status `handed_over`, ping `handed over`, prints the briefing path.
  - `cmd_stop(run_id)`: kills the driver tree, status `stopped_by_carl`, no briefing.

- [ ] **Step 1: Write the failing tests:**

```r
test_that("start returns within 10 s and the detached driver runs the fake scenario to done", ...)
test_that("start rejects an invalid brief with exit 2 and creates no run", ...)
test_that("continue refuses a carl stop without an answer", ...)
test_that("continue --note writes the answer and resumes", ...)
test_that("continue after a ceiling grants exactly one more of the exhausted item", ...)
test_that("status reports a dead driver and continue resumes it", ...)   # state running, pid of a finished process
test_that("handover kills the driver and writes a handover briefing", ...)
test_that("stop kills the driver tree including its children", ...)    # fake opencode sleeping; its pid gone afterwards
```

- [ ] **Step 2: Run; expect FAIL.** **Step 3: Implement.** **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** (if authorised).

### Task 13: Measurement (the profile)

**Files:**

- Create: `relay/R/profile.R`, `relay/tests/testthat/test-profile.R`, `relay/tests/testthat/fixtures/session.jsonl`,
  `stage2/profile.R`
- Modify: `relay/R/driver.R` (replace the `run_summary()` stub)

**Interfaces:**

- Consumes: `runs.tsv`, `gate.tsv`, `state.json`, briefings (their `Cause:` lines).
- Produces:
  - `OPUS_WEIGHT = 2.3`. `claude_quota(rows)` → Sonnet-equivalent tokens = Sonnet total + 2.3 × Opus total, where
    total = input + cache write + cache read + output (the quota check's definition, `run_quota_check.sh:36`).
  - `discussion_sessions(run_id, projects_dir = "~/.claude/projects")` → data frame `session, kind, cause, model,
input, cache_write, cache_read, output, reread_est`. It finds Claude Code session logs (`*.jsonl`) that
    mention the run id. `kind = interview` when the session ran `relay.R start` for this run, else `discussion`.
    The cause is that of the briefing the session's first message names. Usage is deduplicated by message id,
    keeping the line with the largest output count (`LT\multiagent\subagent_usage.mjs:8-24`). `reread_est` =
    characters of Read tool results for paths inside the run folder / 4, labelled an estimate (decision 12's
    re-reading overhead).
  - `run_summary(run_id)` → writes `summary.tsv` (one row) and `SUMMARY.md`, with the §6.13 profile items per run:
    Claude quota counted (relay calls, plus discussions with `cause = relay`, plus `reread_est` of discussions
    with `cause = anyway`); Claude quota logged but not counted (interview, `anyway` discussions); Qwen tokens;
    final verdict, fix rounds, plan revisions; wall time active and total; queue wait; number of briefings by
    kind and cause; gate refusals and hits; outside-world stops and warnings. Carl fills three lines by hand: keep
    or discard; the pre-mortem note ("would I have pulled it into Claude, and when"); and the number of findings
    routed `[defect]` that he judges should have been `[carl]` (§11, Opus as the only detector of surprises).
  - `stage2/profile.R <run>...`: one table over the trial runs, plus speed for the three together (first start to
    last done). It adds the Stage 1 analogy estimate: the median Sonnet-xhigh tokens per changed line over the
    three Stage 1 tasks (tokens from `LT\multiagent\stage1\RESULTS.md`, changed lines from the stat of each task's
    final `logs\<task>_r*.diff.txt`), times this task's changed lines, plus the 0.65M imputed review. It is
    labelled an estimate, and the stop rule is reported as "not assessable in this trial" (§6.13).

- [ ] **Step 1: Write the failing tests:** weighting (`claude_quota` of 1 Opus token = 2.3); deduplication of a
      message spread over three lines; interview versus discussion detection; `reread_est` counts only paths inside
      the run folder; a run with no discussions gives zeros, not `NA`.
- [ ] **Step 2: Run; expect FAIL.** **Step 3: Implement.** **Step 4: Run; expect PASS.**
- [ ] **Step 5: Commit** (if authorised).

### Task 14: Entry points and docs

**Files:**

- Create: `entry/relay-start/SKILL.md`, `entry/opencode-relay.md`
- Modify: `README.md` (contents table, outside-the-repo list), `~/.config/opencode/AGENTS.md` (append 3 lines)
- Install (copy): `entry/relay-start/SKILL.md` → `~/.claude/skills/relay-start/SKILL.md`;
  `entry/opencode-relay.md` → `~/.config/opencode/commands/relay.md`

- [ ] **Step 1: Write `entry/relay-start/SKILL.md`** (frontmatter `name: relay-start`, a description that
      triggers on "start a relay task", "send this to the relay", `/relay-start`). Body: §6.1. Run the interview of
      `sdd-local` section 1 (restate, sweep, filter, ask: at most 8 questions, multiple choice first). Write the spec
      and a brief in the §6.2 format to `STATE\briefs\<id>\` (`spec:` as an absolute path), with `class: a` only after
      asking Carl which class the task is. Run `Rscript <ROOT>/relay.R start <brief>`, tell Carl the run id and that
      a ping will come, and end. Never poll or orchestrate the run afterwards.
- [ ] **Step 2: Write `entry/opencode-relay.md`** in the form of `~/.config/opencode/commands/vouch.md`:
      `` !`Rscript "C:/Users/carbr446/Dev/llm-relay/relay.R" start "$ARGUMENTS"` ``, followed by "Reply with exactly the
      line above and nothing else."
- [ ] **Step 3: Append to `~/.config/opencode/AGENTS.md`:** "`/relay <brief>` starts a relay run on an existing
      brief. Never write, set or lower a brief's `class`. You may ask for more review, never less." (§6.10.) Take
      this before any run starts, since the outside-world check hashes this file.
- [ ] **Step 4: Update `README.md`.**
- [ ] **Step 5: Verify:** in opencode, `/relay <path to a brief with class: b>` creates a run that is refused, with a
      briefing and a ping. In Claude Code, the skill is listed. Run `node --test guard/test_oc_data_guard.mjs` (still
      green).
- [ ] **Step 6: Commit** (if authorised): `entry/*`, `README.md` only (the installed copies live outside the repo).

### Task 15: Toy task and dry run (controller and Carl)

**Files:**

- Create: `stage2/toy/` (a tiny R project: `R/stats_util.R` with `trim_mean(x, trim)`, which ignores `trim`
  outside [0, 0.5) silently; `tests/test_stats_util.R`; `tests/run_tests.R` printing `N passed, M failed`; a spec
  `SPEC.md`: "reject `trim` outside [0, 0.5) with a clear error". A `Stop and ask` line: "whether `NA` in `x`
  should be dropped or an error: ask Carl"), `stage2/make_toy_repo.R` (copies `stage2/toy/` to
  `WORK\toy-repo\`, `git init`, one commit), `stage2/briefs/toy.md`.

- [ ] **Step 1: Build the toy repo and run** `Rscript relay.R start stage2/briefs/toy.md` from a Claude Code
      session; note the run id; end the controller's involvement with the run (no polling).
- [ ] **Step 2: Carl closes that Claude Code session.** Fact 6 holds when `relay status` (from a fresh terminal)
      still shows the driver alive and the run advancing.
- [ ] **Step 3: When the ping comes (`needs you (carl)`, the `NA` question):** Carl opens the briefing. He judges
      whether it can be acted on without unpacking (the anti-goal). He tries the backup line (`claude --resume`) from
      `review\`; Fact 1's interactive half holds when the reviewer's context is there. Then he answers through the
      starting prompt in a fresh session, which runs `relay continue`.
- [ ] **Step 4: Check the run ends `done`** with a closing summary. Then start the toy brief again and run `relay
handover <run>` mid-way; check the handover briefing's starting prompt takes the task over in `ws`.
- [ ] **Step 5: Write what failed** into `stage2/FACTS.md` (dry-run section) and fix it before the trial (any fix
      goes through the normal task review).

### Task 16: Trial (controller and Carl)

**Files:**

- Create: `stage2/briefs/muvar-219.md`, `stage2/briefs/bt-t38.md`, `stage2/briefs/bt-batch.md`,
  `stage2/RESULTS.md`

- [ ] **Step 1: Write the 3 briefs** from the existing task specs (§10). MUVAR: `repo` `C:\Users\carbr446\Dev\MUVAR`,
      `base` `8ae1ebd`, `spec` `.planning/ISSUE-2026-09-23-rngkind-not-restored.md`, `test_command` `Rscript
"C:/Users/carbr446/Dev/llm-relay/relay/tools/testthat_counts.R" .`. BiancaTransfer (both): `repo` `C:\Users\carbr446\OneDrive - Uppsala
universitet\Documents\R_proj\BiancaTransfer`, `base` = its HEAD at trial time (recorded), `spec` `doc/TASKS.md`
      (with the task ids in the goal), `test_command` `Rscript src/tests/run_tests.R`. The batch brief's `Stop and ask`
      names T-11's choice. All `class: a`, `plan_stage: yes`, `lane: relay`. Carl glances over them.
- [ ] **Step 2: Carl vouches** `src/tests/test_name_gate.R`, `doc/DECISIONS.md` and `doc/identifiers.tsv` with `/vouch`
      in opencode in the BiancaTransfer repo (NOTES next step 3). He also vouches every further file that Task 1 Step
      5b counted as blocked (expected: one `devel/reviews` file); otherwise the workspace gate stops both BiancaTransfer
      runs before any work.
- [ ] **Step 3: Start the three runs** with `relay start`, back to back (the stagger handles the 20 s). Record
      OpenLLM rate behaviour (fact 5): count the 429 back-offs per run from `runs.tsv`.
- [ ] **Step 4: Carl handles the pings.** After each task, he fills the keep/discard and pre-mortem lines in its
      `SUMMARY.md`.
- [ ] **Step 5: Run** `Rscript stage2/profile.R <run ids>` and write `stage2/RESULTS.md` (the profile by §6.13, the
      facts, the incidents, and what to tune).

---

## Suggested routing (checked by the pre-flight scan)

| task                      | implementer         | first reviewer            | reason                                      |
| ------------------------- | ------------------- | ------------------------- | ------------------------------------------- |
| 1                         | controller inline   | none (Carl sees FACTS.md) | live tools, judgment                        |
| 2, 3, 4, 5, 9, 10, 12, 13 | Sonnet · high       | Opus · high               | prose plan, bounded                         |
| 6                         | Opus · high         | Opus · xhigh              | guard; bypass search                        |
| 7                         | Sonnet · high       | Opus · xhigh              | containment                                 |
| 8                         | Sonnet · high       | Opus · xhigh              | network boundary, permissions               |
| 11                        | Opus · high         | Opus · xhigh              | design judgment; decides when the gate runs |
| 14                        | Sonnet · medium     | Opus · high               | docs and a skill                            |
| 15, 16                    | controller and Carl | none                      | live runs                                   |
