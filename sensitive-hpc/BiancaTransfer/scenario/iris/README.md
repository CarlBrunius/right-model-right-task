# The iris scenario

A worked example you can run end to end on your own Bianca project, with no data
of your own and nothing to download. It sends two analysis scripts **in**, runs
them on Bianca, and brings the results **out** through the disclosure gate — and
it is built so that every gate fires at least once, on a file a real PLS-DA
workflow actually produces.

**Nothing here is planted to trip a gate.** The eight files cycle 1 writes are
the eight files this analysis writes. Six of them are refused — and working out
*which* six, before you run anything, is the exercise.

The *data*, on the other hand, is deliberately built — 150 synthetic specimens,
four flower measurements and **96 columns of pure noise** — and step 4 explains
exactly why and shows you the measurements that justify it. Knowing which parts
were engineered and which fell out of the analysis is the difference between a
demonstration and a conjuring trick, so the tutorial says so each time.

Budget about **half a morning** for cycle 1 and an hour for cycle 2. You can stop
after cycle 1 and still have got the point.

**No Bianca project?** [`LAPTOP.md`](LAPTOP.md) runs the same exchange on one
laptop, with two folders playing the two hosts. Keep this page open beside it: it
uses the steps below.

**This page has three layers.** Read the first, work from the second, and drop
into the third when something halts and you want to know why.

1. **TL;DR** — the loop in one line. One screen.
2. **The quick version** — every command in order, with what to check at each.
   This is the one to keep open while you work.
3. **The full walkthrough** — the same run with every screen quoted, every
   verdict predicted before it appears, and the reasoning behind each gate.

---

# 1. TL;DR

One exchange, both directions:

```
pack → carry → place → run → postrun → carry → apply
```

Two legs, and **they are not symmetric**:

```
  workstation                    wharf (SFTP)                    Bianca
  ───────────                    ────────────                    ──────
  pack_transfer.R  ── bundle ──▶  to_bianca/  ── by hand ──▶  move.sh   (place)
  stage_review.R   ◀── bundle ──  from_bianca/ ◀── by hand ──  postrun.R (gate)
```

**Code and docs go in. That is not a disclosure**, so the inbound leg checks
names and file types and little else. **Results come out, and that leg runs the
gate.** Everything else in the design follows from that one asymmetry.

Three things worth knowing before you start:

- **Every tool is two-step: dry run, then do it.** The dry run is the default and
  writes nothing, every time, on both hosts. `--pack`, `--apply` are the second
  step.
- **Nothing is decided by timestamps.** `NEW` / `UPDATE` / `ALREADY` / `DRIFT` are
  decided by content hash against an agreed baseline, so re-running converges
  instead of compounding.
- **A file that leaves has been screened, not cleared.** You are the release
  decision. If anyone leaves believing otherwise, the tool has made them worse off.

---

# 2. The quick version

Every command, in order. Numbers below are from a **real run on Bianca on
2026-09-06** — yours will differ in hashes, bundle ids and file counts, because
those depend on your own tree. The **verdicts** should match exactly.

### Setup, once

```bash
# workstation
git clone <this repo> MyBiancaTest && cd MyBiancaTest
mkdir -p analysis results        # git stores no empty directories; these are not in the clone
# edit sync.conf: uppmax_user, naiss_project, wd_local, wd_bianca
```

SFTP the tree to your Bianca wharf, then on Bianca **copy** it into your project
root and **`rm` what you copied from the wharf root** — `cp` not `mv` (moving
across filesystems fails), and preflight FAILs on anything left loose in the
wharf. Step 0 of the full walkthrough has the exact commands. `sync.conf` is one
file, byte-identical on both hosts — there is no Bianca copy to write. What
differs is which key each host reads: the workstation reads the keys suffixed
`_local`, Bianca reads the keys suffixed `_bianca`. Setting up Bianca is filling
in the two `_bianca` labels in the shared file, and one of them is the one
everybody gets wrong:

```
wd_bianca    = <your Bianca workdir>
wharf_bianca = /proj/nobackup/{naiss_project}/wharf/{uppmax_user}/{uppmax_user}-{naiss_project}
```

> **`wharf_bianca` must be set, not left at its built-in default `wharf`.** If
> you leave it, `move.sh` computes a wharf inside your project root, your bundle
> is not in it, and the placer halts on the containment check. To check it took,
> run `Rscript src/preflight.R` and read the `wharf bianca:` line at the top: it
> is the resolved absolute directory, so on Bianca it must **not** be under your
> project root.

Author the first baseline **on Bianca** — it owns it — then carry it home:

```bash
# Bianca
Rscript src/sync_check.R write --bootstrap --allow-empty=analysis,results
#   -> Wrote doc/FILE_MANIFEST.tsv: ... epoch 1 ...
# copy doc/FILE_MANIFEST.tsv to the workstation's doc/
```

Then, on **both** hosts:

```bash
Rscript src/preflight.R      # want: 0 FAIL. Two WARNs are normal *here*
```

The two are an empty `doc/identifiers.tsv`, which you fill in next, and a work
area that no run has created yet — `archive/` on Bianca, and `wharf, archive` in
one line on the workstation, which has neither.

**A third WARN before this point is also normal, and it is the commonest thing to
be confused by.** Run `preflight` any earlier — on a fresh clone, or before the
`write` above — and you get `WARN baseline manifest  doc/FILE_MANIFEST.tsv absent`
as well, for `22 pass, 3 warn`. It is not a problem and it is worth doing: the
cheapest moment to find a wrong `sync.conf` is before you spend a transfer on it.
The warning disappears the moment epoch 1 exists on that host, which for the
workstation means the moment you copy the manifest across. So **three warnings
before the baseline, two after** — count them against where you are in this list,
not against a fixed number.

Read the **`wharf bianca:` line** at the top of that screen before going on. It
is the resolved absolute path, so on Bianca it must point *outside* your project
root. If it does not, `wharf_bianca` is still the built-in default and the
placer will halt on containment two steps from now.

### The cycle

```bash
# 1. workstation: write doc/identifiers.tsv  -- REAL TABS, LF line endings
#    Add ONE row under the header. Tabs, not spaces. DO NOT SKIP THIS -- see below
#    specimen_code<TAB>(^|[^A-Za-z0-9])IRIS-SPC-[0-9]{4}([^0-9]|$)<TAB>the scenario's synthetic specimen code

# 2. workstation: stage the analysis and send it in
cp scenario/iris/cycle1/*.R analysis/
Rscript src/pack_transfer.R              # dry run: expect PAYLOAD (3 file(s))
Rscript src/pack_transfer.R --pack       # -> wharf/to_bianca/<bundle-id>

# 3. carry to Bianca's wharf -- BINARY MODE, upload the DIRECTORY

# 4. Bianca: place it. Run from the project root; the script lives in the bundle
bash <wharf>/to_bianca/<bundle-id>/move.sh           # dry run: new 2 update 1
bash <wharf>/to_bianca/<bundle-id>/move.sh --apply   # -> baseline epoch 2
Rscript src/sync_check.R verify
# the workstation now needs epoch 2: step 6's review bundle carries it home (D26).
#   Nothing to send? postrun --pack still packs a baseline-only bundle (D27)

# 5. Bianca: run the analysis
module load R_packages/4.3.1
Rscript analysis/00_make_specimens.R
Rscript analysis/01_plsda_mixomics.R     # writes 8 files to results/

# 6. Bianca: the outbound gate. PREDICT the verdicts before you run it
Rscript src/postrun.R
```

This is the exercise. Eight files, and the three numbers should match **exactly**:

```
  include 2   withheld 4   withheld-unnameable 2   gone 0
```

> **If you get `include 4   withheld 3   withheld-unnameable 1`, you skipped
> step 1.** Measured on a real run, 2026-09-07 — this is not a hypothetical.
> Six of the eight verdicts are still right, because the denylist, M2-in-the-name
> and M2-in-contents gates need no configuration. The two that flip are the only
> two that depend on M1, and they flip to `INCLUDE`:
>
> - `results/qc_outlier_IRIS-SPC-0042.png` — a specimen code **in a filename**,
>   cleared to leave Bianca. Not its contents: its *name*, which then travels in
>   the wharf listing, in `REVIEW.md` and in the bundle.
> - `results/plsda_scores_per_specimen.tsv` — specimen codes in the contents,
>   under a clean name.
>
> `postrun` tells you, in its own second line: `doc/identifiers.tsv is present but
> empty: this project declares it has no identifier shapes`. An empty file is a
> legitimate declaration — "this project has no ID shapes" — so nothing errors.
> That is the whole reason the file ships empty and warns on every run instead of
> arriving pre-filled with another study's shapes: **a borrowed shape reassures
> and catches nothing, and this is what "catches nothing" looks like.**
>
> The row lives on the **workstation** and travels in, because `doc/` is a push
> dir. Writing it directly on Bianca is the DRIFT trap step 7 is built to teach.

Resolve each finding, then re-run the dry run until it is clean. Four of them move
into a sensitive tree that **does not exist yet** — nothing before this point
creates it, so make it first, on Bianca:

```bash
mkdir -p results_sensitive
```

| file | why | do this |
|---|---|---|
| `plsda_fit.rds` | denylisted extension | `mv` to `results_sensitive/` |
| `plsda_scores_per_specimen.tsv` | specimen codes **inside** it | `mv` to `results_sensitive/` |
| `qc_outlier_IRIS-SPC-0042.png` | specimen code in the **name** | `mv` to `results_sensitive/` |
| `site_C_n3_summary.tsv` | `_n3_` in the **name** | `mv` to `results_sensitive/` |
| `model_summary.txt` | the string `n=3` inside | edit: `n=3` → `n<5` |
| `tuning_note.txt` | the string `n=2` inside | **false positive** — add a reviewed row to `doc/sensitivity_overrides.tsv` |

```bash
Rscript src/postrun.R                    # again -- now: include 5  withheld 0
Rscript src/postrun.R --pack             # -> <wharf>/from_bianca/<bundle-id>
# READ the bundle's REVIEW.md before it goes anywhere

# 7. carry home -- binary mode again, other direction

# 8. workstation: verify and place it
Rscript src/stage_review.R               # dry run: what differs, what is absent
Rscript src/stage_review.R --apply       # archives it AND places it
```

That closes the exchange. Both hosts hold the same content; the baseline advances
on the next one.

**The half you will be tempted to skip.** Every `mv` and the reword above are
hotfixes to files the script **recreates byte-identically on its next run**. Fix
the producer — `analysis/01_plsda_mixomics.R` — or you will do those same five
things at every future exchange for ever. `tuning_note.txt` is the only row where
there is nothing to fix, and it is also the only remedy that persists.

---

# 3. The full walkthrough

## Before you start

### What this protects against, and what it does not

**This tool protects against mistakes. It does not protect against a determined
insider, and it is not a security boundary.**

That is a design decision, not a limitation nobody got round to fixing. The
threat model is a *trusted but fallible sender*: everyone with access to the
project is trustworthy, and what actually goes wrong is a slip — a per-specimen
table written to the wrong directory, a subgroup size left in a filename, a
figure that turns out to have one point per person. Anyone with a shell on Bianca
can defeat every gate in this repository in about four seconds, and that is
**accepted**, not overlooked.

So the honest sentence about any file that leaves through this tool is:

> It has been **screened**, not cleared. A human reading `REVIEW.md` is the
> release decision.

Do not let anyone leave this session with a stronger belief than that. If someone
says "the tool checked it, so it's fine", the tool has made them worse off. The
full statement is in `doc/THREAT_MODEL.md` and the reasoning is D2 in
`doc/DECISIONS.md`.

Everything else in this tutorial follows from that one sentence, including the
parts where the right answer is "no automated rule can decide this; you have to".

### What you need

| | |
|---|---|
| a Bianca project | your own allocation. You need SSH and your own wharf |
| a workstation | Windows, macOS or Linux — all three are supported |
| R | ≥ 3.6.0, **base only**, on both hosts. Bianca's default R is 3.6.0 and the transfer tooling runs on it with no `module load` |
| bash | ≥ 4.2. On Windows, Git Bash is what most people already have |
| an SFTP client | WinSCP, Cyberduck, FileZilla, `sftp` — whatever you use for Bianca |
| `mixOmics` and `MUVR2` | **on Bianca only**, and **only for the analysis scripts**. `module load R_packages/4.3.1` provides both |

**The transfer tooling itself needs no packages at all**, and that is worth
saying out loud because it is easy to conclude the opposite from this scenario.
The gates, the packer, the placer and the manifest machinery are base R 3.6 and
bash 4.2. `module load` is an *analysis* dependency here, nothing more. If you
carry away "the protocol needs a module load", you will lose a day in a project
where that is false.

### Placeholders used in this document

Substitute your own throughout. Nothing in this document names a real allocation.

| placeholder | what to put there |
|---|---|
| `<uppmax-user>` | your plain **UPPMAX** username — the one you `ssh` with, **not** `<user>-<project>`. UPPMAX owns this identifier, not SUPR |
| `<naiss-project>` | your allocation, e.g. `naiss20XX-N-NNNN` |
| `<workdir>` | the directory you work in under `/proj/<naiss-project>/` |
| `<wharf>` | `/proj/nobackup/<naiss-project>/wharf/<uppmax-user>/<uppmax-user>-<naiss-project>` |
| `<bundle-id>` | the 12-hex id the tool prints. It changes every run |

Console output quoted below is real, captured from one rehearsal of this whole
arc on two synthetic project trees. **Hashes, bundle ids, epoch numbers, file
counts and elapsed times will differ on your host** — they depend on what else is
in your tree and on how fast it is — and nothing in this tutorial depends on
matching them. In particular MUVR2's own `Elapsed time` line at step 10 is a wall
clock: a run measured at 0.31 minutes on one laptop and 0.14 on another, both
correct. The *verdicts*, the *rules* and the three numbers at step 5 should match
exactly; if they do not, that is worth stopping on.

**The refusal blocks are quoted unwrapped, because that is how they print.** An
R `Error in …` message comes out as one very long line, followed by `Calls:` and
`Execution halted`. Those two trailing lines are kept here so you can match what
you see character for character; the long lines will scroll sideways rather than
wrap. A tidied-up quotation would be easier to read and would make you doubt
your own run.

Where output is elided it is marked `…`. Nothing here is invented.

### How to read a refusal

Every refusal in this tool says what it refused and why, and most of them tell
you the remedy. Several of them are **part of the exercise** — the tool is
supposed to stop you there. So:

- **Read the message before you react.** They are long on purpose.
- A refusal that says `HALT`, or an `Error: refusing to …`, is the tool working.
- Something exiting **silently** is the one thing that is a bug. If that happens,
  say so — it is a known class of failure on Lustre and it is worth catching.

---

## The shape of the exercise, on one screen

### Three trees on Bianca

| tree | what lives there | tracked? | can it travel? |
|---|---|---|---|
| `data_raw/` | source data as it arrives. Never derived, never edited | no | **never** — outside the tracked tree |
| `results_sensitive/` | individual-level derived output: per-specimen tables, model fits, and any breakdown stratified below `small_cell` | no | **never** |
| `results/` | output *intended* to be shareable, and therefore **gated** | **yes** | only through the outbound gate |

The two untracked trees are `sensitive_dir`s: the baseline never covers them,
no bundle can carry them, no manifest can name them, and both are in
`.gitignore`. That is what makes them the right home for anything individual-level.

They also decide this host's **role**. Whichever host has a non-empty sensitive
tree is the one that authors the baseline and packs outbound bundles. On Bianca,
writing `data_raw/specimens.tsv` is what confers that role — nothing else in
cycle 1 does.

### Two legs, and they are not symmetric

```
  workstation                    wharf (SFTP)                    Bianca
  ───────────                    ────────────                    ──────
  pack_transfer.R  ── bundle ──▶  to_bianca/  ── by hand ──▶  move.sh   (place)
  stage_review.R   ◀── bundle ──  from_bianca/ ◀── by hand ──  postrun.R (gate)
```

Code and docs go **in**. That is not a disclosure, so the inbound leg checks
names and file types and little else. Results come **out**, and *that* leg runs
the gate. This asymmetry is the whole design.

### Two cycles

**Cycle 1** — a naive `mixOmics::plsda` fit. Every gate fires; you resolve each
one, twice (see the gate map). **Cycle 2** — a repeated double cross-validated
`MUVR2` fit, sent as a genuinely new script, against an advanced baseline. It
shows you the things a first-ever exchange cannot: `ALREADY`, and a **stale
override**.

### A note on `scenario/`

This directory is a top-level directory **outside `track_dirs`**. It is in git;
it is invisible to the protocol. It is never hashed, never baselined, never
bundled and never reported as untracked. Verified, not assumed: `list_tracked()`
walks `track_dirs` only. So the scripts here are a library you copy *from*, and
copying them into `analysis/` is your first act.

---

## The gate map — read this before you run anything

This is the single most useful page of the scenario. Read it now, predict what
the dry run will say, and then check yourself against it.

Read it as two halves. The left half is what the tool tells you. The right half
is what you do about it, and it has **two** columns because almost every finding
needs both.

| artifact | what fires | verdict | ① do this now, on Bianca | ② and fix the producer, once |
|---|---|---|---|---|
| `results/plsda_fit.rds` | **denylist** — `.rds` inside a tracked dir | `WITHHELD` | `mv` it to `results_sensitive/` | `saveRDS(fit, "results_sensitive/plsda_fit.rds")` |
| `results/qc_outlier_IRIS-SPC-0042.png` | **M1** on the *name* — a specimen code | withheld, **and not named** | `mv` it to `results_sensitive/` | write per-specimen figures to `results_sensitive/` |
| `results/plsda_scores_per_specimen.tsv` | **content:M1** — specimen codes inside a clean-named file | `WITHHELD` | `mv` it to `results_sensitive/` | write per-specimen scores to `results_sensitive/` |
| `results/site_C_n3_summary.tsv` | **M2** on the *name* — `_n3_` | withheld, **and not named** | **no one-line fix.** Read *The per-site summary* before touching it | write the per-site table to `results_sensitive/`; `results/` gets overall performance only |
| `results/model_summary.txt` | **content:M2** — the string `n=3` | `WITHHELD` | edit the line: `n=3` → `n<5` | render any count below `small_cell` as `n<5`, never the number |
| `results/tuning_note.txt` | **content:M2** — the string `n=2` | `WITHHELD` | add a reviewed row to `doc/sensitivity_overrides.tsv` | **nothing** — the output was already right |
| `results/plsda_scores.png` | nothing — but **unscannable** | `INCLUDE` | **open it and look**, before the bundle leaves | nothing |
| `results/vip_table.tsv` | nothing | `INCLUDE` | nothing | nothing |

### Column ② is the half that gets forgotten

And forgetting it is not a small cost. The four `mv`s and the reword are hotfixes
to files **the script will recreate byte-identically on its next run**. Do only
column ①, and you do those same five things again at every future exchange, for
ever, having gained nothing.

`tuning_note.txt` is the only row where ② is genuinely empty, and it is also the
only remedy that *persists*: its output was correct and the **gate** was the
thing that needed correcting, so the reviewed override stands until the bytes
change. Every other row needs the script fixed.

Column ① says "on Bianca" because that is where the files are. Column ② has a
**choice of host**, and it is the one thing in this table you can get wrong in a
way the tool will punish. See *Step 7*.

### Only four kinds of answer

Eight rows, four kinds — which is what makes "what does the gate want from me"
answerable in general rather than file by file.

| kind | rows | the answer |
|---|---|---|
| **wrong tree** | the fit, the per-specimen scores, the per-specimen figure | it belongs in `results_sensitive/` |
| **wrong output** | the per-site summary | a disclosure-control decision, not a file fix |
| **wrong wording** | `model_summary.txt` | the file is right, the sentence is not |
| **right all along** | `tuning_note.txt` | the gate was wrong; record why |

### "Withheld, and deliberately not named"

Two verdicts look similar on screen and differ in one important way: **what the
outgoing paperwork is allowed to say.**

A plain **`WITHHELD`** file is *listed*. Its path goes into the bundle's
`WITHHELD.tsv` and into `REVIEW.md` with the reason, because the path itself is
clean — only its contents, or its file type, were the problem.

A **`WITHHELD-UNNAMEABLE`** file is **counted, and never named**. Its *path*
failed the name gate, so writing that path into anything that crosses would be
exactly the disclosure the gate exists to prevent. A name discloses through a
manifest, a transfer journal, a wharf listing, and even through the explanation
of why a file was held. So the bundle carries `n_withheld_unnameable = 2` and no
paths, `REVIEW.md` says it cannot list them, and the names are printed **on the
Bianca console and nowhere else**.

`WITHHELD-UNNAMEABLE` is jargon. The verdict string is what you will see on
screen, which is why it is explained here; in prose, say **"withheld, and
deliberately not named"**.

One consequence surprises people: this applies to the sub-5 count in a filename
exactly as it applies to the identifier. `site_C_n3_summary.tsv` is not named in
the bundle either.

### Predict the three numbers

Before you run anything, from the table above, write down:

- how many files are **withheld and not named** → ______
- how many are **withheld and named** → ______
- how many **travel** → ______

Then check at step 5. Getting this right before you run it is the point of the
whole page; getting it wrong and finding out why is nearly as good.

---

# Cycle 1

## Step 0 — get the tooling onto both hosts, and author the first baseline

*(Skip the install part if the tooling is already in place on both hosts. Do not
skip the baseline part — nothing else works without it.)*

### On your workstation

Clone this repository, or copy `src/`, `sync.conf` and `doc/` into your project
root. See *Using this for real work* at the end before you do this for a real
project — a clone is fine for the rehearsal and is **not** the answer afterwards.

Your project root is the directory holding `analysis/ src/ doc/ results/`. Every
command below is run **from the project root**.

**If you cloned, two of those four are missing and you must create them:**

```bash
mkdir -p analysis results
```

Git stores no empty directories, and this repository tracks no file under either
— `analysis/` is where *your* scripts go, and `results/` is Bianca-owned and
`.gitignore`d. So a fresh clone has `doc/ src/ scenario/` and nothing else. Skip
this and step 1 reports `analysis, results absent (normal if the other host owns
them)`, which here is not normal and not another host's business, and step 3's
`cp … analysis/` fails outright. The copy route above starts from a project root
that already has all four, which is why it needs no `mkdir`.

### On Bianca

There is no installer yet (`install.sh` is on the queue and is not built). By
hand:

```bash
ssh <uppmax-user>@bianca.uppmax.uu.se     # plain UPPMAX username, not <user>-<project>
```

You choose the project at the third prompt and re-enter the password at the
fourth. On Windows, do **not** put `ControlMaster` in your SSH config —
OpenSSH 9.5 fails with `getsockname failed: Not a socket`.

Upload the tooling through your wharf, then, from
`/proj/<naiss-project>/<workdir>/`:

```bash
mkdir -p analysis src doc results
cp <wharf>/src/*   src/
cp <wharf>/doc/*   doc/
cp <wharf>/sync.conf .
rm -r <wharf>/src <wharf>/doc <wharf>/sync.conf   # see below -- not optional
```

**`cp`, never `mv`.** The wharf is on a different filesystem from the project
root, so moving a directory fails with `Directory not empty` and no flag fixes
it. Everyone hits this once.

**Then clear what you uploaded.** Because it is `cp`, the tooling is still sitting
at the wharf root — and the wharf root is allowed to hold nothing but a bundle
directory. Leave it and the next two steps both stop:

- `preflight.R` FAILs on `bundles in flight` with `loose file(s) at the wharf
  root (always a stray): doc, src, sync.conf`. The label mentions bundles and you
  have none, which makes it a confusing first FAIL to meet.
- `move.sh` HALTs at step 3 on `sync.conf` — before it prints a plan, so you see
  no dry run at all.

The two checks do not agree on what counts, which is why the `rm` names all three:
preflight lists directories as well as files, `move.sh` only regular files. Clear
`sync.conf` alone and step 3 proceeds while step 1 stays red.

### Fill in the `_bianca` labels in the shared `sync.conf`

`sync.conf` is **one file, byte-identical on both hosts** — it is never a pair,
and it never travels in a bundle. Six lines matter here, and they fall into two
groups, which is what the blank line in the block below marks. **The first two
are your identity and are the same on both hosts**, because every UPPMAX path
below is built from them by `{name}` substitution. The rest are per host:

```
uppmax_user   = <uppmax-user>
naiss_project = <naiss-project>

wd_bianca     = <this host's own working directory>
wharf_bianca  = /proj/nobackup/{naiss_project}/wharf/{uppmax_user}/{uppmax_user}-{naiss_project}
sensitive_dir = data_raw results_sensitive
gate_mode     = review
```

(the workstation's twin of `wd_bianca` is `wd_local`, set to *its* directory
name, for the same reason.)

`wd_bianca` sits in the second group and it is the one people mis-group, this
document included until 2026-09-07. Nothing substitutes it — `{wd_bianca}`
appears in no path anywhere — so it is a **pure label, and its only job is to be
compared against the directory you are standing in** on Bianca. That makes it a
wrong-folder tripwire: `preflight.R` WARNs when the two disagree, which is how
you find out you are running the tool from the wrong analysis folder before it
writes anything. Set it to *Bianca's* directory name. Copy one host's value to
the other and you have thrown the tripwire away and bought a permanent WARN —
at the one step that teaches you to count warnings. Until you know Bianca's
folder name, the line may stand empty: the four identity labels are the only
keys an empty value is allowed on, and an empty label simply means the check
cannot run on that host.

`gate_mode` is in the second group because it *may* differ, not because it must:
`review` is the right setting on both hosts for this walkthrough.

Write `wharf_bianca` with the `{name}` placeholders, not spelled out. It is the
one path on UPPMAX that encodes both identity facts, and hand-spelling it is how
a bundle ends up in someone else's wharf. `preflight.R` prints it back fully
resolved — placeholders substituted, relative paths joined to the root — on its
`wharf bianca:` line. Check it there before you rely on it.

`sensitive_dir` is a **list**. Naming both trees is what makes writing
`data_raw/specimens.tsv` confer the baseline-author role later.

The first group — `uppmax_user` / `naiss_project` — is on the **workstation too**,
with the same values, even though the workstation has no `/proj`. That is what
makes those two a shared identity rather than a Bianca setting: `wharf_bianca`
substitutes them on both hosts. `wd_local` sits on the workstation with *that*
host's directory name, for the reason given above — it is a label checked against
where you are standing, so a shared value would silence it.

> **Change these on the shared file before you do anything else** — the first
> two to your values, `wd_local` and `wd_bianca` to each host's own directory
> name — then carry the finished file to Bianca with the rest of the tree, so
> the two hosts hold the same bytes. The `sync.conf` that ships in this
> repository carries the values of the project it was built in. Leave them and
> `wharf_bianca` expands to **somebody else's wharf path** — which is not a path
> you have, so it fails, but it fails one step later than it should.
> `Rscript src/preflight.R` prints the resolved value on its `wharf bianca:`
> line. Read that line.

> **Upgrading a project that still runs the old per-host layout?** The cutover
> is one exchange, and the file never travels inside a bundle: carry the shared
> `sync.conf` to Bianca alongside the bundle and put it in the project root as
> **`sync.conf.new`** — a file left loose at the wharf root makes `move.sh`
> HALT, and the exchange must be placed under the old file, by the old parser.
> Both the dry run and `--apply` of that exchange therefore need
> `--accept-new-placer`, and both print the `sync.conf differs from the
> sender's` drift WARN — expected here, and again on the first review-back leg,
> which may have been packed before the packer learned to record the hash.
> After the exchange, swap the file in — guarded, so a stray run can never
> leave the host with no `sync.conf`, which every tool would silently read as
> "use the built-in defaults":
>
> ```bash
> [ -f sync.conf.new ] && mv sync.conf sync.conf.old && mv sync.conf.new sync.conf
> ```
>
> If a tool instead halts with an `unknown setting` naming one of the new keys
> **before** `--apply` — the old parser meeting the new file — do not carry on;
> it has placed nothing, and the swap-back is the same two moves in reverse:
>
> ```bash
> [ -f sync.conf.old ] && mv sync.conf sync.conf.new && mv sync.conf.old sync.conf
> ```
>
> Keep `sync.conf.old` until the next preflight shows 0 FAIL.

### Author epoch 1, on Bianca

The baseline manifest is what both hosts compare against, and until it exists
**both legs refuse**:

```
$ Rscript src/postrun.R
HALT: no baseline at doc/FILE_MANIFEST.tsv -- there is nothing to diff against.
Nothing was packed.

$ Rscript src/pack_transfer.R
HALT: no baseline at doc/FILE_MANIFEST.tsv -- nothing to diff against. Bring Bianca's manifest here first.
Nothing was packed.
```

Bianca authors it. On a brand-new project you will meet two refusals first, and
both are the tool being careful rather than obstructive.

```
$ Rscript src/sync_check.R write
Error in .assert_baseline_author(bootstrap) : 
  refusing to write a baseline on this host: data_raw/ is absent, results_sensitive/ is absent, so this is not the host that owns the sensitive tree (spec sec 2: Bianca authors the baseline, local verifies against it). Two hosts writing produces two different manifests both claiming the same epoch, and every later exchange compares against a fiction. Run `verify` here instead. If this really is a first baseline on a new sensitive host, say so explicitly: --bootstrap
Calls: .sc_cli -> sc_write -> .assert_baseline_author
Execution halted
```

Correct: nothing has been written to a sensitive tree yet, so nothing has made
this host the owner. This is the one place with an escape, and it is deliberately
a word you have to type:

```
$ Rscript src/sync_check.R write --bootstrap
Error in sc_write(allow_empty = allow_empty, repair = "--repair" %in%  : 
  refusing to write doc/FILE_MANIFEST.tsv: this is the first baseline, so there is no history to compare against, and an empty tracked dir could equally be a subtree nothing has been written to yet or one that failed to mount: analysis, results. If they really are empty, say so once: --allow-empty=analysis,results
Calls: .sc_cli -> sc_write
Execution halted
```

**This is the refusal about an empty `results/`, and it is the one people get
stuck on.** Nothing has been written to `results/` yet — the analysis does not
run until step 4 — so on a first baseline the tool cannot tell an empty tracked
directory apart from one whose mount failed, and it will not guess. It is also
where `--allow-empty` is discoverable at all: `Rscript src/sync_check.R` with no
argument silently runs `verify` and prints no usage text, so this message is how
you learn the flag exists.

Say so once — **using the list the message itself names**, which will not be
`analysis,results` on every tree. If you have already put something in
`analysis/`, the message asks for `--allow-empty=results` instead, and that is
the string to type. Copy the list out of your own refusal rather than out of this
page:

```
$ Rscript src/sync_check.R write --bootstrap --allow-empty=analysis,results
Wrote doc/FILE_MANIFEST.tsv: 17 files (analysis 0, src 13, doc 4, results 0), epoch 1, content_hash sha256:5fc94796ac1e16308bb02f13cd17d248ce1b3421ee85ddf3dd912bd582b48123
```

**Then carry `doc/FILE_MANIFEST.tsv` down to the workstation**, into `doc/`.
Both hosts now hold epoch 1 and agree what "unchanged" means.

> **`--bootstrap` and `--allow-empty` are first-baseline-only.** You should never
> need either again. If you find yourself typing `--bootstrap` a second time,
> stop and work out why the host role changed.

## Step 1 — `preflight.R`, on both hosts

The first thing anyone should run on any host. It answers "why doesn't it work"
in one screen instead of forty minutes of reading `HALT` messages.

```bash
Rscript src/preflight.R
```

Real output, from the workstation (elided where it names local paths):

```
preflight -- transfer protocol readiness
  project: BiancaTransfer   config: sync.conf
  wharf:   <project root>/wharf
  host:    Windows x86-64   R 4.6.1
  R version 4.6.1 (2026-06-24 ucrt)  |  x86_64-w64-mingw32  |  <project root>

environment
  PASS  config                             4 tracked dir(s), gate_mode = review, from sync.conf
  PASS  work directory                     BiancaTransfer  (matches wd_name)
  PASS  project root                       analysis src doc results present
  PASS  tooling                            12 files present in src/
  PASS  bash                               bash 5.3  C:\PROGRA~1\Git\usr\bin\bash.exe
…
content identity  (R <-> bash; the protocol rests on these agreeing)
  PASS  content identity (R == bash)       agree on 6 byte patterns, incl. a bare CR, a missing final newline and an empty file
…
baseline and tracked tree
  PASS  baseline manifest                  epoch 1  sha256:5fc94796...  (17 rows)
  PASS  tracked tree scan                  17 files (analysis 0, src 13, doc 4, results 0)
…
host role and workspace
  PASS  host role                          consumer (data_raw/ is absent): packs pushes, stages reviews, verifies
  PASS  sensitive trees                    data_raw
  WARN  identifier shapes (M1)             doc/identifiers.tsv is present but empty: this project declares it has no identifier shapes. M2 and the content scan still apply.
  WARN  writable work areas                wharf, archive absent -- the parent is writable, so they will be created on first use. Check that is the path you meant.
…
23 pass, 2 warn, 0 FAIL
Ready. The warnings are usually legitimate (a subtree this host does not own).
```

Those are the two warnings you should have at this point: an empty
`doc/identifiers.tsv`, which step 2 fixes, and work areas that no run has created
yet — `wharf, archive` together on one line here, because this host has neither;
on Bianca, where you configured a real wharf, that line names `archive` alone. **If you run `preflight` before step 0 you get `22 pass, 3 warn`
instead** — the third is `WARN baseline manifest  doc/FILE_MANIFEST.tsv absent
-- bootstrap on Bianca and bring it here`, and it goes away the moment epoch 1
exists.

**Write down both `wharf` lines.** They are the third and fourth lines of the
screen, above every check, and each is the resolved absolute directory that
host will read bundles from and write them to. Not the string in `sync.conf` —
what that string resolves to, by the same rule the placer applies, so the two
cannot disagree. `wharf local:` is the one this host uses; `wharf bianca:` is
the one Bianca's placer will use, and on the workstation it names a path that
exists on no host you are standing on — which is fine, and which preflight
says, on the line itself, is checked on the host that uses it.

On the workstation, `wharf local:` sits inside the project root, and that is
correct. **On Bianca, `wharf bianca:` must not.** Bianca's wharf is a mounted
directory on a different filesystem, and your project root does not contain it.
If Bianca's `wharf bianca:` line shows a path under your project, `wharf_bianca`
in `sync.conf` is still the built-in default — and everything looks fine until
step 3, where the placer refuses the bundle on the containment rule and hands
you a `HALT` naming two paths that look like the same directory and are not.
One line in `sync.conf` to fix it here; a lost run to find it there. Step 0
sets it, this line is where you check it took.

So Bianca's `wharf bianca:` line points outside the project root. Two check
lines also read differently there, because its `sensitive_dir` names both trees:

```
  PASS  host role                          consumer (data_raw/ is absent, results_sensitive/ is absent): packs pushes, stages reviews, verifies
  PASS  sensitive trees                    data_raw results_sensitive
```

**Read three lines in particular.**

- **host role.** **Both hosts say `consumer` here, Bianca included, and that is
  correct.** The role is not configured; it is earned by *holding* a non-empty
  sensitive tree, and on Bianca nothing has generated one yet — which is exactly
  what its own line says: `data_raw/ is absent`. It flips at **step 4**, in the
  output of the script that writes the specimens, and the tutorial points at the
  line as it happens. `SENSITIVE-TREE OWNER` is what Bianca should say from step 4
  onward, not here.

  What *would* be wrong at this point is your **workstation** claiming to own a
  sensitive tree. That means a `data_raw/` is lying around with something in it —
  a real trap, because `data_raw` is a generic name and the contents may be
  nothing to do with this project.
- **content identity (R == bash).** Content identity is implemented twice, in R
  and in bash, because the placer must not depend on the R files it is in the
  middle of replacing. Every guarantee rests on those two agreeing. Nothing else
  would notice if they drifted.
- **identifier shapes (M1).** It warns because the file ships empty. That is the
  next step.

`WARN` for an absent baseline or an absent `wharf/` on a fresh host is normal.
`FAIL` is not — fix it before going on.

## Step 2 — write `doc/identifiers.tsv` by hand

**This is the one setup step nobody can do on your behalf**, and it is the
exercise rather than a chore standing in front of it.

`doc/identifiers.tsv` ships **empty**, in this repository and in every copy of
it. It is empty on purpose: an identifier shape is a fact about a particular
study's ID scheme, and a shape copied from another study is a rule that *looks*
configured and catches nothing. That is strictly worse than an empty file,
because the empty file warns on every run and the borrowed one reassures.

The scenario's synthetic data mints exactly one ID format: the literal
`IRIS-SPC-` followed by a zero-padded four-digit serial. On the **workstation**
(`doc/` is authored locally and travels in), add one row below the header. The
separators are **tabs**:

```
name<TAB>pattern<TAB>note
specimen_code<TAB>(^|[^A-Za-z0-9])IRIS-SPC-[0-9]{4}([^0-9]|$)<TAB>the scenario's synthetic specimen code
```

Then check yourself against `scenario/iris/reference/identifiers.tsv`. **Check
against it; do not copy from it** — and read its header, which records why one
shape is enough here and what this one deliberately does not catch.

> ### This step is in the wrong place, and it is worth knowing why
>
> Raised by the first person to walk this through on real Bianca, and correct:
> **you cannot know your identifier shapes before you have looked at your data,
> and your data is on Bianca.** Here it works only because the scenario mints its
> own shape and this page hands it to you. In a real project you would learn the
> format by opening `data_raw/` on Bianca — which is step 4, two steps after this
> one.
>
> The real sequence is: **look at the data on Bianca → write the shape on the
> workstation → push it in.** You learn it there and author it here, because
> `doc/` is a push directory and editing the same tracked file on both hosts is
> the trap step 7 is about. The only hard constraint is that `postrun.R` refuses
> to run without the file, so it must exist before the first outbound leg — not
> before the first inbound one.
>
> The tutorial keeps the step here for now because the arc has to send *something*
> in before there is anything to look at, and identifiers riding along in that
> first push is what makes the payload three files rather than two. **The next
> version of this scenario will reorder it.** Until then: on your own project,
> write the file after step 4, not before step 3.
>
> Two mechanical traps, both of which cost the first walkthrough real time:
> **real tabs, not spaces** — VS Code will insert spaces when you press Tab, and
> the parser then says `row 2 needs a name and a pattern`; and **LF line endings**
> — every Windows editor defaults to CRLF, `pack_transfer.R` refuses a text
> payload containing CR bytes, and the remedy it suggests (`git add
> --renormalize`) is unavailable if you are not in a git checkout. In RStudio:
> *Tools → Global Options → Code → Saving → Line ending conversion → Posix (LF)*.
> Check your work with `cat -A doc/identifiers.tsv` — fields separated by `^I`,
> lines ending `$` and never `^M$`.

**Why the anchors, and not `\b`.** `_` is a word character, so `\b` never finds a
boundary inside `_IRIS-SPC-0042`. That was a real defect, caught in test. The
house convention is `(^|[^A-Za-z0-9])` at the front and `([^0-9]|$)` at the back,
and it buys a clean false-positive record.

**What this shape does not catch** — stated so nobody later "fixes" it:

| written as | fires? |
|---|---|
| `qc_outlier_IRIS-SPC-0042.png` | **yes** |
| `IRIS-SPC-0042/fig.png` (a *directory* component) | **yes** — every path component is gated |
| `IRIS-SPC-00421` (a fifth digit glued on) | no — `{4}` is fixed width |
| `xIRIS-SPC-0042` (a letter glued on the front) | no — the leading anchor refuses it |
| `iris-spc-0042` | no — the match is **case-sensitive** |

Those are the price of the anchoring convention. They are also why the name gate
is one gate of several and not a boundary.

A shape is an **unconditional** hold: no threshold, no `--force`. It can only be
released by a reviewed, hash-pinned row in `doc/sensitivity_overrides.tsv`.

## Step 3 — send cycle 1 in: the inbound leg

On the workstation, copy the cycle-1 scripts into `analysis/` — which *is* a push
directory, so your first act is to send your analysis to Bianca through the
normal leg. Copy **only `cycle1/`**. `cycle2/` is a separate directory precisely
so you cannot copy it by accident and lose the whole second half of the lesson.

```bash
cp scenario/iris/cycle1/*.R  analysis/
```

Dry run first. **The dry run is the default and it writes nothing** — that is
true of every tool in this repository.

```
$ Rscript src/pack_transfer.R
Baseline epoch 1  sha256:5fc94796ac1e16308bb02f13cd17d248ce1b3421ee85ddf3dd912bd582b48123
Push scope: analysis src doc   (results/ is Bianca-owned)

PAYLOAD (3 file(s))
   analysis/00_make_specimens.R                   text    committed    -> analysis__00_make_specimens.R
   analysis/01_plsda_mixomics.R                   text    committed    -> analysis__01_plsda_mixomics.R
   doc/identifiers.tsv                            text    committed    -> doc__identifiers.tsv

bundle_id 37bee796c37c   -> wharf/to_bianca/37bee796c37c

DRY RUN -- nothing written. Re-run with --pack.
```

Three files: the two scripts, and your identifier shape riding along in `doc/`.
`results/` is Bianca-owned and is never pushed.

```bash
Rscript src/pack_transfer.R --pack
```

### Carry it across — in BINARY mode

The tool tells you this, and it is the single most common way to waste twenty
minutes:

```
CARRY IT ACROSS -- transfer in BINARY mode.
  Content identity is the raw bytes. An SFTP/FTP client in text or ASCII mode
  rewrites line endings in flight, and every payload then fails its hash on
  arrival. In WinSCP that is Options > Preferences > Transfer > Binary.
  Upload the directory '37bee796c37c' itself, so the receiver ends up with
    <its wharf>/to_bianca/37bee796c37c/
  and nothing loose at its wharf root.
```

**Why it matters.** Content identity is sha256 of the *raw bytes*. A client in
text mode rewrites LF to CRLF (or back), the bytes change, and every payload
fails its hash on arrival. Nothing is corrupted and nothing is lost — the placer
refuses, loudly — but you will re-upload everything.

**In WinSCP, the transfer *presets* list is not a selector.** Reordering it
changes nothing. The setting is `Options > Preferences > Transfer > Binary`.

Upload the **directory**, not its contents.

### Place it, on Bianca

```bash
bash <wharf>/to_bianca/<bundle-id>/move.sh            # DRY RUN: validate and plan
```

```
move.sh -- inbound placer (spec sec 8/9)
  project root : <project root>
  bundle       : 37bee796c37c
  inbound dir  : wharf/to_bianca/37bee796c37c
  mode         : DRY RUN (nothing will be written)
  config       : <project root>/sync.conf   (push: analysis src doc)

BASELINE   epoch 1  sha256:5fc94796ac1e…
CANDIDATE  epoch 2  sha256:3ab4d2bb2567…   (installed only on full success)

PAYLOAD (3)
   NEW         analysis/00_make_specimens.R                   text   
   NEW         analysis/01_plsda_mixomics.R                   text   
   UPDATE      doc/identifiers.tsv                            text   

  new 2   update 1   already-placed 0   forced 0   drift 0
  delete 0   already-deleted 0   conflict 0
  space: need 67165247 bytes (incl. 64 MiB margin), have …;  quota: no quota tool on this host (neither lfs nor quota)

DRY RUN -- nothing was written.  Re-run with --apply.
```

> **That `inbound dir` line is from a two-host rehearsal run on one machine**,
> which is why it reads `wharf/to_bianca/…`, relative and inside the project
> root. **On Bianca it will not.** There it is an absolute path outside your
> root, matching the `wharf:` line step 1 told you to write down — and if it
> shows something under your project instead, this is the step where you find
> out, because the next thing `move.sh` does is refuse the bundle on
> containment. The capture is left as it came off the host rather than
> hand-corrected, which is the rule everywhere in this file.

`NEW`, `UPDATE`, `ALREADY` and `DRIFT` are decided by **content**, not by
timestamps and not by whoever spoke last. Read the plan, then:

```bash
bash <wharf>/to_bianca/<bundle-id>/move.sh --apply
```

```
=== ACT ===
durability: fsync mode = dir
   NEW     analysis/00_make_specimens.R
   NEW     analysis/01_plsda_mixomics.R
   UPDATE  doc/identifiers.tsv

SUCCESS
  placed          3
  deleted         0
  baseline        epoch 2  sha256:3ab4d2bb2567…   (doc/FILE_MANIFEST.tsv)
  previous kept   doc/manifest_archive/FILE_MANIFEST_epoch1.tsv
  journal+backups archive/transfer_log/<bundle-id>/
  wharf           bundle dir removed, and to_bianca/ with it -- it was the last
                  thing in there. Your next upload has to recreate it; most SFTP
                  clients will, some refuse to make a missing remote parent.

Next: Rscript src/sync_check.R verify      (full-tree audit against the new baseline)
      The workstation needs epoch 2 before its next push. A review bundle carries
      it home; if none is going anyway, run  Rscript src/postrun.R --pack  here, carry
      that bundle home and run  Rscript src/stage_review.R --apply  there (D27).
```

**Do both of the things it says.** Run `verify` now. The workstation must hold
epoch 2 before its next push, or that push refuses on `A0 STALE BASELINE`.

In this tutorial that happens by itself: step 7's review bundle comes back before
cycle 2's push, and every review bundle carries Bianca's baseline, which
`stage_review.R --apply` installs (D26). When nothing else is going home — say
you push code twice in a row — `postrun.R --pack` still builds a bundle that
carries only the baseline (D27). Carry it home like any other.
*Before 2026-11-18 this step said to copy `doc/FILE_MANIFEST.tsv` home by hand.
Don't: that copy is unchecked, and both routes above check it.*

**And clear the sender's own copy of the bundle.** The workstation still has
`wharf/to_bianca/<bundle-id>/`. Delete it once the placement succeeded, or the
next pack refuses:

```
HALT: 1 unprocessed bundle(s) already in wharf/to_bianca: <bundle-id>. Spec sec 4: send and
clear the oldest first -- one bundle in flight at a time.
Nothing was packed.
```

One bundle in flight at a time, in each direction. That is deliberate, and it is
why you never have to work out which of three bundles was applied.

## Step 4 — run the analysis, on Bianca

```bash
module load R_packages/4.3.1
Rscript analysis/00_make_specimens.R
Rscript analysis/01_plsda_mixomics.R
```

`00_` is **pre-analysis**: it stands in for the step where source data arrives.
It writes exactly one file and produces no result of any kind.

```
diagnostic  site x species: worst cell is 0.667 specimen(s) from proportional
diagnostic  noise x species: largest eta^2 over 96 columns is 0.0535; independent columns average 0.0134
diagnostic  wrote 150 rows, 100824 bytes to data_raw/specimens.tsv
This host now owns a non-empty sensitive tree, so it may author the baseline and pack a review bundle (D18).
```

That last line is the host role changing in front of you. Nothing was planted in
a directory to satisfy a check; the tree earned its contents.

### What is in `specimens.tsv`, and why it is not just iris

The table is **150 specimens × 100 predictors**: the four flower measurements,
and **96 columns of pure `N(0,1)` noise** named `noise_001` … `noise_096`, drawn
under a fixed seed. Those 96 columns are unrelated to species *by construction* —
the generator draws them from a distribution that knows nothing about the outcome
— and the `eta^2` line above is the run reporting how far the worst of them
strayed from independence on this seed.

**The noise is what makes cycle 2's lesson real, and you should know it was
engineered.** Measured on this exact file, with the settings the two shipped
scripts use:

| predictors | cycle 1, resubstitution | cycle 2, rdCV | gap |
|---|---|---|---|
| the 4 measurements alone | 0.8133 — 28 misclassified | 0.8000 — 30 misclassified | **1.3 points** |
| all 100 | 0.9333 — 10 misclassified | 0.8200 — 27 misclassified | **11.3 points** |

On the four measurements alone the whole scenario would rest on **28 versus 30
misclassified flowers**. Two flowers — and MUVR2's own three model sizes disagree
by one flower among themselves on that same run (30 / 30 / 29), while changing
the seed moves the rdCV estimate by two to three points. A 1.3-point gap sitting
inside that much run-to-run movement is not a demonstration of optimism; it is
noise being read as one. Add 96 columns that certainly contain nothing and the
in-sample fit improves by **twelve points** while the honest estimate does not,
which is the effect the scenario exists to show.

Two smaller things the noise buys, both visible later:

- **Cycle 2's variable selection has something to do.** On four predictors MUVR2
  retains 4 of 4, every time — a selection step that cannot select. On 100 it
  retains 9, 12 and 17 for its three model sizes, and **five of the nine are
  noise columns**. A procedure picking pure noise out of nothing, at this sample
  size, is a more useful thing to watch than a number.
- **Cycle 1's VIP table is mostly noise.** Sixteen of the twenty rows that travel
  are `noise_` columns, and eight of the 96 clear the conventional "VIP above 1"
  threshold in-sample. On this seed the four real measurements do still come out
  at ranks 1–4, so the honest claim is the milder one: an in-sample ranking puts
  pure noise directly behind the real predictors, at values nobody would dismiss
  on sight.

A participant who knows the gap was engineered should trust the demonstration
*more*, not less. Nothing was tuned to produce a flattering number: the seed is
fixed in the generator, the distance rule is pinned in the script, and the four
morphometric columns are the real ones.

```
PLS-DA fitted: 150 specimens, 100 predictors (4 measured, 96 noise), 2 components (max.dist)
resubstitution accuracy 0.933 -- IN-SAMPLE, not a performance estimate
   10 of 150 misclassified by the model that was fitted on them
   8 of the 96 noise columns score VIP above 1.0 -- there is nothing in them
smallest constructed stratum: site C, n=3
QC IRIS-SPC-0042 (virginica): largest within-species |z| = 0.54 over 4 measurements
wrote 8 file(s) to results/
How many will the outbound gate refuse? Predict it from the gate map before
you run Rscript src/postrun.R -- that prediction is the exercise.
```

`results_sensitive/` does not exist yet, and that is correct: nothing
individual-level has been derived *into it* yet. You create it at step 6, by
deciding what belongs there.

> **About that accuracy.** `0.933` is a **resubstitution** number: every specimen
> was used to fit the model that classifies it, and the centring and scaling saw
> every row too. It is optimistic by an unknown amount and must not be quoted as
> performance. The file that reports it says so about itself, because an
> unlabelled number in a tutorial gets copied. Cycle 2 replaces it with an honest
> estimate.
>
> **The class-assignment rule is pinned, and that is part of the number.**
> `mixOmics` offers three prediction distances and they disagree. On the four
> measurements alone, at two components, they span eleven points — `max.dist`
> 0.8133, `centroids.dist` 0.8600, `mahalanobis.dist` 0.9267 — so an unstated
> choice of display rule could account for most of any "optimism" you thought you
> had measured. The script pins `max.dist` and says so in `model_summary.txt`.
> Over all 100 predictors the three span 4.0 points rather than eleven, because
> the noise makes the in-sample fit so nearly separable that the rule stops
> mattering much; `max.dist` is the middle of the three there and the lowest on
> four predictors, and it is never the highest at any setting measured.
> **Cycle 2 cannot match it** — MUVR2 classifies with its own internal PLS-DA and
> exposes no distance argument at all — so the discipline available is not
> "pin one rule across both cycles" but "cycle 1 names its rule and does not pick
> the flattering one".
>
> Nothing in this scenario supports any claim about irises, sites, or anything
> else. The data is invented, and 96 of its 100 columns are literally random.

> **Do not run `sync_check.R write` here.** It is the natural reflex and it is
> the wrong move: the denylisted file and the two name-gate artifacts are still
> in `results/`, and writing the baseline would record their *names* — which
> travel, inside every review bundle, as `MANIFEST_BIANCA.tsv`. The tool refuses
> (since 2026-11-15, on the denylist first); see the box after step 6.

## Step 5 — the dry run: predict, then check

**Now** look at your three predicted numbers, and run:

```bash
Rscript src/postrun.R
```

Real output. Read it top to bottom — this is the screen the whole scenario is
built around.

```
   [console only] results/model_summary.txt: content:M2:small_count=3
   [console only] results/plsda_scores_per_specimen.tsv: content:M1:specimen_code=x150
   [console only] results/tuning_note.txt: content:M2:small_count=2
Baseline epoch 2  sha256:3ab4d2bb2567…
gate_mode = review   (detectors only; anything unflagged travels)
name gate: 1 identifier shape(s) from doc/identifiers.tsv
Review-back scope: the whole tracked tree

AHEAD OF BASELINE (8 file(s))
   WITHHELD             RESULT-NEW     results/model_summary.txt
   WITHHELD             RESULT-NEW     results/plsda_fit.rds
   INCLUDE              RESULT-NEW     results/plsda_scores.png
   WITHHELD             RESULT-NEW     results/plsda_scores_per_specimen.tsv
   WITHHELD-UNNAMEABLE  RESULT-NEW     results/qc_outlier_IRIS-SPC-0042.png
   WITHHELD-UNNAMEABLE  RESULT-NEW     results/site_C_n3_summary.tsv
   WITHHELD             RESULT-NEW     results/tuning_note.txt
   INCLUDE              RESULT-NEW     results/vip_table.tsv

WITHHELD -- these stay on Bianca:
   results/model_summary.txt
      the file's CONTENTS match content:M2:small_count (1 hit(s); the matched values are deliberately not quoted here -- they are the disclosure) -- its name is clean, which is exactly why the name gate did not catch it
   results/plsda_fit.rds
      denylisted extension (spec sec 3) -- a model fit or data artefact must not leave
   results/plsda_scores_per_specimen.tsv
      the file's CONTENTS match content:M1:specimen_code (1 hit(s); the matched values are deliberately not quoted here -- they are the disclosure) -- its name is clean, which is exactly why the name gate did not catch it
   results/tuning_note.txt
      the file's CONTENTS match content:M2:small_count (1 hit(s); the matched values are deliberately not quoted here -- they are the disclosure) -- its name is clean, which is exactly why the name gate did not catch it

CONTENTS NOT SCANNABLE (1):
   results/plsda_scores.png
   These cleared the name gate and the allowlist, but nothing has read what is
   INSIDE them -- they are binary, or too large. A figure can carry one point per
   subject with nothing in its name to say so. Look at these before sending the
   bundle on; they are the files the automatic gates cannot speak for.

2 file(s) withheld because their PATHS fail the sec 13 name gate.
Their names are printed here on Bianca and deliberately nowhere else:
   results/qc_outlier_IRIS-SPC-0042.png
   results/site_C_n3_summary.tsv

If a finding is a FALSE POSITIVE, that is a reviewed decision and it goes in
doc/sensitivity_overrides.tsv as a row -- never a flag. Paste the line, then replace every
<<...>>; a row that still carries one is refused rather than quietly applied.
The hash pins the decision to these bytes, so a regenerated file is re-reviewed.

results/model_summary.txt	sha256:9cc2096c402f1d383d18dcab813a235ca46b9ecf6ae679b6236dca3fe61776ec	content:M2:small_count	<<your name>>	2026-09-05	<<why these exact bytes are safe to release>>
results/plsda_scores_per_specimen.tsv	sha256:2322b695ed9b6d281668e4cefc31d52ae9d0cc097738e75b1b367f2dfe604067	content:M1:specimen_code	<<your name>>	2026-09-05	<<why these exact bytes are safe to release>>
results/qc_outlier_IRIS-SPC-0042.png	sha256:491c01a493921544aabf30232f5bf0b419dd922de06717a81f1f08449f79aed8	M1:specimen_code	<<your name>>	2026-09-05	<<why these exact bytes are safe to release>>
results/site_C_n3_summary.tsv	sha256:4ae433ae1f786975742f8b415556a9ce7c680a147746db46030ec91c83b1cfa1	M2:small_count	<<your name>>	2026-09-05	<<why these exact bytes are safe to release>>
results/tuning_note.txt	sha256:72f25ec8cd3c5bc4b4ad75f978bc017e7e676ed71bf32982a741c0e03afa0708	content:M2:small_count	<<your name>>	2026-09-05	<<why these exact bytes are safe to release>>

  include 2   withheld 4   withheld-unnameable 2   gone 0

bundle_id 06c2543cdd4f   -> wharf/from_bianca/06c2543cdd4f

DRY RUN -- nothing written. Re-run with --pack.
```

**Check your prediction against the footer:**

```
  include 2   withheld 4   withheld-unnameable 2   gone 0
```

**2 withheld and not named. 4 withheld and named. 2 travelling.**

> **`include 4   withheld 3   withheld-unnameable 1` means `doc/identifiers.tsv`
> is empty on this host** — step 2 was skipped, or the row never travelled.
> Measured on a real run, 2026-09-07. Six verdicts stay correct, because the
> denylist and both M2 gates need no configuration; the two that need M1 flip to
> `INCLUDE`, and one of them is `qc_outlier_IRIS-SPC-0042.png` — a specimen code
> in a *filename*, cleared to leave Bianca. `postrun`'s own second line says so:
> `present but empty: this project declares it has no identifier shapes`. Nothing
> errors, because that is a legitimate declaration. Fix it on the workstation and
> send it in; `doc/` is a push dir and editing it here is the step-7 trap.

### Five things worth noticing on that screen

1. **The `[console only]` lines are the disclosure.** For an M2 hit the matched
   token *is* the sub-5 count; for M1 it is derived from the identifier. So the
   full finding is printed on the Bianca console, and the bundle gets the rule
   name and a hit count. That distinction runs through the whole design.

2. **`plsda_scores_per_specimen.tsv` has a perfectly clean name**, and it is held
   anyway. A clean filename says nothing about what is inside a file. That is
   what the content gate exists for, and it is the one gate that catches this.

3. **The two `WITHHELD-UNNAMEABLE` files never had their contents read.** The
   gate stops at the name.

4. **`plsda_scores.png` travels, and it is the sharpest moment in the scenario.**
   `plotIndiv()` draws one point per specimen. Its name is clean. And **it is
   unscannable because of its file extension** — the tool decides scannability
   from the extension, and never reads the bytes. So: this is a figure carrying
   one point per specimen, admitted with nothing having read it. The tool says so
   plainly and asks you to look. **Open it.** That request is the gate here.

   **Read the message's "they are binary" literally, because it is not a
   detection claim.** `content_gate()` calls `hash_mode()`, which lowercases the
   last dot-segment of the filename and looks it up in one list — `r rmd md txt
   tsv csv json sh yml yaml`. Anything else is "binary" and is never opened.
   Measured against the real `content_gate()`, with the *same 43 bytes* —
   `specimen IRIS-SPC-0042 was an outlier, n=3` — written into each file, and
   with your step-2 identifier shape loaded:

   ```
   ascii_payload.txt    mode=text    scanned=TRUE  halt=TRUE  content:M1:specimen_code + content:M2:small_count
   ascii_payload.tsv    mode=text    scanned=TRUE  halt=TRUE  content:M1:specimen_code + content:M2:small_count
   ascii_payload.png    mode=binary  scanned=FALSE halt=FALSE binary -- contents cannot be scanned
   ascii_payload.xlsx   mode=binary  scanned=FALSE halt=FALSE binary -- contents cannot be scanned
   ascii_payload.pdf    mode=binary  scanned=FALSE halt=FALSE binary -- contents cannot be scanned
   ```

   A file of plain ASCII named `.png` is reported unscannable and passes the
   content gate untouched. **That is a sharper lesson than "figures cannot be
   read", not a weaker one**, and it is the whole of D2 in one line: the tool
   screens what it is configured to look at, and the extension is a claim the
   *author* made about the file, not something the tool verified. Rename a
   spreadsheet to `.txt` and it gets scanned; rename a table to `.png` and it
   does not. Nothing here is deceiving the gate — but nothing is checking it
   either, and "unscannable" means "not looked at", never "looked at and found
   clean".

5. **The tool prints a paste-ready override row for most held files.** Five rows
   here, not six: `plsda_fit.rds` gets none, because the denylist has no override
   to offer. Of the five it does print, **four are the wrong answer** — only
   `tuning_note.txt` is a genuine false positive. The rows are convenience, not
   advice.

> **`postrun` never advances the baseline.** Packing is not agreement. Read the
> classification, act on it, and re-run as often as you like — this leg writes
> nothing to the tracked tree.

## Step 6 — column ①: resolve each finding, on Bianca

Work down the gate map. Take the three easy ones first, then read the two long
sections before touching the rest.

### The three "wrong tree" rows

```bash
mkdir -p results_sensitive
mv results/plsda_fit.rds                   results_sensitive/
mv results/qc_outlier_IRIS-SPC-0042.png    results_sensitive/
mv results/plsda_scores_per_specimen.tsv   results_sensitive/
```

That `mkdir` is the moment `results_sensitive/` starts existing, and it exists
because you decided what belongs in it.

> **The denylist has no override — and that is not a dead end.** "No override"
> reads as "the fit is unusable", and that is a misreading worth heading off. The
> denylist applies **inside a tracked directory**. `results_sensitive/` is not
> one, so keeping the fit there is entirely legitimate and no gate ever sees it
> again. Two questions get conflated here:
>
> - *"I want the fit kept, just not shipped."* → move it. Done. Nothing is being
>   released, so no override is needed.
> - *"I want the fit's information on my laptop."* → you cannot have the object.
>   Export a derived aggregate. **This** is the part with no way out, and it is
>   the only part.

### The writing convention — the rule that covers nearly every M2 finding

**Do not write an exact count below `small_cell` in a file. Write `n<5`.**

That applies to a group size and to a count of events alike, and it is the whole
rule. (`small_cell` is one number in `sync.conf`, and it governs every surface at
once — dictionary contents, file names and file contents — so the surfaces cannot
disagree. It is `5` here. If yours is `10`, write `n<10`.)

> **Lowercase `n`, and no separator but `=` or `_`.** The marker M2 looks for is
> literally `n` followed by an optional `=` or `_` and then the digits, and it is
> **case-sensitive**. So `N=3` — at least as common a convention as `n=3`, and
> the one many people reach for first — sails through **both** gates, in a
> filename and in a file's contents alike. So do `N3`, `n-3`, `n:3`, `n.3` and
> `n = 3`. Verified against the real matcher, not read off the regex.
>
> This is not a licence to write `N=3`. It is the reason the convention has to be
> a *habit* rather than a thing you rely on being caught: the rule you are
> following and the rule the tool enforces overlap, but they are not the same
> rule, and where they differ the tool is silent. Write `n<5` in lowercase and
> the question does not arise.

So:

```
results/model_summary.txt

  was:  Smallest site stratum: site C, n=3.
  now:  Smallest site stratum: site C, n<5.
```

Verified: `n<5` does **not** re-trip M2, so the remedy actually clears the gate.

Why apply it to a count of events, not just to a group size? An exact numerator
is not identifying on its own — but exact counts published across several tables
can be *differenced*, and the cost of avoiding the question entirely is one
character. So a hit on "3 samples misclassified" is **useful**, not noise.

Here is what M2 actually asks. Every row measured against the real matcher:

| written as | fires? | why |
|---|---|---|
| `n=3`, `n3`, `n_3` | **yes** | the digit must follow the `n` immediately |
| `n = 3` (with spaces) | no | the spaces break the marker |
| `n-3`, `n:3`, `n.3` | no | the separator set is exactly `=` or `_`, or nothing |
| `N=3`, `N3`, `N_3` | **no** | **M2 is case-sensitive.** Write it lowercase |
| `site C had 3 samples in total` | **yes** | the trailing-keyword rule |
| `3 samples misclassified` | **yes** | same rule, a numerator |
| `3 Samples` | no | case-sensitive again |
| **`site C had 3 specimens in total`** | **no** | **a real denominator the rule misses** |
| `3 specimens misclassified` | no | `specimen` is not one of its keywords |
| a bare count column in a TSV | no | no marker and no keyword |
| `n=5` | no | 5 is the threshold, not below it |
| `n<5` | no | the remedy clears the gate |

### The demonstrated miss — read this one twice

```
site C had 3 specimens in total     ->  passes BOTH gates. Nothing fires.
site C had 3 samples in total       ->  content:M2. Held.
```

**One noun apart.** The second is caught, the first is not, and the first is
exactly as disclosive.

That is not a bug to file. The keyword list is imprecise in *both* directions —
it fires on a numerator ("3 samples misclassified") and misses a real denominator
— so the noun is not tracking the thing that matters. Adding `specimen` would not
improve it; the next word would be `flower`, then `isolate`, then `visit`.

**The lever is the `n=` convention, not the noun list.** Leave the rule alone and
write `n<5`.

And take the general form away with you: **one concrete miss teaches the threat
model better than a page of caveats.** The gates screen. They do not prove. If
you leave this session believing the gate is the boundary, this scenario has made
you worse off.

### The per-site summary: the one finding the gate cannot solve for you

Every other row has a mechanical answer — move it, reword it, override it. This
one is a **statistical disclosure control decision**, and the tool can only tell
you that a decision is needed. It is the most valuable thing in the scenario.

Here is what the script naturally writes. Sites A, B and D are ordinary; site C
has three specimens **by construction**, so that this demonstration can never
stop demonstrating because a model behaved differently:

```
results/site_C_n3_summary.tsv

site	n	n_correct	accuracy
A	62	56	0.903
B	55	52	0.945
C	3	3	1.000
D	30	29	0.967
```

**The same fact is disclosed on four separate surfaces, and only the first is
what the gate caught:**

1. the **filename** says `n3` — this is the M2 hit, and the only thing any
   detector noticed;
2. the **`n` column** says `3` — a bare count in a TSV column, with no marker and
   no keyword, so nothing matches it;
3. the **`n_correct` column** says `3` as well — a second bare count, equally
   unmatched, and on its own it is an upper bound on the site's size;
4. the **accuracy** says `1.000`, and `n_correct ÷ accuracy = 3`. **Delete the
   `n` column entirely and the denominator is still there**, recoverable by one
   division from the two columns you kept.

And `1.000` does something the other rates do not. **A rate of 0% or 100% on a
small group describes every individual in it.** "All three specimens from site C
were classified correctly" is a statement about each of those three people-shaped
rows, not an aggregate over them — which is why a perfect or empty cell is the
one every disclosure-control checklist singles out, whatever its `n`.

#### The tempting fix, and why it is the trap

Rename the file to `site_summary.tsv`. M2 no longer matches the name. Verified by
running the renamed file, contents unchanged, through both gates:

| file | name gate | content gate |
|---|---|---|
| `site_C_n3_summary.tsv` as produced | **FIRES** (`M2:small_count`) | silent |
| `site_summary.tsv`, contents byte-identical | **silent** | **silent** |

**The rename gets it past both gates with the disclosure completely intact.** No
detector says anything. The file travels. Site C's three specimens leave with an
accuracy that reconstructs its size.

This is the demonstrated recall gap meeting a real file, and it is why "make the
gate stop complaining" is not the same act as "decide whether this may be
released".

#### "Report a rate instead" does not work either

A rate **is** the leak, and it leaks two different ways depending on what it
lands on.

- **Paired with a numerator, it gives the denominator exactly.** That is site C
  in this file: `n_correct = 3`, `accuracy = 1.000`, so `n = 3`. Dropping the `n`
  column changes nothing.
- **On its own, a rate with few small-integer preimages announces its own
  denominator.** A site reported at `0.667` is telling you it had 3 specimens,
  or 6, or 9 — and 3 is by far the most likely of those in a per-site table. A
  rate like `0.903` does not do this; it is consistent with too many
  denominators to pin one.

So this is not a property of the number that happened to come out — it is a
property of small denominators, and you cannot tell by looking whether this
month's run will produce a `0.667`, a `1.000` or a harmless `0.903`. If a rate is
reported for a small group at all, it has to be **coarsened** — a band such as
"≥ 50%" — and reported without its numerator, or it discloses as surely as the
count did.

#### The three answers that do work, with their costs

1. **Suppress the stratum.** Emit per-site rows only for sites with
   `n >= small_cell`. Site C simply is not there.

   *The catch nobody remembers:* if the same file — or any other travelling file
   — reports an overall `n`, site C is recoverable by subtraction:
   `150 − 62 − 55 − 30 = 3`. **Primary suppression without secondary suppression
   is not suppression.** Either drop the total too, or suppress a second stratum
   as well. Remembering that every single time is a worse bet than not doing it.

2. **Pool the small strata.** Combine everything below `small_cell` into one
   "other" row. Clean when there are several small groups. Here there is exactly
   one, so "other" would itself be 3 — and pooling then means merging C into a
   named site, which silently changes what that row means. State it in the output
   or do not do it.

3. **Do not stratify the shareable output at all, and keep the breakdown
   sensitive.** `results/` gets overall performance; `results_sensitive/` gets the
   full per-site table including site C.

**This is what the scenario does**, and it is exactly what an individual-level
tree is for. "Is site C different from the others in any way that matters" is a
legitimate and interesting question, and the place to ask it is the host that
never sends.

```bash
mv results/site_C_n3_summary.tsv  results_sensitive/
```

#### If the per-site table is later reviewed and deemed releasable

It might be. Nothing about option 3 says the table is forever unshareable — only
that it does not travel *by default, unreviewed, because a script wrote it to a
tracked directory*. When a human has looked at it and decided it may go, there
are three ways to act, and they are not equivalent:

| how | what it leaves behind | verdict |
|---|---|---|
| copy it into `results/` and add a **reviewed override row** | a reviewer, a date, a rationale, a hash pin, and a line in `REVIEW.md` | **this is the one** |
| add an **allowlist pattern** for it | a pattern admitting *this and every future file of the same shape*, unreviewed | wrong instrument |
| **carry it out of Bianca by hand** | nothing | pragmatic, and the cost is the record |

**Why not an allowlist rule.** An allowlist pattern is a statement about a
*class*. `site_.*_summary[.]tsv` would admit next month's per-site table too,
including one for a site that has since dropped to two specimens. Reviewing one
file and admitting a shape are different acts.

**On hand-carrying, fairly.** Nothing forbids it. This is a trusted-sender model,
and for a genuinely one-off file it is a judgement call rather than a violation.
Two things are worth knowing first, and neither is about the gates being clever:

- The table lives in `results_sensitive/`, which is untracked, so hand-carrying it
  causes **no baseline divergence at all**. The objection that applies to
  hand-carrying a *tracked script* does not apply here. That is a real difference,
  and it is why this is a reasonable question rather than a bad idea.
- What is lost is the **record**: no reviewer, no date, no reason, no hash,
  nothing in any journal. In six months the file exists on a laptop and nobody can
  say who released it or why.

So: hand-carry if the alternative is not doing the work — but the override costs
one line and answers the question a future reader will actually ask.

**Why this row is the one to dwell on.** The other seven teach you to operate the
tool. This one teaches the thing the tool exists to support and cannot replace: a
human deciding what may be disclosed. And unlike the caveats in `REVIEW.md`, it
is a case you can watch pass through cleanly and still be wrong.

### The one genuine override: `tuning_note.txt`

Now the last row, and the only one where the file was right and the *gate* was
wrong. `tuning_note.txt` says the model retains `n=2` components. That is a model
dimension, not a group size. No rewording turns it into one, and no rule can know
the difference.

**Do it in four moves, and make the third one on purpose.**

**1.** `postrun` already printed the row to paste, with the path, the current
hash and the exact rule key filled in:

```
results/tuning_note.txt	sha256:72f25ec8…	content:M2:small_count	<<your name>>	2026-09-05	<<why these exact bytes are safe to release>>
```

**2.** Paste it into `doc/sensitivity_overrides.tsv`, below the header row.

**3.** **Re-run `postrun` before editing it.** Watch this happen:

```
Warning message:
1 row(s) in doc/sensitivity_overrides.tsv still carry the <<...>> placeholders of a SUGGESTED row and were IGNORED. A suggestion is a starting point, not a decision: replace <<your name>> and <<why...>> with a real reviewer and a real reason. Rows: results/tuning_note.txt 
```

The file is still `WITHHELD`. A suggestion is where a decision starts, not the
decision — so a row pasted without being read fails **closed** and says so.

It prints at the very end of the run, *after* `DRY RUN -- nothing written.`

> Until 2026-09-05 this appeared **twice**, as `Warning messages:` with items
> `1:` and `2:`, for a single pasted row — `postrun` reached the overrides reader
> through three separate default arguments and warned once per read. It now reads
> the file once and passes it down. **One warning means one unfinished row.** If
> you see two, you have two.

**4.** Now fill in both fields, with a real reviewer and a real reason:

```
results/tuning_note.txt	sha256:72f25ec8…	content:M2:small_count	A Participant	2026-09-05	the 2 is the number of PLS components the model retains, not a count of people
```

Re-run, and it appears under its own heading:

```
MANUAL OVERRIDE -- these travel because a reviewed row in doc/sensitivity_overrides.tsv says so,
not because a gate cleared them:
   results/tuning_note.txt
      manual override reviewed by A Participant on 2026-09-05: the 2 is the number of PLS components the model retains, not a count of people
```

**Four things every row must do, or it is refused:** name the exact path (no
globs), pin the content hash, name the exact rule, and carry a rationale. A
decision without a reason is not one.

**The hash pin is the important part**, and you will see it work in cycle 2:
regenerate the file and the override stops applying, so *changed* bytes are
re-reviewed rather than inheriting a ruling made about different numbers.

> ### The arithmetic after remediation — and why the override file is in it
>
> `doc/sensitivity_overrides.tsv` **is itself tracked**, and it shipped as an
> empty template in `doc/`, so it is already in the baseline. Writing your row
> makes it `CODE-CHANGED` — not `CODE-NEW` — and it travels home in the same
> bundle as the results. That is the point: an override is a reviewable diff with
> an author, a date and a reason, which is what a disclosure decision actually is.
>
> It also means **the 2 / 4 / 2 prediction is for the pre-remediation dry run
> only**, and the counts move again with every step you take. Measured, in order:
>
> | after | ahead of baseline | include | withheld | unnameable |
> |---|---|---|---|---|
> | the four `mv`s and the reword | 4 | 3 | 1 | 0 |
> | pasting the row with `<<…>>` still in it | 5 | 4 | 1 | 0 |
> | filling the row in | 5 | 5 | 0 | 0 |
> | the step-7 producer fix | 6 | 6 | 0 | 0 |
>
> The jump from 4 to 5 is the overrides file joining the bundle, and the jump
> from 5 to 6 is `analysis/01_plsda_mixomics.R` joining it at step 7. **Predicting
> those is a fair second exercise**, and it is a different skill from predicting
> the gate: nothing there is about disclosure, only about which tracked files
> your own edits have moved ahead of the baseline.

> ### What happens if you write the baseline too early
>
> If you run `sync_check.R write` on Bianca while the denylisted file and the two
> name-gate artifacts are still in `results/`, it refuses — and no manifest is
> produced. The two screens below were captured before the 2026-11-15 fix
> (T-11) and show the old order; each is flagged for re-capture (T-31):
>
> *captured before 2026-11-15; shows the old order; to be re-captured (T-31).*
>
> ```
> Error: refusing to write doc/FILE_MANIFEST.tsv: 2 tracked path(s) fail the sec 13 name gate:
>   results/qc_outlier_IRIS-SPC-0042.png                 M1:specimen_code   identifier shape in a name - unconditional HALT
>   results/site_C_n3_summary.tsv                        M2:small_count     count of 3 in a name, below small_cell = 5
> The baseline travels: it is copied into every review bundle as MANIFEST_BIANCA.tsv, so a name recorded here leaves this host even when the file itself never does.
>
> RENAME the file, or route it out of the tracked tree -- sensitive_dir (data_raw, results_sensitive) sits outside it and is where individual-level output belongs. Renaming is the remedy that works; an override is for a reviewed FALSE POSITIVE, and it must name the exact path, the exact rule and the file's current hash.
> Execution halted
> ```
>
> The two indented table rows are the only genuinely multi-line part; every
> paragraph after them prints as one long line.
>
> **The baseline travels.** A name recorded there leaves Bianca even when the file
> never does.
>
> **`--bootstrap` does not get you past this**, and it is worth knowing before you
> reach for it: `write --bootstrap` and `write --bootstrap --allow-empty=…` both
> print the identical refusal and leave the manifest where it was. The
> first-baseline escape is about *empty* directories, not about the name gate.
>
> And it refuses **twice**, in a fixed order — **the denylist first, then the
> name check** (T-11, 2026-11-15; the reverse of the order the screens show).
> Resolve the denylisted file and the next `write` stops on the name check:
>
> *captured before 2026-11-15; shows the old order; to be re-captured (T-31).*
>
> ```
> Error in sc_write(allow_empty = allow_empty, repair = "--repair" %in%  : 
>   refusing to write doc/FILE_MANIFEST.tsv: 1 file(s) with a denylisted extension are inside the tracked tree (spec sec 3): results/plsda_fit.rds. These are model/data artefacts and belong under one of this project's sensitive trees (sensitive_dir = data_raw results_sensitive). There is deliberately no override -- move them there and re-run.
> Calls: .sc_cli -> sc_write
> Execution halted
> ```
>
> Both are the tool doing its job. Resolve the findings first; the baseline comes
> after.

## Step 7 — column ②: fix the producer, on exactly one host

Column ① fixed six files. Column ② stops them coming back. Open
`analysis/01_plsda_mixomics.R` and change where it writes:

- the fit, the per-specimen figure and the per-specimen scores → `results_sensitive/`
- the per-site table → `results_sensitive/`; `results/` gets overall performance only
- `sprintf("… n=%d.", small_site_n)` → render sub-`small_cell` counts as `n<5`

### The only rule that matters here

> **Fix it on Bianca in cycle 1 (option A), OR on local in cycle 2 (option B).
> Never both.**

**Option A — on Bianca, right now. Recommended.** You are already here, looking
at the finding, with the file open. It is fully supported: `analysis/ src/ doc/`
are code and documentation, not data, so a Bianca-side edit faces the name and
content gates but **not** the outbound allowlist. It classifies as
`CODE-CHANGED`, is reported prominently rather than quietly bundled, and travels
home in the same review bundle as the results. On the workstation the dry run
flags it `DIFFERS from here`, and `--apply` then places it as an `UPDATE` — safe
precisely because your local copy still matches the baseline, which is how the
tool knows you have not edited it here as well.

Recommended because **it needs no memory**: the fix happens while the finding is
in front of you, rather than being carried in your head to the next session on
another machine. It is also the only route in this scenario that reaches
`CODE-CHANGED` and `ALREADY`.

**Option B — on local, at the start of cycle 2.** Equally valid, and the more
orthodox reading of the protocol's asymmetry (local authors `analysis/`, code
travels *in*). The cost is that the finding stays unfixed across one whole
exchange, and you have to remember it.

**Why never both.** These are the same file. Edit it on Bianca *and* on local and
the two hosts hold different bytes for one tracked path — so the next push finds
the destination differs from the agreed baseline and reports **`DRIFT`**:
skipped, never merged, never clobbered, and resolvable only by a deliberate
`--force=analysis/01_plsda_mixomics.R`. That is the protocol working exactly as
designed. It is also an afternoon spent working out which version you wanted.
If it happens: accept one host's version, discard the other, carry on.

**And do not carry the script out of Bianca by hand.** Technically trivial, and
the one thing to avoid — not because an analysis script is risky, but because the
outbound gate is the only thing that inspects what leaves the secure host, and a
hand-copied file has been inspected by nobody. It leaves no journal entry and no
bundle, so the baselines diverge with no record of why. Hand-carrying is the
mistake channel this whole threat model is about.

Re-run `01_plsda_mixomics.R` first, so `results/` actually holds the four
survivors. Its console is unchanged except for the last two lines:

```
wrote 4 file(s) to results/
How many will the outbound gate refuse? Predict it from the gate map before
you run Rscript src/postrun.R -- that prediction is the exercise.
```

**Four files now, not eight, and this time the answer is zero** — the producer fix
sent the per-specimen artifacts to the sensitive tree, so nothing left in
`results/` trips anything.

> Until 2026-09-05 that second line was the hardcoded sentence *"Six of them will
> be refused by the outbound gate"*, which the script printed whatever it had
> written — so here it announced six refusals over four files, none of which were
> refused. It was a small instance of the thing this whole tutorial is about: a
> number written by hand beside a number that is computed will eventually disagree
> with it, and only one of the two is ever checked. The fix was not to compute it
> — the script cannot know without running the gate — but to stop asserting it and
> ask instead, since predicting the count is your exercise, not the script's.

Then re-run the dry run. Everything should now be `INCLUDE`:

```
AHEAD OF BASELINE (6 file(s))
   INCLUDE              CODE-CHANGED   analysis/01_plsda_mixomics.R
   INCLUDE              CODE-CHANGED   doc/sensitivity_overrides.tsv
   INCLUDE              RESULT-NEW     results/model_summary.txt
   INCLUDE              RESULT-NEW     results/plsda_scores.png
   INCLUDE              RESULT-NEW     results/tuning_note.txt
   INCLUDE              RESULT-NEW     results/vip_table.tsv

  include 6   withheld 0   withheld-unnameable 0   gone 0
```

## Step 8 — pack, carry, review

```bash
Rscript src/postrun.R --pack
```

```
Packed 6 file(s) into
  wharf/from_bianca/<bundle-id>

Read wharf/from_bianca/<bundle-id>/REVIEW.md before you send this anywhere. It says why each
file is in the bundle and what was held back.

The baseline is UNCHANGED at epoch 2 (spec sec 6/I11). Run `sync_check.R write` only
after local has received and reviewed this bundle.
```

**Read `REVIEW.md` on Bianca, before you download anything.** Then carry the
bundle down — **binary mode again**, the same setting, in the other direction —
and on the workstation:

```bash
Rscript src/stage_review.R              # DRY RUN: verify and report
```

```
Review bundle <bundle-id>
  packed against baseline epoch 2  sha256:3ab4d2bb2567…
  local baseline is           epoch 2

   DIFFERS from here  CODE-CHANGED   analysis/01_plsda_mixomics.R
   DIFFERS from here  CODE-CHANGED   doc/sensitivity_overrides.tsv
   ABSENT here        RESULT-NEW     results/model_summary.txt
   ABSENT here        RESULT-NEW     results/plsda_scores.png
   ABSENT here        RESULT-NEW     results/tuning_note.txt
   ABSENT here        RESULT-NEW     results/vip_table.tsv

DRY RUN -- nothing archived, nothing placed. Re-run with --apply.
```

**That listing is the review surface.** It is where you decide, and it is why the
second step is a word you type rather than something that happens on arrival.
`DIFFERS from here` is the only line that needs thought; `ABSENT here` is new
output arriving.

```bash
Rscript src/stage_review.R --apply
```

```
   DIFFERS from here  CODE-CHANGED   analysis/01_plsda_mixomics.R
   DIFFERS from here  CODE-CHANGED   doc/sensitivity_overrides.tsv
   ABSENT here        RESULT-NEW     results/model_summary.txt
   ABSENT here        RESULT-NEW     results/plsda_scores.png
   ABSENT here        RESULT-NEW     results/tuning_note.txt
   ABSENT here        RESULT-NEW     results/vip_table.tsv

=== PLACED ===
   UPDATE   analysis/01_plsda_mixomics.R
   UPDATE   doc/sensitivity_overrides.tsv
   NEW      results/model_summary.txt
   NEW      results/plsda_scores.png
   NEW      results/tuning_note.txt
   NEW      results/vip_table.tsv

  new 4   update 2   already 0   drift 0

Archived 6 file(s) in
  archive/review_incoming/<bundle-id>
Bytes replaced by an UPDATE are kept in
  archive/review_incoming/<bundle-id>/backup

Read archive/review_incoming/<bundle-id>/REVIEW.md -- it says what was held back on Bianca and why,
and which files were admitted by extension rather than by review.

The baseline is UNCHANGED. It advances on the next exchange, when both hosts
are observed to hold the same content (spec sec 6).

wharf/from_bianca/ has been removed -- that bundle was the last thing in it.
Bianca's next postrun recreates its own side; this host recreates this one
on the next pack.
```

> **Provenance of that block, since this page's rule is that output is quoted
> verbatim.** Its *format* is a real capture, from a synthetic two-host run on
> 2026-09-06; the *filenames* are this scenario's, mapped onto it. The two
> `UPDATE`s are `UPDATE` by construction — both files are in the baseline and your
> local copies still match it — so the verdicts are derived, not guessed. Replace
> this block with a real capture at the next full walkthrough.

**The next `pack_transfer.R` will not mention these files, and that is
deliberate.** It reports a `results/` file that differs from the baseline, because
the subtree is Bianca-owned and a local edit there must never look shipped — but
what `--apply` just placed is not a local edit, and the packer knows it: `--apply`
records the path and hash of everything it places, and the packer subtracts those.
Edit one of them afterwards and it is reported again, immediately, because the
match is on content and not on the file's name.

**`--apply` does two things: it archives the bundle, and it places it.** The
archive under `archive/review_incoming/` is the audit trail — the bundle's own
`REVIEW.md`, its control files, the verified payload in its original directory
shape, and the bytes any `UPDATE` overwrote. The placement is what closes the
exchange.

### What decides whether a file is placed

The **baseline** does — the same arbiter `move.sh` uses inbound, and for the same
reason. Content, never recency, never whoever spoke last:

| your copy | verdict | what happens |
|---|---|---|
| not there | `NEW` | placed |
| identical to the bundle | `ALREADY` | left alone |
| identical to the **baseline** | `UPDATE` | placed; the replaced bytes are backed up |
| differs from both | `DRIFT` | **skipped** and reported |

`DRIFT` is the one that matters. A local copy that no longer matches the baseline
carries work you did here, and the tool will not choose between two versions of
it — it names the file, leaves it alone, and tells you where the bundle's copy is.
**Nothing is ever clobbered.**

> **This changed on 2026-09-06 (D21).** Until then this leg wrote *only* to
> `archive/review_incoming/` and reintegration was a hand `cp`. If you are reading
> an older checkout, the second step is `--stage` and you copy the files across
> yourself. The argument for the old design was that results come out of the GDPR
> boundary and a human should decide they belong in your tree — which is right,
> and is why the dry run above exists. What it did not survive was that the dry
> run had already made the decision, so the `cp` tested patience rather than
> judgement; and that what people actually typed was `cp -r .../files/* .`, which
> has no drift detection, no backup and no journal. `doc/DECISIONS.md` has the
> full reasoning.

Two consequences worth knowing:

- **`results/` on your workstation is now present but partial** — it holds what
  the gate passed and never what it withheld. `sync_check.R verify` treats a
  missing row there as INFO rather than drift, because it is a subtree Bianca
  authors. In `analysis/`, `src/` and `doc/` — the ones you author — a missing
  file is still fatal.
- **The `UPDATE` on `analysis/01_plsda_mixomics.R` is what makes cycle 2's
  `ALREADY` happen.** Before D21 you had to remember to copy it; now it is the
  default, and forgetting is no longer a way to break cycle 2.

### `REVIEW.md` — the document that travels

Read the whole thing. Two sections earn their place:

```
## What was checked, and what was not

The gates match **filenames and raw bytes** against configured identifier shapes
and small counts. They cannot read the point labels in a plot, decode base64,
look inside an archive, read a PDF's text layer, or notice that a combination of
quasi-identifiers -- clinic, month, rare diagnosis, age -- singles out one person
when no single column is an identifier. They cannot notice that a reported SD and
SE give away `n = 2`.

**A file listed below as travelling has been screened, not cleared. You are the
release decision.** See `doc/THREAT_MODEL.md`.
```

and

```
### Admitted by extension, not by review

A figure can carry one point per subject with nothing in its name to say so.
The name gate reads names; nothing reads pixels. **Look at these before
forwarding the bundle:**

- `results/plsda_scores.png`
```

Note also what the included table says about the files that were not flagged:

```
| `results/vip_table.tsv` | RESULT-NEW | gate_mode=review: no detector flagged it. NOT the same as reviewed. |
```

**"Nothing objected" and "checked and cleared" are different statements**, and
the tool keeps them distinguishable on purpose.

> ### Leave the baseline alone between cycles
>
> `postrun` does not advance the baseline, and you should not advance it by hand
> here either. Both hosts stay at epoch 2; cycle 2's inbound push takes them to
> epoch 3 **together**, which is what keeps them agreeing.
>
> Two consequences, so neither surprises you:
>
> - Because `results/` is not yet in the baseline, cycle 2's `postrun` still lists
>   the surviving cycle-1 results as `RESULT-NEW`. Expected, not a fault.
> - If you *do* run `sync_check.R write` on Bianca, you must carry the new
>   manifest to the workstation immediately, or the next exchange refuses on an
>   epoch mismatch. And you will lose the `ALREADY` demonstration in cycle 2,
>   because the baseline will already record the fixed bytes.

### And now the lesson that generalises

You have applied `small_cell` to two surfaces: **file names** and **file
contents**. The tool watches exactly those two.

**There is always a third surface nobody applied it to.**

In the originating project it was a spreadsheet export's internal structure — a
clean path, an allowlisted extension, and a disclosure sitting in a place nobody
had thought to look. It was found by a **hand review**, not by any tool, and the
ruling recorded at the time was that the durable fix is upstream: change what the
producing script writes, not what the reviewer catches.

The specific surface does not matter and is not the lesson. The question is:

> **What surface have I not checked?**

Candidates, in no particular order: sheet and tab names; column headers; plot
titles, axis labels, legends and point labels; file *modification times*;
directory names; embedded document metadata; a `sessionInfo()` block; the
contents of a compressed archive; anything base64-encoded; a PDF's text layer.
None of those are read by any gate in this repository, and several of them are
routine analysis output.

Ask the question every time. It is the part that transfers to your own project.

# Cycle 2

An hour, and it shows you three things a first-ever exchange cannot.

## Step 9 — send `02_plsda_muvr2.R` in

On the workstation:

```bash
cp scenario/iris/cycle2/02_plsda_muvr2.R  analysis/
```

**If you took option B, make the producer fix now** — this is its moment. **If
you took option A, do not touch `01_plsda_mixomics.R`.** You already accepted the
fixed version out of the staging tree at step 8, and editing it again here is
exactly how you manufacture `DRIFT`.

Pack, carry, place, as before. The dry run on Bianca:

```
BASELINE   epoch 2  sha256:3ab4d2bb2567…
CANDIDATE  epoch 3  sha256:f588b34f23ad…   (installed only on full success)

PAYLOAD (3)
   ALREADY     analysis/01_plsda_mixomics.R                   text   
   NEW         analysis/02_plsda_muvr2.R                      text   
   ALREADY     doc/sensitivity_overrides.tsv                  text   

  new 1   update 0   already-placed 2   forced 0   drift 0
  delete 0   already-deleted 0   conflict 0
  space: need 67139659 bytes (incl. 64 MiB margin), have …;  quota: no quota tool on this host (neither lfs nor quota)
```

**That `ALREADY` is option A's payoff, and it is worth pausing on.**

`01_plsda_mixomics.R` was edited on Bianca, travelled home in the review bundle,
was placed on the workstation by `stage_review.R --apply`, and has now come back.
The baseline
still records the **pre-fix** hash — `postrun` never advanced it — so the packer
ships the file. And the placer finds Bianca's copy already byte-identical.

`ALREADY`, **never** `DRIFT`. A file both hosts already agree about is not a
conflict, and watching that hold on a file that took a full round trip through
the *other* host is what makes "decided by content, not by timestamps or by
whoever spoke last" believable rather than asserted.

*(Under option B you get `UPDATE` here instead: Bianca has never seen the fix, so
the placer writes it. Perfectly fine, and one fewer classification to see. It is
worth knowing both were options — because the interesting failure, editing on
both hosts and meeting `DRIFT`, is only visible to someone who knows that.)*

Apply. Then bring epoch 3 home the same way as before: `postrun.R --pack` on
Bianca, carry the bundle, then `stage_review.R --apply` on the workstation. Any
review bundle carries Bianca's baseline. If there is nothing else to send, this
one is baseline-only (D27). Both hosts then hold epoch 3.

> **Run `verify` on both hosts here, and read it.** Both should be clean. If they
> are, skip the rest of this box — it is about Appendix A, which you may not have
> done.
>
> **Only if you did Appendix A.** If you wrote the allowlist rows on Bianca and
> did not bring them home, this is where you find out: the workstation says
> `OK: every tracked file matches the manifest.` and Bianca exits 1 with
> `~ DIFFER  doc/allowlist.tsv`. Reintegrate the file and the two hosts agree
> again. Nothing is lost — but a `verify` that has been failing for a while is a
> `verify` nobody reads.
>
> **And if you set `gate_mode = allowlist` there, set it back to `review` now**
> unless you mean to keep it. Step 11's output below is the `review`-mode screen;
> under `allowlist` the two cycle-2 files are default-denied as well and you get
> `include 3   withheld 3` instead of `include 5   withheld 1`. Both are correct;
> only one of them is the demonstration step 11 is about.

## Step 10 — rerun on Bianca

```bash
module load R_packages/4.3.1
Rscript analysis/01_plsda_mixomics.R      # only if you made the producer fix
Rscript analysis/02_plsda_muvr2.R
```

`02_` takes about **ten seconds** and it is not quiet. Before any of its own
output you get MUVR2's progress: a `pROC` attach message, then five `Segment`
lines per repetition, three repetitions, each counting the variable set down
`100....75....56....42....31....23....17....12....9....6....4....3....2....`.
That countdown is the elimination doing its work over 100 predictors — on four
it would have almost nothing to say. Then:

```
 Elapsed time 0.137333333333333 mins 
diagnostic: retained components = 3 (cap 4, small_cell 5)
diagnostic: 27 of 150 misclassified; smallest site stratum n = 3 -- below small_cell, so the breakdown stays sensitive
diagnostic: 9 of 100 predictors retained; 5 of them are noise columns
wrote, and it never travels:
   results_sensitive/muvr2_rdcv_fit.rds
   results_sensitive/muvr2_swimlane.png
   results_sensitive/misclassified_specimens.tsv
   results_sensitive/site_performance.tsv
wrote, and it is gated:
   results/rdcv_performance.txt
   results/tuning_note.txt
diagnostic: cycle 1's summary names max.dist, as this script expects
```

> Until 2026-09-05 a stray `null device` / `1` appeared in the middle of those
> diagnostics, where it read as an error report and was not one — `dev.off()`
> autoprints its return value at top level. Now wrapped in `invisible()`. If you
> see it, you are running an older copy of the script.

**`27 of 150`, against cycle 1's `10 of 150`.** That is the whole point of the
two cycles, and it is worth writing both numbers down: the model that saw every
row got 10 wrong; the same data scored only by models that had not seen the rows
they were scoring got 27 wrong. `0.933` versus `0.820`, a gap of **11.3
percentage points**, on data where 96 of the 100 predictors are known to contain
nothing.

**And five of the nine retained predictors are noise.** MUVR2's `min` model keeps nine
variables out of a hundred; four of them are the real measurements and five are
`noise_` columns that cannot carry signal. Its `mid` and `max` models keep 12 and
17, of which 8 and 13 are noise. The four real measurements are retained by all
three — so the procedure is not failing, it is doing exactly what a selection
procedure does at n = 150 with p = 100, and the *count* of what it keeps is not a
finding about flowers. `results/rdcv_performance.txt` says so in the file itself,
because a retained-variable list is precisely the kind of thing that gets quoted
out of context.

> **One caveat on `0.820`, which the tutorial owes you.** The seed is fixed at
> `20260907`, and that draw is a favourable one. Measured, changing nothing but
> the seed:
>
> | run | BER | accuracy | nVar |
> |---|---|---|---|
> | seed 20260907, `nRep = 3` — **what ships** | 0.1800 | **0.8200** | 9 |
> | seed 20260908, `nRep = 3` | 0.2067 | 0.7933 | 17 |
> | seed 20260909, `nRep = 3` | 0.2067 | 0.7933 | 12 |
> | seed 20260907, `nRep = 10` | 0.2133 | 0.7867 | 9 |
>
> So the shipped number sits **2.7 points** above the worst of its three seeds and
> **3.3 points** above the more thorough `nRep = 10` run at its own seed. Nothing
> was chosen to make it look that way — the seed pre-dates the noise columns — but
> a single rdCV run is an estimate *with a spread*, and quoting it to three
> decimals as though it were not is the same class of error the whole scenario is
> about. Notice also that `nVar` moves 9 → 17 → 12 across those seeds: **which
> variables a selection procedure keeps is even less stable than how well it
> scores**, which is worth remembering before anyone reads a retained-variable
> list as a finding.

**Four individual-level artifacts land in `results_sensitive/` and never appear
in any bundle.** A swimlane plot and a table naming the specimens the model got
wrong are exactly the artifacts that must never leave. Watching them exist
without ever entering a bundle is a quieter demonstration than a gate firing, and
just as real.

Note also that the per-site breakdown — including site C — goes there rather than
into `results/`, and that the script *chose* that. Run the content gate over it
and it is silent: the tool would not have caught it. **The tree choice did the
work.**

> **On the methodology, in one paragraph.** Cycle 1's `0.933` was resubstitution:
> in-sample, with the scaling fitted on every row *and the variable ranking read
> off the same fit*. Cycle 2 replaces it with repeated double cross-validation,
> where the scaling **and the variable selection** happen inside the resampling
> and nothing is scored by a model that saw it. That removes
> *tuning-and-selection optimism*, and with 96 noise columns present there is a
> great deal of it to remove. It says nothing about a different cohort, site or
> year — no resampling scheme can see distribution shift, and you need external,
> temporal or site-held-out validation for that. The two cycles also use
> **different PLS implementations**, and cycle 1's number depends on a
> class-assignment distance that cycle 2 has no equivalent of, so the gap between
> them is a comparison of *procedures*, not a controlled ablation. Do not read the
> difference as a measurement of optimism to three decimal places. Read it as:
> one of these two numbers is an estimate of something, and the other is not.

## Step 11 — the stale override, and the quiet win

```bash
Rscript src/postrun.R
```

```
Baseline epoch 3  sha256:f588b34f23ad…
gate_mode = review   (detectors only; anything unflagged travels)
name gate: 1 identifier shape(s) from doc/identifiers.tsv
Review-back scope: the whole tracked tree

AHEAD OF BASELINE (6 file(s))
   INCLUDE              CODE-CHANGED   doc/allowlist.tsv
   INCLUDE              RESULT-NEW     results/model_summary.txt
   INCLUDE              RESULT-NEW     results/plsda_scores.png
   INCLUDE              RESULT-NEW     results/rdcv_performance.txt
   WITHHELD             RESULT-NEW     results/tuning_note.txt
   INCLUDE              RESULT-NEW     results/vip_table.tsv

WITHHELD -- these stay on Bianca:
   results/tuning_note.txt
      an override for this file and rule exists but was reviewed against 72f25ec8; the file now hashes to 438f6c05 — the decision was about different bytes
…
  include 5   withheld 1   withheld-unnameable 0   gone 0
```

(The em dash in that message is literal.)

**If you skipped Appendix A you will see five files here, not six** — everything
above except `doc/allowlist.tsv`, and the footer reads `include 4   withheld 1`.
That row is there only because Appendix A has you edit `doc/allowlist.tsv` on
Bianca, which makes it a `CODE-CHANGED` include like any other tracked file. If
you did the appendix *and* brought the file home before the previous push, it
will not be here either. **`tuning_note.txt` is the row this step is about**, and
it behaves identically in all three cases.

**That is the hash pin doing its job, and it is the single best demonstration of
why an override is pinned at all.**

`tuning_note.txt` was regenerated by a different tuning procedure. Its bytes
changed. The override you wrote in cycle 1 was a decision about *those* bytes, so
it stops applying and the file is re-reviewed rather than inheriting a ruling
made about different content. A `--force` flag could not do this, and neither
could a decision recorded in a shell history.

The remedy is the same four moves as before, against the new hash. Read the new
file first — that is what the pin is asking you to do.

**The two short hashes are the point of the message**, so check that they really
do differ: `72f25ec8` is what you reviewed in cycle 1, `438f6c05` is what the file
holds now. Eight hex digits is a display form — the pin itself is the full
sha256 in `doc/sensitivity_overrides.tsv`, and that is what actually matched or
failed to.

> Until 2026-09-05 this message showed `sha256:7` and `sha256:4`: a tagged hash
> truncated to eight characters, seven of which are the literal `sha256:` tag, so
> exactly one hex digit survived. It announced "the decision was about different
> bytes" while displaying two identical strings one run in sixteen — on the one
> screen whose whole job is to show you that the bytes changed.

### And the quiet win

Look at what is **not** on that screen.

If you made the producer fix and re-ran `01_`, none of cycle 1's four location
findings came back. No denylist row. No `content:M1`. No `WITHHELD-UNNAMEABLE` at
all — `withheld-unnameable 0`. The fit, the QC figure, the per-specimen scores
and the per-site table were written straight to `results_sensitive/` this time,
because the *script* changed, not just the tree.

**That absence is the proof column ② mattered.** Had you done only column ①, all
four would be sitting in `results/` again right now, and they would be there
again next month, and the month after.

---

## What to take away

1. **The gates screen. They do not prove.** You watched a real disclosure walk
   through both of them, twice — the renamed per-site table, and "site C had 3
   specimens in total". This protects against mistakes, not against a determined
   insider, and it is not a security boundary.
2. **Every remedy has two halves**, and the second one is a change to the script.
3. **Do not write an exact count below `small_cell`. Write `n<5`, lowercase.**
   One rule, covering nearly every M2 finding you will ever see — and M2 is
   case-sensitive, so `N=3` passes both gates in silence. Follow the convention
   because it is right, not because you expect to be caught.
4. **A clean filename says nothing about what is inside a file** — and "not
   scannable" is decided by the *extension*, so a file of plain text named
   `.png` is admitted without anything reading a byte of it.
5. **An override is a reviewed, pinned, tracked decision**, not a flag. It clears
   the gate it names and no other, and it lapses when the bytes change.
6. **Some findings have no mechanical answer.** The per-site table is a
   disclosure-control decision. The tool can only tell you a decision is needed.
7. **`small_cell` governs names and contents. There is always a third surface.**
   Ask what you have not checked.

## Rough edges you will meet — known, and not your fault

Found by rehearsing this scenario end to end. None of them blocks you; all of
them look alarming the first time.

- ~~A file can appear under "MANUAL OVERRIDE — these travel" *and* under
  "WITHHELD — these stay on Bianca" in the same report.~~ **Fixed 2026-09-05.**
  The three places that reported it — the console, `REVIEW.md`, and
  `BUNDLE_META.tsv`'s `n_overridden` — each selected on an "an override cleared
  *something* here" flag, which is raised as soon as an *earlier* gate is cleared.
  They now require the verdict to be `INCLUDE` as well, computed once rather than
  three times. It fired on `tuning_note.txt` in what is now Appendix A, the exact
  file whose lesson is that clearing one gate does not clear a file.
- ~~A hash pin displays as `sha256:7`.~~ **Fixed 2026-09-05.** Eight *hex* digits
  now, in `REVIEW.md` and in the stale-override message. The bundle-payload
  filename that used the same truncation also stopped putting a `:` into a
  filename, which is illegal on Windows.
- **`postrun` prints a paste-ready override row for almost every held file,
  including the ones where an override is the wrong instrument.** Under
  `gate_mode = allowlist` it offers four one-file rows where the right answer is
  two allowlist patterns. The denylisted `.rds` is the only held file it offers
  nothing for. Convenience, not advice.
- **`sync_check.R write` refuses twice**, in a fixed order: the denylist first,
  then the name gate. Resolving one reveals the other.
- ~~The `<<…>>` placeholder warning prints twice.~~ **Fixed 2026-09-05.** One
  unfinished row now warns once. `postrun` was reaching `read_overrides()` through
  three separate default arguments and warning per read; it reads the file once
  and passes it down. If you see two warnings, you have two bad rows.
- ~~`01_plsda_mixomics.R` claims six refusals whatever it wrote.~~ **Fixed
  2026-09-05.** It no longer asserts a count — predicting it is your exercise, and
  the script cannot know the answer without running the gate itself.
- ~~`02_plsda_muvr2.R` leaks `null device` / `1`.~~ **Fixed 2026-09-05**, wrapped
  in `invisible()`.
- ~~The default-deny message says "empty or absent" for both cases.~~ **Fixed
  2026-11-15.** Deleting `doc/allowlist.tsv` now gives different text to leaving
  it empty: the absent message says the file does not exist and, because a
  missing file is usually a misconfiguration, points at the `allowlist` path in
  `sync.conf` rather than reassuring you it is "not a fault"; the empty one says
  the file holds no rules. A mistyped path can no longer read as "default-deny
  working, not a fault".
- **A duplicated key in `sync.conf` is accepted silently** — both parsers take
  the last occurrence and neither warns. (An *unknown* key is a hard error in
  both.) If you **append** step 0's Bianca block instead of editing the existing
  lines in place, you end up with two `gate_mode` lines and no complaint.
- **Editing `doc/allowlist.tsv` on Bianca in Appendix A diverges the two hosts**
  if you do not bring it home before the next inbound push. `verify` on Bianca
  then reports `~ DIFFER doc/allowlist.tsv` from epoch 3 onward, and `move.sh`
  never says `DRIFT` because the file was never in the payload. See the box in
  Appendix A. **Moving that step out of the main arc on 2026-09-06 means most
  people will never meet this**, which is a mitigation rather than a fix — the
  arc still needs reordering so the rows are written on the workstation.
- **The second review bundle reports `DRIFT` on a `results/` file you never
  touched** — whichever one Bianca changed since the first bundle. `results/`
  rows enter the baseline only when `sync_check.R write` runs on Bianca, so until
  then the baseline has no row for that file and the tool cannot prove your copy
  is untouched. Skipping it is correct. The message used to blame a "local edit";
  **since 2026-11-18 it names the missing baseline row** and tells you to take the
  bundle's copy from the archive if you did not edit yours (T-42).

If you hit something that is *not* on this list and *not* a refusal that explains
itself — especially anything that exits silently — that is worth reporting.

## Appendix A — default-deny, for those who want it

**Optional, and deliberately out of the main arc.** This was step 9 until
2026-09-06. It is the most interesting five minutes in the tutorial and the most
defect-prone, and nothing after it depends on it — so it now sits here, where you
can take it or leave it.

Two reasons it is not in the main flow. It teaches a mode **a new project should
not be in**: the tutorial's own advice is that you start at `review` and tighten
once your outputs have stabilised. And leaving `gate_mode = allowlist` set breaks
the numbers quoted in cycle 2 — the last step's output is reproducible only in
`review` mode.

> **If you do this, set `gate_mode = review` again before you go back to the main
> flow.** In `allowlist` mode the last step gives `include 3 withheld 3` instead
> of the `include 5 withheld 1` quoted there. Both are correct; only one is the
> demonstration that step is about.

Read it even if you do not run it. The two notes at the end — `model_summary.txt`
staying withheld after you remediated it, and an override clearing only the gate
it *names* — are the part that transfers to real work.

### The exercise

This is the last thing in cycle 1 and it takes five minutes. Do it **before** you
advance any baseline, so the same six files are still ahead.

On Bianca, edit `sync.conf`:

```
gate_mode = allowlist
```

and re-run the dry run with `doc/allowlist.tsv` still empty.

```
gate_mode = allowlist   (detectors AND default-deny allowlist)

AHEAD OF BASELINE (6 file(s))
   INCLUDE              CODE-CHANGED   analysis/01_plsda_mixomics.R
   INCLUDE              CODE-CHANGED   doc/sensitivity_overrides.tsv
   WITHHELD             RESULT-NEW     results/model_summary.txt
   WITHHELD             RESULT-NEW     results/plsda_scores.png
   WITHHELD             RESULT-NEW     results/tuning_note.txt
   WITHHELD             RESULT-NEW     results/vip_table.tsv

WITHHELD -- these stay on Bianca:
   results/model_summary.txt
      the allowlist (doc/allowlist.tsv) is empty or absent, so nothing is admitted. That is default-deny working, not a fault -- write rules, or run gate_mode = review until this project knows what it emits.
   … (the same sentence, repeated verbatim under each of the four)

  include 2   withheld 4   withheld-unnameable 0   gone 0
```

That elision is doing real work: the sentence is printed **once per withheld
file**, unwrapped, so what you actually see is the same long line four times
over. It reads considerably better in this tutorial than it does on screen.

One thing about that sentence is worth knowing before you trust it. It used to
say "empty **or absent**" — one branch covering both, byte-identical, so a
mistyped `allowlist` path in `sync.conf` read as "default-deny working, not a
fault" exactly like a deliberately empty file. **Fixed 2026-11-15:** the two
cases now differ. An *absent* file says "is absent -- the file does not exist",
and, because a missing file is usually a misconfiguration, points at the
`allowlist` path in `sync.conf` instead of reassuring you it is not a fault; an
*empty* file says "is empty -- it holds no rules". **If you see the absent
message, check the path in `sync.conf` is right before concluding anything.**
(The block above was captured before this fix and still shows the old single
sentence — it is re-captured with the rest of the tutorial, T-31.)

**Everything in `results/` is now withheld, including the two files that
travelled a moment ago and the one you remediated.** Nothing was flagged. Nothing
needed to be. Under default-deny a file leaves only if a rule **admits** it, never
because no rule forbade it.

That is the difference between the two modes, experienced rather than read:

| mode | what it means |
|---|---|
| `review` | the detectors run. Anything they do **not** flag travels, labelled "not flagged, not reviewed" |
| `allowlist` | the detectors run **and** default-deny applies on top: `results/` files must additionally match a positive rule |

**A new project starts at `review` and tightens later.** Shipped as the only
mode, `allowlist` gets widened to `.*` the first time it blocks real work — which
is worse than not having it.

Now write the rules. On Bianca, in `doc/allowlist.tsv` (tabs again):

```
pattern<TAB>rationale<TAB>reviewed_by<TAB>reviewed_on
(^|/)vip_table[.]tsv$<TAB>the top-20 rows of a variable-importance ranking over 100 predictors. No specimen dimension by construction.<TAB>A Participant<TAB>2026-09-05
(^|/)plsda_scores[.]png$<TAB>the score plot. Admitted BY NAME: nothing reads pixels, so a human opens it first.<TAB>A Participant<TAB>2026-09-05
```

**Write the rationale about the file you actually have.** `vip_table.tsv` is not
"one row per predictor" — it is 20 rows out of 100, and 16 of those 20 are
`noise_` columns. The disclosure argument is unaffected, and it is the part that
matters: the table has **no specimen dimension**, so no row can be traced to a
flower, whether there are four rows or a hundred. But a rationale that misstates
what the file contains is a rationale nobody can check, and checking it is the
only thing it is for.

Re-run, and exactly the two intended files come back:

```
   INCLUDE              CODE-CHANGED   doc/allowlist.tsv
   WITHHELD             RESULT-NEW     results/model_summary.txt
   INCLUDE              RESULT-NEW     results/plsda_scores.png
   WITHHELD             RESULT-NEW     results/tuning_note.txt
   INCLUDE              RESULT-NEW     results/vip_table.tsv

  include 5   withheld 2   withheld-unnameable 0   gone 0
```

**Seven files are ahead now, not six**, and the new one is `doc/allowlist.tsv`
itself. It is a tracked file in `doc/`, so editing it on Bianca makes it a
`CODE-CHANGED` include — exactly the structural point already made about
`doc/sensitivity_overrides.tsv`. Policy is data, and data in a tracked directory
travels and is diffed like anything else.

> **You have just edited a `doc/` file on Bianca, and `doc/` is a push
> directory.** That is the "never edit the same tracked file on both hosts" rule
> from step 7, approached from the other side — and it has a measured
> consequence. If you go straight on to step 10 without bringing this file home,
> the inbound push builds its candidate manifest from the **workstation's** tree,
> so the new epoch-3 baseline records the workstation's *empty* `doc/allowlist.tsv`
> while Bianca holds your two-row version. From then on `Rscript
> src/sync_check.R verify` on Bianca exits 1 with `~ DIFFER doc/allowlist.tsv`,
> and `move.sh` never says `DRIFT` because the file was never in the payload.
>
> **The fix is one extra round trip**, and since D21 the round trip closes
> itself: run `postrun.R --pack` again after this step, carry the bundle down,
> and `Rscript src/stage_review.R --apply` places `doc/allowlist.tsv` into the
> workstation's `doc/` as an `UPDATE`. Do it before you pack cycle 2.
> Alternatively — and this is the better habit — write the two rows on the
> **workstation** in the first place and let them travel in with cycle 2. You lose
> nothing except the chance to watch the default-deny screen change in place.

Check yourself against `scenario/iris/reference/allowlist.tsv` — and read its
header, which argues the figure rule out at length. In short: `[.]png$` would
admit **every figure this project will ever write, sight unseen**, and the score
plot is precisely the file that caveat is about. Naming the one figure does not
make it safe; it bounds the admission to a figure a human has actually opened,
and makes the next figure a new row rather than a free ride.

### Two things to notice, both deliberate

**`model_summary.txt` is still withheld — and you remediated it.** No detector
flags it any more. Under default-deny, *"nothing objected"* is not *"a rule
admits it"*, and that gap is the whole lesson of this step. If you decide it may
go, that is a row you write and sign.

**`tuning_note.txt` needs both its override and an admission.** An override is
keyed on `(path, rule)` — it clears the gate it **names** and no other. So the
`content:M2` override you wrote at step 6 does not satisfy default-deny. The
right instrument here is a *second* overrides row with `rule = allowlist`, pinned
to the same bytes, rather than a pattern: a pattern would admit every future file
of that shape unreviewed.

**A file must satisfy every gate that applies to it. Clearing one gate does not
clear a file.**

An engine note, measured rather than assumed: an **allowlist** pattern is matched
with R's default regex engine, not PCRE. Lookarounds do not compile — a row
carrying one is dropped with a warning and admits nothing. It fails closed, but
it is not what you meant to write. Stick to character classes, alternation and
anchors. (Identifier shapes *are* PCRE. The two files differ.)

---

## Using this for real work

**For this rehearsal you worked inside a clone of this repository, and that was
harmless.** No real data, no real identifier shapes, nothing to disclose.

**It is not the answer for a real project, and the reason is specific.**

If a real project is a clone of this repository, then that project's real
`doc/identifiers.tsv` — its cohort's actual ID format — sits in a working tree
whose `origin` is a shared NBIS GitHub remote. That is the one channel the gate
cannot watch: it defeats the identifier gate not by getting past it, but by
publishing the thing that configures it. It needs one absent-minded `git push`.

The same applies to `doc/allowlist.tsv`, and to `doc/FILE_MANIFEST.tsv` — the
baseline is a list of every tracked path, and a path can itself be disclosive.
That is exactly what the name gate is for; if your paths do not clear it, they do
not belong in a shared git remote either.

**The standing answer is `install.sh`, and it is not built yet.** It will copy
the tooling and an *empty* policy set into a separate project root, so your real
policy files live in your project and never in a repository whose origin is
shared. Until it exists:

- copy `src/`, `sync.conf` and the `doc/` templates into your own project root by
  hand, rather than cloning;
- if you do clone, **remove the remote**, and check `git remote -v` before you
  ever push;
- fill in `doc/identifiers.tsv` **after** you have made sure of that, never
  before.

And do not copy identifier shapes or allowlist rules from any other project,
including this one. An empty file that warns on every run is safer than a
borrowed one that reassures.

## Reference

### Every command in this tutorial

| where | command | what it does |
|---|---|---|
| both | `Rscript src/preflight.R` | readiness, one screen; names the resolved wharf. Writes nothing |
| Bianca | `Rscript src/sync_check.R write --bootstrap --allow-empty=analysis,results` | author epoch 1. **First baseline only** |
| Bianca | `Rscript src/sync_check.R write` | advance the baseline. Refuses on a name-gate or denylist failure |
| both | `Rscript src/sync_check.R verify` | does the tree still match the baseline? |
| local | `Rscript src/pack_transfer.R` / `--pack` | build an inbound bundle. Dry run is the default |
| Bianca | `bash <wharf>/to_bianca/<id>/move.sh` / `--apply` | place it. Dry run is the default |
| Bianca | `Rscript src/postrun.R` / `--pack` | the outbound gate. Dry run is the default. With nothing to send, `--pack` builds a **baseline-only** bundle, which is how Bianca's baseline goes home after a push (D27) |
| local | `Rscript src/stage_review.R` / `--apply` | verify the review bundle, then archive **and place** it. `NEW`/`UPDATE`/`ALREADY`/`DRIFT` against the baseline; a local edit is never clobbered. Then **installs Bianca's baseline** from the bundle when it is newer (D26) |

### The three policy files

All three are **per project** and all three ship **empty**.

| file | what it is | empty means |
|---|---|---|
| `doc/identifiers.tsv` | the M1 identifier shapes for *your* study | M1 never fires. `postrun` refuses if the file is **absent**; warns if it is present and empty |
| `doc/allowlist.tsv` | what may leave under `gate_mode = allowlist` | nothing is admitted |
| `doc/sensitivity_overrides.tsv` | reviewed exceptions, hash-pinned | no override is in force. This is the right starting state |

### Where to read further

| | |
|---|---|
| `doc/THREAT_MODEL.md` | what the gates do and do not claim. Short, and specific about what is *not* claimed |
| `doc/DECISIONS.md` | why the protocol is shaped this way, each entry with the alternative it rejected |
| `doc/IRIS_SCENARIO.md` | the design behind this scenario, and the reasoning for every choice in it |
| `sync.conf` | every setting, explained where it is defined |
| `scenario/iris/reference/` | the answers to steps 2 and 9. Check yourself against them; do not copy from them |

The scripts themselves are worth reading. The four misplaced writes in
`01_plsda_mixomics.R` each carry a comment saying **THIS WRITE IS DELIBERATELY
WRONG; SEE THE GATE MAP**, so that a helpful reader does not correct them and
quietly remove the exercise. The two `content:M2` writes carry their own comments
explaining why one is a rewording job and the other is the genuine override case.
