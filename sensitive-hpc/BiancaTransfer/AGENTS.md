# Working in this repository

> **This is the hackathon copy** (`sensitive-hpc/BiancaTransfer/`, a snapshot of
> BiancaTransfer `main` on 2026-12-01). The top-level `AGENTS.md` of the hackathon
> repository applies as well. This copy leaves out the maintainer's history:
> `NOTES.md`, `devel/`, `doc/HANDOVER.md` and `doc/TASK_*.md`. Where this file cites
> them, they live in the original repository. The rules below are the original
> repository's, unchanged; in this copy, "the project root" means this folder.

Read this before changing anything. It is short because most of it is
non-negotiable. Then:

- **`doc/TASKS.md` — what to do next.** The queue, and the only queue. Every
  entry names the test that finishes it.
- `doc/DECISIONS.md` — why the design is what it is (D1–D33).
- `doc/HANDOVER.md` (original repository only) — why each task is what it is,
  what was tried, what it cost. Rationale and history; **not** the queue.

A new task goes in `TASKS.md`. A `TASK_*.md` file is only for a plan too long to
sit in a queue entry, and must be pointed at from one.

## What this is

A reusable tool for moving files between a workstation and a NAISS/UPPMAX Bianca
project. It was lifted out of a real GDPR-regulated study, which stays private.
**This repository is right now intended to become private, but may go public at a later stage.**

That last sentence is a working constraint, not a footnote. See *Publishing* below.

## The four things that must not break

1. **Nothing identifying leaves the secure host — including metadata.** A path
   discloses through manifests, journals and a wharf listing even when the file
   itself never travels. A file withheld for its *name* is counted, not named, in
   anything that crosses.
2. **Placement never merges and never clobbers.** A destination that differs from
   the agreed baseline is skipped and reported as DRIFT. The operator resolves it;
   the tool does not guess.
3. **The baseline advances only on complete success**, and both hosts end up
   holding the same epoch and the same content hash. A partial placement leaves
   the baseline where it was and the bundle in the wharf, so re-running converges.
4. **No silent failure.** Every refusal says `HALT` and why. If something exits
   without saying anything, that is a bug — see the SIGPIPE note below, which is
   exactly how that lesson was learned.

## Discipline

**A fix needs a test that fails against the pre-fix code, and you verify that it
does.** Not "a test that passes now". Revert the fix, run the test, watch it fail,
restore. Several tests in this suite exist because a plausible-looking fix turned
out to change nothing.

**Config changes touch two parsers — and a third one lives outside this repo.**
`src/config.R` and `src/config.sh` read the same `sync.conf`, and an unknown key is an error in both — so a key added to one
and not the other makes every config unreadable by the other. `test_config.R`
runs both against the same files and compares; that agreement is the only thing
keeping a hand-written parser pair honest. `move.sh` cannot depend on R, because
the bundle it places routinely *contains* the R files it would have needed.

The third parser is `readSyncConf()` in `~/.claude/hooks/llm-egress-guard.js` — the
LLM egress hook, outside this repository and outside its test suite, so nothing
here can catch a break in it. Found 2026-09-08; its own comment already called a
third parser "a liability". Two facts bound the risk, and both were measured
rather than assumed: **it reads exactly one key, `push_dirs`**, and it **fails
closed** without it (`R0/no-push-dirs` denies every read in the project). So
renaming or splitting any *other* key cannot affect it. Two things would:
touching `push_dirs`, and **moving `sync.conf` out of the project root** — it
does `path.join(root, 'sync.conf')`, and the tutorial's step 0 also uses the
root-level file as its project-root marker. Treat "`sync.conf` lives at the
project root" as a constraint, not a convention.

**Run the whole suite.** `Rscript src/tests/run_tests.R` from the project root.
It takes about three minutes and spawns real subprocesses. 1583 assertions; it
should end `0 failed`. **Update that number when you add tests** — it is a
tripwire for tests going missing, and a stale one catches nothing.

**And from a path with no space in it.** `test_move_sh.R` asserts that, and
aborts as one failure if it does not hold, so a clone under a folder like
`OneDrive - <org>` reports `1 failed` and silently runs ~200 fewer assertions.
Copy the tree to a space-free directory and run there. Measured 2026-11-18.

A tree without **`results/`** runs the full count. That is a legitimate state
the tooling must survive (§12), and `run_tests.R` deliberately does not require
it. A 2026-09-10 note here said such a copy ran 3 assertions short; it did not
reproduce, on HEAD or on the commit that wrote it (`6016c0e`), file by file, on
2026-11-27. If a count comes up short, look for a skipped bash or a stale copy
first.

**An `if` that wraps assertions must account for not running.** A guard whose
condition turns out FALSE does not fail — it is absent, and the run still says
`0 failed`. So every such guard carries one of three things: an assertion of the
same condition immediately before it, a run-time announcement of the skip, or a
`# GUARD-OK: <reason>` marker for the environmental and by-design cases.
`test_suite_lint.R` enforces this and fails closed, so a new guard has to say
which it is. It was not written for a hypothetical: scenario 21b in
`test_move_sh.R` had been copied from 21 without 21's precondition, and a
mutation to `move.sh` made five of its assertions vanish with the pass count
unmoved. A total-assertion check cannot replace it — the honest count varies with
bash, with this R's sha256 implementations and with the OS, which is four
hand-maintained numbers going stale in silence.

**An assertion that something is ABSENT must carry a control.** `expect(!grepl(x,
out), ...)` passes whenever the haystack is empty, unsearchable, or not the thing
you think it is — that is how a "this withheld name appears NOWHERE in the bundle"
assertion spent weeks comparing nothing. So each one needs, in the same file, a
positive match on the same haystack, a `$status == 0` check on the run that
produced it, a non-emptiness assertion, or an `expect_equal`/`setequal` pinning
it — or a `# NEG-OK: <reason>` marker. `test_suite_lint.R` section 3 enforces it,
section 3b bars searching a `rawToChar()` result unless a positive match sits
beside it, and section 2 extends the guard rule above to `if (cond) next`.

**When you change any of those lints, add the fixture first.** Every rule in that
file is paired with a fixture whose verdict is known, because a lint with no
positive control certifies nothing — which is the same defect it exists to find,
and it has now been the defect twice.

**`expect_error()` rejects an error that came from the TEST rather than the tool.**
It used to assert only that something threw, so a typo in a setup line passed
wearing the label of a refusal it never reached. It now fails on `object not
found`, `could not find function`, `unused argument` and a missing argument. If
you need one of those to be the expected error, you are testing R, not this tool.

**Run it under R 3.6.0 too** — Bianca's exact version, and worth installing
locally if you have not. It is on the CRAN **archive**, not the main mirror:
`cran-archive.r-project.org/bin/windows/base/old/3.6.0/`, since the ordinary
`old/` path 404s. Copy the repo to a scratch directory first so it cannot
race a concurrent 4.x run on `doc/FILE_MANIFEST.tsv`. Expect **0 failed and
exactly two fewer passes than the count above** — stated as a difference rather
than a second number, so that adding a test cannot leave one of the two silently
wrong. The gap is a single block that compares `tools::sha256sum` against the
external `sha256sum`, which cannot run on an R that has only one of them — and it
announces its own skip. This is not ceremony. On its first run it found
two test files that called `tools::sha256sum()`, absent below R 4.5, and so
*aborted* on the R this whole project is base-only for, while staying green on
4.x. A parse pass cannot catch that class: the call parses fine and dies at
evaluation.

**Do not use shell heredocs to write patch scripts.** Backslashes collapse — in
this environment, even inside a quoted `<<'EOF'`. It has silently corrupted R
regexes more than once. Write the script to a file, then run it.

## Portability floors, all of them load-bearing

| | floor | why it is not negotiable |
|---|---|---|
| R | **3.6.0**, base only | Bianca's default R with no `module load`. No native pipe, no `\(x)` lambda, no packages, and no `tools::sha256sum` — there is a discovery fallback to external `sha256sum`/`shasum`/`openssl`. |
| bash | **4.2** | Bianca's. No namerefs, and `set -u` bites on empty arrays in a way it does not in 5.x. |
| filesystem | Lustre | Slower reads than a local disk, which is how the SIGPIPE race below was finally triggered. |
| line endings | LF, on disk | `.gitattributes` normalises. Content identity is **sha256 of raw bytes**, so a CRLF file hashes differently — the transfer must be in **binary** mode. |

**Never pipe into a reader that can exit early.** `cmd | awk '...exit}'`,
`| head`, `| grep -q` — the reader quits, the writer takes SIGPIPE, `pipefail`
promotes 141 to the pipeline's status, and `set -e` kills the script *silently*.
This is a race that only fires when the input exceeds the 64 KiB pipe buffer or
the writer is slow, so it passes every test on a fast local disk and then kills
the placer on Lustre. Have the reader open the file itself, or use a here-string.
`test_move_sh.R` lints for it; that lint is load-bearing, not decoration — and on
2026-09-10 it was measured rather than trusted, which it had not been. It had **no
positive control**, so nobody could see that it recognised only 7 of 15 spellings
of its own hazard: every GNU long option was invisible (`grep --quiet` offers a
second `-` where the pattern wanted a letter), and so were `read`, `mapfile` and
`readarray` — one of which, `| while read … break`, is the literal shape of the
2026-09-02 bug it exists for. It now carries sixteen must-catch and six must-pass
fixtures. Extend those first; a widened pattern with no fixture is a guess.

## Where policy lives

Not in the code. Three files, all per-project, all shipping **empty**:

- `doc/identifiers.tsv` — the M1 identifier shapes
- `doc/allowlist.tsv` — what may leave under `gate_mode = allowlist`
- `doc/sensitivity_overrides.tsv` — reviewed exceptions, hash-pinned

A shape or a rule copied from another study looks configured and protects
nothing, which is worse than an empty file that warns. The test suite therefore
uses `src/tests/fixtures/`, never the live files — a suite that needed the live
ones could not run on the template it ships as.

**These three are also the only files exempt from the outbound content scan**
(`CONTENT_GATE_EXEMPT` in `name_gate.R`, since D22). Not a convenience: their
content *is* a description of what the scan looks for, so a row recording that
`n=2` in some file is a false positive contains the string `n=2` and would
withhold the file that records reviewed exceptions — releasable only by another
row in the file being held. Nothing else may be added to that list without a
decision entry; "files that discuss the policy" is not mechanically definable,
and the list would end up covering everything anyone wrote about the gate.

**Empty is now enforced, not just stated.** Turn it on in a development clone:

```
git config core.hooksPath .githooks
```

`.githooks/pre-commit` refuses to commit any of the three with more than one
non-comment line (its header). It is opt-in because `core.hooksPath` lives in
`.git/config` and no clone inherits it — which is deliberate, since a downstream
project **must** fill these files, and `install.sh` must never set it. It matches
the exact repo-relative paths, so `scenario/iris/reference/identifiers.tsv`, the
tutorial's answer key, is never judged. See HANDOVER item 5a.

## Publishing

This repo is private today and may go public later, which changes *when* this list
is enforced but not *whether*: a private remote may be added now, a public one only
once this list is clean. It still binds every commit made today, because **a string
committed now survives its own later deletion** — the same reasoning as D13. Write
everything as though the repo were already public; what relaxed is the release
gate, not the hygiene.

- **No real identifier shapes.** They describe a live cohort's ID format. Putting
  them in a public repo defeats the gate they configure, through the one channel
  the gate does not watch.
- **No hashes of real sensitive files, no real sensitive paths** — not in code,
  not in comments. One had to be removed from a design comment during the lift.
- **No study specifics** in rationales or examples: not a subgroup size, not a
  timepoint, not a cohort's file naming.
- Git history counts. The originating project's history carries all of the above.

In this copy, `sync.conf`'s `uppmax_user` and `naiss_project` hold placeholders
(`your-uppmax-user`, `naiss0000-0-0000`). Put in your own locally; do not commit
real ones to a public repository.

## Two things to leave alone

- **Do not run the transfer tooling on Bianca from a script or an agent.** The
  operator drives it there. Every writing tool writes in one call when its run
  is clean (D33 lists, per tool, what clean means), and it still prints the plan
  first. A run that is not clean stops before the write with exit 6, and the
  operator reads it and decides; `--force` is that decision. On the workstation
  an agent may run `pack_transfer.R` and `stage_review.R` with no flag, never
  with `--force`, `--discard=` or `--accept-new-placer` unless the operator says
  so in that session. *Until T-46 ships, a no-flag run is still a dry run and
  the old `--pack`/`--apply` are the write.*
- **Do not weaken a gate to make a test pass.** If a test needs an exception,
  that exception is itself the thing to review.
