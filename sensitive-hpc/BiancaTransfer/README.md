# BiancaTransfer

A file-sync protocol for two hosts that cannot talk to each other: your
workstation, and a NAISS/UPPMAX **Bianca** project holding regulated data.

Bianca has no outbound network. Files cross through an SFTP *wharf* that you
drive by hand. That is safe and also easy to get wrong — the failure that matters
is not losing a file, it is a file going the wrong way, or an edit on one host
silently overwriting a newer edit on the other. This tool makes both of those
loud instead of quiet.

```
  workstation                    wharf (SFTP)                    Bianca
  ───────────                    ────────────                    ──────
  pack_transfer.R  ── bundle ──▶  to_bianca/  ── by hand ──▶  move.sh   (place)
  stage_review.R   ◀── bundle ──  from_bianca/ ◀── by hand ──  postrun.R (gate)
```

Both hosts hold the same **baseline manifest** — every tracked path, its mode,
its hash, its size, under a numbered epoch. Every exchange is classified against
that baseline, so `NEW`, `UPDATE`, `ALREADY-PLACED` and `DRIFT` are decided by
content rather than by timestamps or by whoever spoke last. A file that differs
from the baseline on the receiving host is **skipped, never merged and never
clobbered**, and the baseline does not advance until the whole placement
succeeded.

The two directions are deliberately not symmetric. Code and docs go **in**; that
is not a disclosure. Results come **out**, and the outbound leg runs a gate:
identifier shapes, small counts, a file-type denylist, and a content scan — on
names *and* on contents, because a clean filename says nothing about what is
inside the file.

## Start with the worked example

**[`scenario/iris/README.md`](scenario/iris/README.md) drives the whole loop on
synthetic data** — from an empty project, through an analysis on Bianca, to
results coming back out past the gate — on a project you need no data of your own
to run. Every step is spelled out, and the disclosure gate is watched firing on
eight real artifacts. If you are here for the first time, go there; this page is
the summary, not the instructions. **No Bianca project?**
[`scenario/iris/LAPTOP.md`](scenario/iris/LAPTOP.md) runs the same exchange with
two folders on one laptop playing the two hosts.

## Quick start

Every tool runs in the container, through `src/run.sh` (see *Requirements*):

```bash
bash src/run.sh preflight          # can this host run the protocol at all?
bash src/run.sh sync_check verify  # does the tree still match the baseline?
```

The baseline is authored **once, on the host that holds the data**, with
`bash src/run.sh sync_check write`. On a host that holds no data — no
`sensitive_dir` tree with anything in it — `write` refuses, because two hosts writing
baselines produce two manifests claiming the same epoch and every later exchange
then compares against a fiction. Say so explicitly with `--bootstrap`, plus
`--allow-empty=<dir>` for any tracked directory that really is empty. Both
refusals name their own remedy, so you can also just run it and read.

Then, to send work **to** Bianca:

```bash
bash src/run.sh pack_transfer            # DRY RUN: classify and report
bash src/run.sh pack_transfer --pack     # build the bundle in wharf/to_bianca/
# ...carry it across in BINARY mode...
bash src/run.sh move                     # on Bianca: DRY RUN, validate and plan
bash src/run.sh move --apply             # place it
```

**Every tool that moves files is two-stage, and the dry run is the default that
writes nothing.** Read it before you apply it — half the design exists so that a
person sees the plan before the write. (`sync_check.R write` is the exception: it
writes the baseline at once, so read what it will cover first.)

Run the installed `src/move.sh` from the project root as above: it finds the one
bundle in the wharf by itself. The first transfer has no installed copy yet, so
run the command `pack_transfer.R` prints, which uses the bundle's own `move.sh`. `<wharf>` there is
*the receiving host's* configured wharf, never the sender's, and
`bash src/run.sh preflight` prints it resolved on its `wharf bianca:` line (and the
workstation's on `wharf local:`). Read the `wharf bianca:` line on Bianca before
your first transfer: a wharf that is not where you think it is
halts the placer on its containment check, and it is the most common first-run
mistake there is.

And to bring results **out** — the leg where a disclosure is possible, and the
only one that runs the gate:

```bash
bash src/run.sh postrun                  # on Bianca: DRY RUN, what would leave and why
bash src/run.sh postrun --pack           # build the review bundle
# ...carry it across in BINARY mode...
bash src/run.sh stage_review             # on the workstation: DRY RUN, read REVIEW.md
bash src/run.sh stage_review --apply     # archive it and place it
```

Read `REVIEW.md` in the bundle before applying. It lists what travelled, what was
withheld and under which rule — and it *counts* without naming anything withheld
for its name, because a path discloses through a listing even when the file it
names never moves.

## Before your first real transfer

Three files decide what this tool protects, and **all three ship empty on
purpose**:

| file | what it is |
|---|---|
| `doc/identifiers.tsv` | the ID shapes for *your* study. Nobody can guess these. Empty means M1 never fires. |
| `doc/allowlist.tsv` | which results may leave, when `gate_mode = allowlist`. Empty means nothing leaves. |
| `doc/sensitivity_overrides.tsv` | reviewed exceptions: one signed row per file *and* rule, pinned to the exact bytes reviewed. Empty means no exception is in force. |

They are empty rather than pre-filled because a shape or a rule copied from
another study is a rule that *looks* configured and catches nothing — worse than
an empty file, which at least warns. `identifiers.tsv` is not optional: the
outbound leg refuses to run if the file is absent, and runs with a warning while
it has no rows — which is how it ships. Fill it in before your first real
outbound transfer. Leave
`gate_mode = review` until your project knows what it emits.

An override is a row you write and sign, never a flag you pass, and it is pinned
to a hash: edit the file and the decision goes stale and says so, because the
decision was about those bytes and not about that filename.

## Mounting the wharf

**Optional, and new** (T-50, decision D34, built 2026-12-01; not yet run against
the real bianca-sftp). Instead of carrying bundles by hand, mount Bianca's wharf
on the workstation and point `wharf_local` at the mount. `pack_transfer.R` then
writes straight into Bianca's wharf, and `stage_review.R` reads straight out of
it. Both hand carries go; nothing changes on Bianca.

```
  workstation                     Bianca's wharf, mounted               Bianca
  pack_transfer.R  ── writes ──▶  to_bianca/   ◀── reads ──  move.sh
  stage_review.R   ◀── reads ──   from_bianca/ ◀── writes ── postrun.R
```

**1. Install sshfs.** Linux: the `sshfs` package (Ubuntu) or `fuse-sshfs`
(Fedora, RHEL). macOS: macFUSE with its SSHFS package, or FUSE-T with
`fuse-t-sshfs`; macFUSE needs its system extension allowed in System Settings.
Windows: SSHFS-Win.

**2. Mount it**, from inside SUNET. The password is your UPPMAX password; the
"Second factor" prompt wants the 2FA code. The sftp server lists your projects
at its root, and your wharf is `<project>/<uppmax-user>` under it:

```bash
mkdir -p ~/bianca_wharf
sshfs <uppmax-user>@bianca-sftp.uppmax.uu.se:<project>/<uppmax-user> ~/bianca_wharf \
      -o reconnect,ServerAliveInterval=15
```

**Check that it is the right folder** before you trust it: `ls` it on the
workstation and `ls` the `wharf_bianca` path on Bianca, and see the same
entries. The tools check that a mount is live, not that it is yours.

**Mount as the same UPPMAX user who runs `postrun.R` on Bianca.**
`stage_review.R` clears the review bundle out of the wharf once it is placed,
and it can only delete files that the mounting account owns. With another
account it stops with a HALT and leaves the bundle in place (measured with a
real sshfs mount, 2026-12-01).

**3. Point `sync.conf` at it.** It is the shared file, so this goes into both
copies, and only once **both hosts run the new `src/`**: a tool older than this
change refuses a `sync.conf` that sets the key, and on Bianca `move.sh` reads
the installed parser before a bundle can update it.

```
wharf_local       = /Users/<you>/bianca_wharf
wharf_local_mount = yes
```

`Rscript src/preflight.R` on the workstation then prints
`wharf local mount   live: <uppmax-user>@bianca-sftp... mounted on ...`.

**What changes.**
- `pack_transfer.R --pack` says the bundle is **already in Bianca's wharf**.
  Do not upload it as well.
- When the mount is down, `pack_transfer.R --pack`, `stage_review.R` and
  `preflight.R` refuse. An unmounted mount point is an ordinary empty folder,
  and a bundle packed into it would never reach Bianca.
- **`postrun.R --pack` is now the release.** The workstation sees the review
  bundle as soon as it is written, so there is no later moment to read
  `REVIEW.md` and decide not to download. Read the verdicts in postrun's dry
  run instead.
- While mounted, everything in your wharf is visible on the workstation, to
  anything running there, coding agents included. Keep the mount point outside
  any folder an agent may read, and unmount when you are done:
  `umount ~/bianca_wharf` (macOS), `fusermount -u ~/bianca_wharf` (Linux).

To try it without Bianca, see "No carrying" in
[`scenario/iris/LAPTOP.md`](scenario/iris/LAPTOP.md).

## What it assumes about you

That everyone with access is trustworthy and that **mistakes are the enemy**. The
gates catch slips, not attackers: someone with a shell on the secure host can
always defeat them. Read `doc/THREAT_MODEL.md` before relying on this for
anything that matters — it is short, and it is specific about what is *not*
claimed.

## Requirements

A container engine on **both** hosts (D36): Apptainer or Singularity, Docker, or
conda. `src/run.sh` uses the first it finds, in that order, and runs the tool in
the image built from `environment.yml` (R 4.5.3, bash, coreutils, diffutils,
findutils, git, pinned; `conda.lock` pins every package):

Apptainer, Singularity and Docker need no setup: on first use `src/run.sh` pulls
the pinned image (with Apptainer or Singularity into
`archive/transfer_log/transfer.sif`, kept only if its sha256 is the pinned one).
conda (linux-64) needs the environment once:

```bash
conda create -n transfer --file conda.lock
```

Bianca has no network: the image reaches it in a bundle. Add `--with-sif` to a
`--pack` (D35); the receiving command `pack_transfer.R` prints runs that bundle's
own `move.sh` in the image it carries, and `move.sh` installs the image as
`archive/transfer_log/transfer.sif`, where `src/run.sh` finds it from then on.
Send it again only when the image changes.

Content identity is the sha256 of **raw bytes**, so transfers must be in binary
mode — a client in text mode rewrites line endings in flight and every payload
then fails its hash on arrival.

To rebuild the images, see the header of `environment.yml`.

## Documentation

- **`scenario/iris/README.md` — the worked example. Start here.** Three layers: the
  loop in one line, a terse command-by-command version, and a full walkthrough
  whose screens are quoted from real runs rather than written by hand
- `doc/THREAT_MODEL.md` — what the gates do and do not claim
- `doc/DECISIONS.md` — why the design is the way it is, decision by decision
- `scenario/iris/LAPTOP.md` — the same exchange with no Bianca: two folders on one laptop
- `doc/TASKS.md` — what is next: the only queue, and each entry names the test that finishes it
- `sync.conf` — every setting, explained where it is defined
- `AGENTS.md` — the working constraints, if you are changing the code (`CLAUDE.md` points to it)

Setup is two commands (T-01), one per host:

- **Workstation:** `bash src/install_local.sh --user=<uppmax-user> --project=<naiss-project> --local-dir=<new folder>
  --bianca-dir=<workdir>` creates a separate project root (a copy, not a clone, with empty policy files), fills in
  `sync.conf`, runs preflight, and stages `install_bianca.sh` with the files to upload. `<workdir>` is a name
  (`/proj/<naiss-project>/<name>`) or a full path on Bianca; a full path is passed on as `--target=` below.
- **Bianca:** upload `src/`, `doc/`, `sync.conf` and `install_bianca.sh` to the wharf (binary mode), then
  `bash <wharf>/install_bianca.sh` (dry run) and `--apply`: it checks the wharf matches `sync.conf`, installs into
  `/proj/<naiss-project>/<workdir>/` (or `--target=<full path>`), clears the wharf root, runs preflight and authors epoch 1, leaving
  `FILE_MANIFEST.tsv` in the wharf for the workstation to download.

Tested on a laptop with folders playing the hosts, and run on Bianca on 2026-12-01 (the `--target` option only on a
laptop so far). `scenario/iris/README.md` step 0
still describes the same setup by hand.

## What each file does

| Path | Runs on | What it does |
|---|---|---|
| `src/preflight.R` | both | can this host run the protocol? Checks R, bash, the sha256 tool, `sync.conf`, the wharf and the baseline; prints `N pass, N warn, N FAIL` |
| `src/sync_check.R` | both | `verify`: does the tree match the baseline manifest? `write`: author or advance the baseline (Bianca only) |
| `src/pack_transfer.R` | workstation | the inbound leg: classify what changed against the baseline, `--pack` a bundle into `wharf/to_bianca/` (`--with-sif` adds the container image) |
| `src/move.sh` | Bianca | place an inbound bundle into the tree: hash-checked, journaled, never clobbers a file that drifted (`--apply`) |
| `src/postrun.R` | Bianca | the outbound gate: screen `results/` (identifier shapes, small counts, file types, contents), `--pack` the review bundle |
| `src/stage_review.R` | workstation | check a review bundle and, with `--apply`, archive and place it |
| `src/config.R`, `src/config.sh` | both | read `sync.conf` (one parser per language, tested to agree) |
| `src/name_gate.R`, `src/overrides.R` | both | the gate's rules (the outbound gate, and the name checks on the inbound leg), and the reviewed exceptions in `doc/sensitivity_overrides.tsv` |
| `src/hash_util.R`, `src/manifest_io.R`, `src/bundle_util.R` | both | sha256 of raw bytes, the manifest format, the bundle layout |
| `src/tests/` | — | the test suite: `bash src/run.sh tests` from this folder, about 1,750 assertions, `0 failed` |
| `sync.conf` | both | every setting, one byte-identical file on both hosts |
| `src/run.sh` | both | run a tool in the container: apptainer, singularity, docker or conda (see *Requirements*) |
| `environment.yml`, `conda.lock` | both | the runtime the container is built from |
| `doc/identifiers.tsv`, `doc/allowlist.tsv`, `doc/sensitivity_overrides.tsv` | — | the three policy files, shipped empty (see above) |
| `scenario/iris/` | — | the worked example: `README.md` (the walkthrough), `LAPTOP.md` (no Bianca), the analysis scripts for two cycles, and the answer key in `reference/` |
| `doc/` | — | `THREAT_MODEL.md`, `DECISIONS.md` (D1–D36), `TASKS.md` (the queue), `IRIS_SCENARIO.md` (how the example was designed) |

## Known bugs

Open, from `doc/TASKS.md` (each entry there says how it was found and which test will close it):

- **T-07** — `--purge-backups=now` needs a bundle waiting in the wharf. With none in flight the installed
  `src/move.sh` halts with "no bundle to place" before it reaches the purge (`doc/THREAT_MODEL.md` has the
  workaround).
- **T-08** — run as the installed copy, `move.sh` skips the check that the bundle's placer is the one installed.
- **T-09** — `gate_mode`'s built-in default is `allowlist`, while the shipped `sync.conf` says `review`.
- **T-10** — step 0 of the walkthrough does not say that the first tooling upload must be in binary mode.
- **T-31** — some captured console screens in the walkthrough predate the shared `sync.conf` (2026-11-29), e.g. the
  preflight screen's `wd_name` line. The commands are current; a few screens are not.
- **T-40** — step 0's clone route cannot reproduce the epoch-1 file count the walkthrough quotes.
- **Results enter the baseline by hand.** Files the gate let out reach the workstation, but they join the baseline
  only after someone runs `bash src/run.sh sync_check write` on Bianca, so the workstation's `verify` lists them as
  `UNTRACKED` until then. T-49 is the fix.
- The walkthrough's own list: "Rough edges you will meet" in `scenario/iris/README.md`.

## Plans

**Short term** (decided, in this order):

- **T-46** — one call per leg: with no flag a tool writes when its own checks are clean and stops with exit 6 when
  they are not; `--dry-run` only looks, `--force` writes anyway (decision D33). The placer half (`move.sh`) is built and
  tested on a branch; the four R tools follow. Until both halves ship, the flags here stay `--pack` / `--apply`.
- **T-48** — the three policy files survive how people really fill them in (forgiving readers), and
  `postrun.R --approve` writes the override row for a finding the gate raises (decision D32).
- **T-49** — drop `sync_check.R write` from the routine cycle: the next push records the reviewed `results/` rows.
- **T-01** — `install.sh`, so that first-run setup stops costing an afternoon; then **T-31** re-captures the
  walkthrough's screens.
- **T-50** — mount Bianca's wharf on the workstation so nothing is carried by hand ("Mounting the wharf" above).
  Built on a branch at the hackathon, 2026-12-01; decision D34 awaits the operator, and a run against the real
  bianca-sftp is still to do.

**Long term:**

- A Python port (T-32), decided and deferred until a second secure platform (NAISS Sens / Arrhenius) is in use.
- `--root` on every tool (T-18), host labels in every banner (T-17), tool folders under `.bt/` (T-14).
- Batch the content scan of big files without moving the decision (T-19); stable refusal codes for tests (T-39).
- Packaging: an R package or scripts, one repository or two (T-24).

## About this copy

A snapshot of BiancaTransfer taken on 2026-12-01 for the hackathon. The maintainer's working history is not part of
it (`NOTES.md`, `devel/`, `doc/HANDOVER.md` and the `doc/TASK_*.md` plans); where `AGENTS.md`, `doc/TASKS.md` or
`doc/DECISIONS.md` cite them, the citation is background this copy does not carry. `sync.conf`'s `uppmax_user` and `naiss_project`
hold placeholders (`your-uppmax-user`, `naiss0000-0-0000`): put in your own for a real Bianca project, or follow
`scenario/iris/LAPTOP.md`.
