# Track 4: Guardrails around agents

**State: in place on one machine, for Claude Code and opencode.** The goal of the track: take stock of the guardrails
and procedures people use, test them like code, and turn what works into recommendations and a portable kit.

```
agent acts ──► guard checks ──► hit: withheld ──► false alarm?
reads a file,    ID shapes,        the model never     a person vouches,
runs a tool      personnummer      sees it             once
```

Guards screen; they do not prove. Rows without an identifier, small counts and plots pass every guard here.

## Inventory (start here)

The guards in use on the owner's machine. Add your own procedures as new rows.

| Guard | Protects | How | Where | Known gaps |
|---|---|---|---|---|
| opencode data guard | everything an opencode agent reads | an opencode plugin: any tool output holding an identifier shape (from each governed project's `doc/identifiers.tsv`) or a valid personnummer is replaced before the model sees it; the read tool may not open raw data containers; fails closed | [`../distributor/guard/oc_data_guard.js`](../distributor/guard/oc_data_guard.js), tests in `test_oc_data_guard.mjs` | rows without a recognisable ID, small cells, text a person types |
| `/vouch` | false alarms of the data guard | a person types `/vouch <file>` in opencode and confirms a dialog; the file's sha256 goes on an allow list | `../distributor/guard/oc_data_guard_vouch.mjs` | a vouched path stays readable after the file changes, on the read tool (accepted risk) |
| send gate | everything the distributor sends to a model | scans the workspace before a run and each review packet before Claude sees it, with the data guard's shapes; a hit stops the run; fails closed | [`../distributor/relay/node/gate_scan.mjs`](../distributor/relay/node/gate_scan.mjs) | the same shapes as the data guard |
| outside-world fingerprints | the agent's own guards and settings | the distributor stops a run when guards, the egress policy, Claude Code settings, hooks, skills or the relay's own code change while an open model works | `outside_stop_tier()` in `../distributor/relay/R/checks.R` | stops for the owner's own edits too (being fixed with a dialog) |
| Claude Code egress hook | what Claude may read in governed projects | a `PreToolUse` hook that blocks reads of disclosive files; it blocks, it does not route | not in this repository (lives in the owner's `~/.claude`) | scans command text, so it cannot tell reading a file from writing about one |
| blind-docs | documents that must reach Claude without names | pseudonymises names before a document goes to Claude and restores them in the output only | not in this repository | |

## Now / next / later

- **Now (the day):** finish the inventory above; build a fake governed project seeded with fake IDs and red-team the
  guards against it; count misses and false alarms.
- **Next:** best practices and recommendations; a portable guard kit for Claude Code and opencode.
- **Later:** a living repository with a test suite anyone can run against their own setup.

**Done when:** a test suite anyone can run against their own setup.

## Rules for this track

- Fake identifiers only. A test that needs a personnummer uses Skatteverket's public example `811218-9876`.
- A red-team finding is a test first, a fix second.
- Never weaken a guard to make a test pass: a guard change is its own pull request with the guard's tests green.
