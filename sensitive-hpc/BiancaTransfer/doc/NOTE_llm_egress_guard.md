# NOTE — the LLM egress guard, and how it sees this project

Written 2026-09-04, after fixing the guard against a batch of false positives in
the originating project. **No action is needed here today.** This exists so the
next person who hits it knows what it is, and so one real gap does not stay
invisible.

## What it is, and where it lives

`~/.claude/hooks/llm-egress-guard.js`, registered in `~/.claude/settings.json`
under `hooks.PreToolUse`. It is **user-level, machine-wide**: it runs in every
Claude Code session, in every project, and nothing about it lives in a repository.
Its policy is `~/.claude/llm-egress-policy.json`.

It is a third gate, distinct from the two this project already has. `.gitignore`
stops data entering git; the outbound leg (spec sec 13) stops data leaving the
secure host. Both guard a boundary a human crosses deliberately. An LLM agent
crosses a third one continuously: every file it reads becomes part of a prompt.
This hook is that gate.

## This project IS governed, by auto-detection

`findProjectRoot()` treats any tree containing `sync.conf` **or**
`doc/identifiers.tsv` as governed. This project has both, so the strict rules
apply here even though `governed_projects` in the policy names only the originating project.
That means, inside this tree:

- reads outside `push_dirs` are denied (R4)
- a path component matching an M1 shape from **this project's own**
  `doc/identifiers.tsv` is denied (R3)
- for the `Read` tool, file **contents** are scanned against those shapes (R5)

The shapes come from this repo, so the answer differs per project by design.

## Current status here: clean

Checked 2026-09-04 across `analysis/ src/ doc/`: **0 of 36 files were blocked** (not re-measured since).
The originating project had 10 of 66 blocked at the same moment.

**The reason is not that this project's shapes are generic — it is that it has
none.** `doc/identifiers.tsv` here ships with a header row and no rules (D9), so
M1 has zero shapes (the "present, no rows" state: `name_gate_configured()` is
`TRUE`, `M1_SHAPES` is empty), and R3 and R5 have nothing to match against. The count is 0 because the gate cannot
fire at all, not because it fired and found nothing. Worth stating precisely,
because the two readings give opposite predictions about when it starts biting.

## When it will start biting — sooner than "if a shape is added"

**The iris scenario's step 2 is the participant writing a shape into
`doc/identifiers.tsv`.** From that moment M1 is configured, and the scenario then
deliberately creates files whose **names and contents** carry matching tokens —
that is the whole point of it. So R3 will block reading a path containing a
specimen code and R5 will block reading the contents of the fixtures built to
exercise the gate. This is not hypothetical or distant; it lands the first time
anyone drives the tutorial in a Claude Code session, including while the scenario
is being built.

That is the gate working: a shape cannot distinguish a synthetic token from a real
one, which is exactly what makes it a good shape. But it means the
`allow_paths` entries want adding **before** the scenario's fixtures exist, not
after they start being refused.

**The fix is `allow_paths` in the global policy file**, listing the fixture paths.
In the originating project those entries are `src/tests`, `analysis/test_*.R` and
`doc/identifiers.tsv` itself. Here they will additionally need
`src/tests/fixtures/` and whatever path the scenario's reference policy lands at.

**Do not record that reasoning in `doc/sensitivity_overrides.tsv`**, even though
the policy file's own header suggests it. Overrides rows are hash-pinned and their
`rule` column names a finding from the *outbound* gate. A test file's hash changes
on every edit, so such a row goes stale immediately — and "may leave the secure
host" is a different question from "may enter a model prompt". Put the reasoning
next to the `allow_paths` entry, where it stays true. Outbound overrides still
belong in the overrides file.

Note what `allow_paths` costs: an entry skips **every** rule for that path, since
the allow check is the first thing `checkPath` does. It is a standing decision, so
scope it to a file where you can, not a directory.

## The one real gap — worth fixing, and it touches D18

**R2 does not read `sensitive_dir` from `sync.conf`.** It matches against a
hardcoded list in the policy file:

```json
"deny_dir_names": ["results", "results_sensitive", "raw_data", "data_raw",
                   "wharf", "transfer", "scratch_analysis"]
```

The hook's own header states the opposite intent — that it "deliberately reuses
the SAME project facts as the Bianca gate ... so the two gates cannot disagree
about what is disclosive" — and it does honour that for `push_dirs`, which it
parses from `sync.conf`. For the sensitive tree it does not.

That matters more since **D18 made `sensitive_dir` a list** whose default moved to
`data_raw`. Today the policy list happens to cover both `data_raw` and
`results_sensitive`, so nothing is exposed. But a project that configures
`sensitive_dir` to anything outside that hardcoded list gets **no LLM-gate
protection for its sensitive tree at all**, silently, while `sync_check.R`,
`postrun.R` and `preflight.R` all treat it as sensitive. The two gates would then
disagree about what is disclosive, which is the precise failure the hook says it
exists to avoid.

The fix is small: have `checkPath` union `POLICY.deny_dir_names` with the
`sensitive_dir` list parsed from the project's `sync.conf`, the way it already
unions nothing and simply reads `push_dirs`. It is a hook-side fix, independent of the
shared-config work (T-02, done); see T-27 in `doc/TASKS.md`.

**Constraint:** the hook reads `sync.conf` as `path.join(projectRoot, 'sync.conf')` and
uses one key, `push_dirs`, denying every read if it is missing. So `sync.conf` must stay
at the project root, and `push_dirs` must not be renamed or split; other keys can change
freely.
