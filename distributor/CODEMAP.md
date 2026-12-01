# Code map: llm-relay

Where the code is and what each file does, for someone who has twenty minutes. Paths are relative to `distributor/`.
Every R file opens with a header comment that says more; line numbers below are as of this snapshot.

## The path a run takes

```
Rscript relay.R start brief.md
  relay.R                      activates the relay's renv library, sources relay/R/*.R, calls cmd_<command>()
  └ cmd_start()                commands.R:245   validate the brief (brief.R), make the run folder (new_run(), run.R:200),
                                                clone the repo at the base commit (workspace.R), start the driver detached
      └ launch_detached()      commands.R:161   PowerShell Start-Process of `relay.R drive <run>` (Windows plumbing)

Rscript relay.R drive <run>    (the detached driver; never typed by hand)
  └ cmd_drive()                commands.R:227
      └ drive()                driver.R:989     loop: next_step() picks the step, step_<name>() runs it, until stopped
          next_step()          driver.R:64      the state machine, a pure function (step + event -> next step)
          step_gate_ws()       driver.R:711     the send gate on the whole workspace before anything is sent
                                                (gate_workspace(), gate.R:201 -> relay/node/gate_scan.mjs)
          step_plan() ...      driver.R:570     the Qwen steps (plan, implement, fix, plan_revise) all go through
          └ qwen_step()        driver.R:479     outside-world check -> Qwen round -> checks -> one retry -> snapshot
              qwen_round()     qwen.R:266       one `opencode run` in the workspace, with caps and continuations
              run_checks()     checks.R:143     tests against the base counts, stray files, report present
              snapshot()       workspace.R:363  the review repo Claude will read (only what git lists, minus left-out files)
          step_review()        driver.R:607     the Opus review (also step_plan_review)
          └ run_review()       review.R:583     write_packet() (review.R:451), gate_packet() (gate.R:312), claude_run()
                                                (claude.R:532), then parse_review() reads the verdict
          step_sonnet()        driver.R:635     a Sonnet takeover when Qwen is stuck
          step_done()          driver.R:750
      └ conclude()             driver.R:856     every end or stop: briefing (write_briefing(), briefing.R:239), the ping,
                                                the closing summary (run_summary(), profile.R:551)

Rscript relay.R continue|status|stop|vouch|take|handover <run>     commands.R (cmd_continue() :625, cmd_vouch() :885, ...)
```

The steps: `gate_ws`, `plan`, `plan_review`, `implement`, `review`, `fix`, `plan_revise`, `sonnet`,
`review_after_sonnet`, `done` (`DRIVER_STEPS`, driver.R:21). With `plan_stage: no` a run goes gate_ws -> implement ->
review -> (fix -> review)\* -> done.

## Every file

| File                         | Lines | What it does                                                                                                                                                                                         |
| ---------------------------- | ----- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `relay.R`                    | 33    | Entry point: `Rscript relay.R <command> [args]`                                                                                                                                                      |
| `relay/R/brief.R`            | 185   | Reads and validates the task brief (`key: value` header, then Markdown sections)                                                                                                                     |
| `relay/R/run.R`              | 247   | The run folder: `state.json`, `runs.tsv`, the driver log, spec versions                                                                                                                              |
| `relay/R/workspace.R`        | 626   | Qwen's workspace (a local clone), the review snapshot repo Claude reads, diffs, new-file detection                                                                                                   |
| `relay/R/commands.R`         | 1051  | The commands a person types, the detached launch, and the check at `continue`                                                                                                                        |
| `relay/R/driver.R`           | 1065  | The state machine, one function per step, the loop, the end of a run                                                                                                                                 |
| `relay/R/qwen.R`             | 365   | One Qwen round through opencode: environment, caps, continuations, rate-limit back-off                                                                                                               |
| `relay/R/checks.R`           | 1057  | The checks after each round, and the outside-world fingerprints (did a guard or config change during a run?)                                                                                         |
| `relay/R/gate.R`             | 348   | The send gate: what may leave the machine for Claude; fails closed                                                                                                                                   |
| `relay/R/review.R`           | 700   | The review packet, the Opus call, parsing the review's findings and verdict                                                                                                                          |
| `relay/R/claude.R`           | 554   | The Claude calls (review and takeover), their permissions, the machine-wide lock                                                                                                                     |
| `relay/R/briefing.R`         | 705   | What the relay writes when it stops: a plain-language briefing, and the phone ping                                                                                                                   |
| `relay/R/dialog.R`           | 33    | A Yes/No dialog for the owner (Windows)                                                                                                                                                              |
| `relay/R/profile.R`          | 753   | Measurement: the closing summary of a run, the trial tables                                                                                                                                          |
| `relay/R/programs.R`         | 230   | The only place external programs start; fakes for tests; the child environment (no credentials passed on)                                                                                            |
| `relay/R/paths.R`            | 48    | Where things live (Windows paths)                                                                                                                                                                    |
| `relay/node/gate_scan.mjs`   |       | The send gate's scanner (identifier shapes from the data guard); `test_gate_scan.mjs` tests it                                                                                                       |
| `relay/node/oc_stats.mjs`    |       | Reads a round's token usage from opencode's database                                                                                                                                                 |
| `relay/prompts/*.md`         |       | What Qwen is told (`preamble`, `plan`, `implement`, `fix`, `retry`, `continue`) and what Claude is told (`review_plan`, `review_code`, `rereview`, `rereview_answer`, `takeover`, `verdict_missing`) |
| `relay/config/oc_relay.json` |       | opencode settings for the relay's rounds (the model's limits)                                                                                                                                        |
| `relay/dialog/ask_carl.ps1`  |       | The Windows dialog                                                                                                                                                                                   |
| `guard/`                     |       | The opencode data guard and `/vouch` (see `../guardrails/README.md`)                                                                                                                                 |
| `entry/`                     |       | Two front doors: a Claude Code skill and an opencode command that start runs from a chat                                                                                                             |
| `stage2/`                    |       | Facts the code relies on, trial results, example briefs, and a toy task (`stage2/toy/`)                                                                                                              |
| `docs/superpowers/`          |       | Design specs and implementation plans: the history of every decision                                                                                                                                 |

## Which test covers what

The tests are in `relay/tests/testthat/` (Windows-only; they use the fake programs in `relay/tests/fakes/`):
`test-brief-run.R` (brief.R, run.R), `test-workspace.R`, `test-qwen.R`, `test-checks.R`, `test-gate.R`,
`test-review.R`, `test-claude.R`, `test-briefing.R`, `test-dialog.R`, `test-profile.R`, `test-programs.R`,
`test-next-step.R` (the state machine), `test-drive.R` (whole runs end to end, with fakes), `test-commands.R`,
`test-vouch.R` and `test-continue-check.R` (the commands), `test-relay-entry.R` (relay.R),
`test-no-direct-processes.R` (no file but programs.R starts a process).

## Porting to Python: keep the rules, drop the plumbing

**Keep (the loop's rules):** the state machine (`next_step()`); tests decide when a round is done (`run_checks()`);
the gate scans the workspace before the first model call and every packet before Claude sees it, and fails closed
(`gate.R`, `gate_scan.mjs`); Claude reads a snapshot and a diff, never the live workspace (`snapshot()`,
`write_packet()`); every stop writes a plain-language briefing with the exact next command (`briefing.R`); the
outside-world check (`checks.R`), if your setup has guards worth protecting.

**Drop or replace (Windows plumbing):** `paths.R` (backslash paths), `programs.R`'s program lookup (WinGet,
`%LOCALAPPDATA%`), `launch_detached()` (PowerShell), `dialog.R` and the ping (PowerShell), Git Bash for the test
command, the machine-wide lock in `claude.R` if you use the API instead of the Claude Code CLI.
