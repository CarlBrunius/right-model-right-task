# Roadmap: now, next, later

One row per track, three horizons. "Now" is the hackathon day (2026-12-01); each block becomes an issue on the
repository's board, so the plan lives on after the day. The same grid is slide 9 of the tracks deck (`slides/`).

| Track               | Now: the hackathon day                                                                                                                                                                                     | Next: the coming weeks                                                                                                                | Later                                                                                 |
| ------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| **1 Router**        | A labelled synthetic task set (30-50 tasks, labelled by people who know the rules); a classifier prompt on a SciLifeLab-hosted model; a scorecard that counts misses (too lenient) apart from over-caution | Agree the ticket format; wire in the ID scan; a source for project metadata ("unpublished" is a fact about the project, not the text) | An opencode router that starts a lane and stops; blinding and de-blinding for class b |
| **2 Distributor**   | Port the loop core to Python (Claude API + OpenLLM endpoint), with llm-relay as the R reference; run 2-3 shared tasks both ways and log tokens, cost, time and test results                                | Replay real llm-relay tasks in the port; review per task instead of once at the end                                                   | Parallel Qwens on any platform; decide whether the port replaces the R relay          |
| **3 Sensitive HPC** | Run the iris walkthrough with a laptop as "Bianca" (`sensitive-hpc/BiancaTransfer/scenario/iris/LAPTOP.md`); an inventory of other approaches (how do others move code in and results out?)                | Benchmark the approaches; a guideline and template repository; port BiancaTransfer to Python                                          | One super-repository and procedure; expand from Bianca to NAISS Sens                  |
| **4 Guardrails**    | An inventory of guardrails and procedures in use (ours included); red-team them on a fake governed project with fake IDs; count misses and false alarms                                                    | Best practices and recommendations; a portable guard kit for Claude Code and opencode                                                 | A living repository with a test suite anyone can run against their own setup          |

## Done when (the day)

| Track           | Done when                                                     |
| --------------- | ------------------------------------------------------------- |
| 1 Router        | One prompt and one model, scored reproducibly on the task set |
| 2 Distributor   | One table: cost and quality per task, both ways               |
| 3 Sensitive HPC | A newcomer follows the guideline end to end on synthetic data |
| 4 Guardrails    | A test suite anyone can run against their own setup           |

## How the tracks connect

The router writes a small ticket (see `router/README.md`). Lane a goes to the distributor; lane b is blinded locally
before Claude and de-blinded after; lane c stays with the Swedish-hosted model; lane d never reaches a model and is the
sensitive-HPC track's ground. Guardrails sit on every hand-off to a model. Agree the ticket in the first hour, then
build in parallel.
