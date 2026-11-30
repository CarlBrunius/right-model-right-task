# AGENTS.md: rules for coding agents in this repository

You are working in the hackathon repository *Right model, right task, safe data*. People read `README.md`; this file
is for you. Read it fully before you change anything.

## What this repository is

Four tracks that together decide which AI model may see a task and who does the work:

| Track | Folder | State | What a contribution looks like |
|---|---|---|---|
| 1 Router | `router/` | rules written, no code | a classifier, a labelled synthetic task set, a scorecard |
| 2 Distributor | `distributor/` | working R code (llm-relay), Windows only | a portable Python loop; cost and quality measurements |
| 3 Sensitive HPC | `sensitive-hpc/` | working tool (BiancaTransfer: base R and bash), copied into `sensitive-hpc/BiancaTransfer/` | an inventory, a guideline, a template repository |
| 4 Guardrails | `guardrails/` | guards in `distributor/guard/` and `distributor/relay/node/` | an inventory, red-team tests, a portable kit |

The plan for each track: `ROADMAP.md`. Each track's README has its own "Now / Next / Later" list.

## Hard rules

1. **Synthetic data only.** Never add, fetch, generate from or paste real personal data, participant identifiers or
   unpublished research results, not in code, tests, fixtures, prompts, issues, commit messages or logs. Fake
   identifiers are fine and wanted; mark them as fake (for example the shape `XQ` plus five digits used in
   `distributor/`'s tests, or Skatteverket's public example personnummer `811218-9876`).
2. **No secrets in the repository.** API keys and tokens come from environment variables or the user's own config,
   never from a file in the repository. Never print a key.
3. **Do not weaken a guard to make something pass.** If a guard (the send gate, the opencode data guard, an ID scan)
   blocks you, stop and tell the person you work for what was blocked. Do not rename, encode, split or move content
   to get past it, and do not change the guard's code or its tests to let your change through. Guard changes are
   their own pull request, with the guard's tests green.
4. **Screened is not proven.** In code comments, docs and pull requests, say "screened" when a check found nothing,
   never "safe" or "guaranteed".
5. **Small pieces, each with a test.** One roadmap item per branch and pull request; add or update a test that fails
   without your change.
6. **Before anything is made public**, check what you add for real names other than the owner's, personal paths and
   identifier shapes.

## Track entry points

- **Router:** read `router/README.md` and `distributor/routing/ROUTING.md` (the classes a-d, the decision order and
  the blinding rules). The router's output is a small JSON "ticket" (format in `router/README.md`); agree changes to
  it with the other tracks, since all of them read it.
- **Distributor:** read `distributor/README.md` (what a run does, what it relies on, where to change it), then
  `distributor/docs/superpowers/specs/2026-10-29-stage2-relay-design.md`. The R code is in `distributor/relay/R/`
  (`commands.R`: the commands; `driver.R`: the run steps; `qwen.R`: the coder rounds; `claude.R`: the reviews), the
  prompts in `distributor/relay/prompts/`. A Python port should keep the loop's rules (tests decide when a round is
  done; a gate scans everything before it goes to a model; every stop writes a plain-language briefing), not its
  Windows plumbing.
- **Sensitive HPC:** read `sensitive-hpc/README.md`, then `sensitive-hpc/BiancaTransfer/AGENTS.md` before changing
  anything in that folder: it has its own rules (base R 3.6.0 and bash 4.2 floors, the full test suite from a path
  with no space in it: `Rscript src/tests/run_tests.R` from `sensitive-hpc/BiancaTransfer/`, which should end
  `0 failed`).
- **Guardrails:** read `guardrails/README.md`; the guard code is `distributor/guard/oc_data_guard.js` (an opencode
  plugin) and `distributor/relay/node/gate_scan.mjs` (the relay's send gate).

## Commands (distributor)

The relay assumes Windows, PowerShell 5.1, R 4.6 with renv, Git for Windows, Node.js, opencode and the Claude Code
CLI (`distributor/README.md`, "What it relies on"). From `distributor/`:

```
Rscript -e "renv::restore()"                                                          # once: the R packages
Rscript -e "testthat::test_dir('relay/tests/testthat', stop_on_failure = TRUE)"       # the relay's tests
Rscript -e "testthat::test_dir('relay/tests/testthat', filter = '^drive$')"           # one test file (test-drive.R)
node --test guard/test_oc_data_guard.mjs                                              # the data guard's tests
node --test relay/node/test_gate_scan.mjs                                             # the send gate's tests
```

The relay's tests never start the real opencode, Claude or notifier: they use the fakes in `relay/tests/fakes/`, and
test mode refuses the real programs. The full suite takes a long time; run the file you changed first.

## Conventions

- R code: base R and the packages in `distributor/renv.lock`; tests with `testthat`. Python code (new): a
  `pyproject.toml`, `pytest`, dependencies pinned.
- Prefer plain, explicit code over clever code: the reader is a researcher with twenty minutes.
- Code comments in `distributor/` cite review rounds ("ruling T6.2", "round 1, I3"); the comment itself explains the
  rule, so you do not need the review records.
- Paths such as `C:\Users\carbr446\...` in `distributor/` docs refer to the original machine.
- Commit messages: one line saying what changed and why, then details if needed.
