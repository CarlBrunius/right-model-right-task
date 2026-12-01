# Right model, right task, safe data

Researchers now have two kinds of AI helper: Claude, which is capable and costly, and the open models SciLifeLab
hosts in Sweden, which are free but slower. In health research the data decide too. Some material may only go to a
model hosted in Sweden; personal data may go to no model at all. Today each of us makes that call by hand, every
time.

This repository is the starting point for a hackathon (SciLifeLab, _AI agents in life science_, 2026-12-01) that
builds the missing pieces: **route** each task by who may see it, and **delegate** the work to whoever does it best.

```
                    ┌──────────────────────────────────────────────────────────────┐
  task ──► Router ──┤ a  not sensitive     ──► Distributor: Claude plans, open models type, Claude reviews
  (who may          │ b  blindable         ──► blinded locally ──► Claude ──► de-blinded locally
   see it?)         │ c  unpublished       ──► open model hosted in Sweden only
                    │ d  personal data     ──► no model; secure cluster (Sensitive HPC)
                    └──────────────────────────────────────────────────────────────┘
           Guardrails sit on every arrow into a model: ID scan, send gate, data guard
```

## The four tracks

| Track           | Question                                             | Status                                                                                                                 | Start here                                  |
| --------------- | ---------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------- | ------------------------------------------- |
| 1 Router        | Who may see this task?                               | **New**: the rules are written, nothing is built                                                                       | [`router/`](router/README.md)               |
| 2 Distributor   | Who should do the typing?                            | **In use** on one Windows machine, in R: port it                                                                       | [`distributor/`](distributor/README.md)     |
| 3 Sensitive HPC | How do code and results cross into a secure cluster? | **In place** (BiancaTransfer): extend                                                                                  | [`sensitive-hpc/`](sensitive-hpc/README.md) |
| 4 Guardrails    | What stops an agent reading personal data?           | **In place** on one machine (the opencode guard and the send gate are here; the Claude Code hook is described): extend | [`guardrails/`](guardrails/README.md)       |

What each track does now, next and later: [`ROADMAP.md`](ROADMAP.md). The slides from the day: [`slides/`](slides/).

## Your first 15 minutes

Every track README starts with a "15-minute start": what to install, one thing to run or do, and what you should
see. The quickest ones:

| Track           | Try this first                                                                                                                                      | Needs                                                                                    |
| --------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------- |
| 1 Router        | Label the six seed tasks in [`router/tasks_template.tsv`](router/tasks_template.tsv) yourself, then compare with a neighbour                        | nothing                                                                                  |
| 2 Distributor   | Read [`distributor/CODEMAP.md`](distributor/CODEMAP.md), then run the toy task's tests: `cd distributor/stage2/toy` and `Rscript tests/run_tests.R` | R                                                                                        |
| 3 Sensitive HPC | The one-laptop iris walkthrough, [`sensitive-hpc/BiancaTransfer/scenario/iris/LAPTOP.md`](sensitive-hpc/BiancaTransfer/scenario/iris/LAPTOP.md)     | R, bash 4 or newer, the mixOmics package (Bioconductor; a large install, start it first) |
| 4 Guardrails    | `node guardrails/try_gate.mjs`: the real send gate on a fake governed project                                                                       | Node.js 22 or newer                                                                      |

## Model access

The router and distributor tracks call models. Use the keys the organisers hand out for the day (Claude and the
SciLifeLab-hosted open models); how to get them is the organisers' part. Keep keys in environment variables or your
own tool's config, never in this repository. Without a key, an OpenAI-compatible local server (LM Studio, Ollama)
works for trying things out, slower and weaker than the hosted models.

## Ground rules

- **Synthetic data only.** No real participants, identifiers or unpublished results, in code, prompts, issues or
  commits. Fake identifiers are welcome: they make the tests honest.
- **Keys stay private.** API keys never go into code, chats or commits.
- **Screened is not proven.** A guard that found nothing has screened the data; it has not proven it safe. Say which
  one you mean.
- **Small pieces, each with a test**, in this one shared repository.

> "We build tools for health data. If our demo can leak a fake ID, the real tool can leak a real one."

## How to join

- **You write code (by hand or with an agent):** pick a track, read its README, take an item from its "Now" list in
  [`ROADMAP.md`](ROADMAP.md), fork the repository, work on a branch in your fork, and open a pull request. New code
  goes in its track's folder (for example a Python port in `distributor/python/`, a router in `router/`). Point your
  coding agent at [`AGENTS.md`](AGENTS.md) first. Run [`prek`](https://prek.j178.dev) `install` once: it formats
  and lints each commit as CI does. On Windows, keep LF line endings in your clone first (see
  [`AGENTS.md`](AGENTS.md#conventions)), or prek's line-ending hook rewrites every file.
- **You do not code:** the router needs people who know what is sensitive in their field (to label tasks), the
  guardrails track needs red-teamers who try to sneak fake IDs past the guards, and every track needs someone to say
  whether the result is usable.
- **You run work on a secure cluster** (Bianca, NAISS Sens): the sensitive-HPC track wants your procedures.

## What is in this repository

| Path             | What                                                                                                                                        |
| ---------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| `router/`        | The routing rules (classes a-d, decision order, blinding rules) and the plan for a router                                                   |
| `distributor/`   | llm-relay, a working delegation loop in R (Qwen through opencode writes, Claude Opus reviews), with its design documents, tests and results |
| `sensitive-hpc/` | What BiancaTransfer does and the plan for this track; a copy of BiancaTransfer itself in `sensitive-hpc/BiancaTransfer/`                    |
| `guardrails/`    | An inventory of the guards in use and the plan to test them                                                                                 |
| `slides/`        | The pitch slide and the tracks deck                                                                                                         |
| `ROADMAP.md`     | Now, next and later for each track                                                                                                          |
| `AGENTS.md`      | Rules and entry points for coding agents (Claude Code, opencode, Codex, Cursor, ...)                                                        |

## Status and honesty

Everything here was built by one person (Carl Brunius, NBIS) for his own work, mostly with AI agents. It is a
snapshot taken on 2026-11-30, not a release: it has been used on real tasks but never installed anywhere else. The
numbers quoted in the slides and READMEs come from his own runs, not from a benchmark.

Contact: Carl Brunius, carl.brunius@nbis.se. Licence: MIT ([`LICENSE`](LICENSE)).
