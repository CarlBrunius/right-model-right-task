# The iris scenario — design

**Status: BUILT 2026-09-05, and its data model revised the same day.** Designed
2026-09-04 for the HaCathon on 2026-09-07.
Read `CLAUDE.md` for the working constraints, `doc/DECISIONS.md` for why the
protocol is shaped the way it is (the scenario's own decisions are D14–D20 and the
amendment to D6), and `doc/HANDOVER.md` for what remains.

**What was built, all of it verified by running it:**

| | |
|---|---|
| `scenario/iris/cycle1/00_make_specimens.R` | deterministic generator, base R only, writes `data_raw/specimens.tsv` — **150 × 103**: four measurements, **96 pure-noise predictors**, plus `specimen`, `site` and `Species` |
| `scenario/iris/cycle1/01_plsda_mixomics.R` | the naive fit, over all **100** predictors; writes the eight gate-map artifacts |
| `scenario/iris/cycle2/02_plsda_muvr2.R` | repeated double CV over the same 100 predictors; splits its output across `results/` and `results_sensitive/` (D19) |
| `scenario/iris/reference/` | the two policy files as *reference answers*, labelled as examples (D14) |
| `scenario/iris/README.md` | **the tutorial** — the operator-facing half |
| `src/tests/test_iris_scenario.R` | 82 assertions, every one watched failing against a deliberately broken variant |

Two defects the design surfaced in the tool were fixed first: D18
(`sensitive_dir` as a list, 2026-09-04) and the `write`-path name gate, recorded
below under *A finding this design walked into* (2026-09-05).

**The operator-facing half now lives in `scenario/iris/README.md`**, and that is
where a participant should be sent. What stays here is the **rationale**: why each
artifact exists, why each remedy is the remedy, and what was measured. Where the
two disagree the tutorial is right about *what happens on screen* — it was written
against a full rehearsal — and this document is right about *why*. Keeping the
console transcripts in one place is deliberate; two copies of a quoted refusal
drift the first time the wording changes.

**One qualification on that precedence, `[revised 2026-09-05]`, learned by
watching it fail.** "The tutorial is right about the screen" holds for *tool*
output — refusals, verdicts, footers — which changes only when the tool changes.
It does **not** extend to model numbers. Those move whenever the data model, the
seed, `ncomp`, the distance or `nRep` moves, and when the predictor count changed
the tutorial was left quoting a resubstitution accuracy the scripts no longer
produce. **The scripts are the authority for any number a model computed**; both
documents quote them, and both go stale the moment a script changes. Neither is
checked by the suite — see *The gap this leaves* under *Testing*.

**Corrected 2026-09-05 against what the code actually does.** Building the
scenario meant running every claim in this document rather than reading it off the
source, and several claims did not survive that. They are fixed in place and
marked — **`[corrected 2026-09-05]`** where the document was wrong,
**`[added 2026-09-05]`** where it was silent about something load-bearing, and
**`[updated 2026-09-05]`** where it was merely out of date — so a reader who
remembers the old wording can see it changed. The general shape of the error is
worth knowing: nearly every one was a true *statement* attached to the wrong
*mechanism*, which is the kind of mistake that survives review and then teaches
the wrong lesson to someone who cannot check it.

**Revised 2026-09-05, because the design's central claim was measured and did not
hold.** The scenario was built on plain `iris` — four predictors — and on four
strong predictors over 150 rows a model has nothing to overfit, so the gap cycle 2
exists to expose came out at **1.3 points**: two flowers, inside what a change of
seed moves, and able to land the wrong way round. `data_raw/specimens.tsv` now
carries **96 pure-noise columns** beside the four measurements, and the same
comparison gives **11.3 points**. The decision, its rejected alternative and the
measured evidence are **D20**; the design reasoning is under *Why the predictors
are four measurements and ninety-six noise columns* below. Passages this revision
changed are marked **`[revised 2026-09-05]`**, and every model number quoted in
this document was **re-measured against the shipped scripts after the change**
rather than carried over.

**What remains is the rehearsal on Bianca, and only the operator can do it.** The
whole arc — both legs, all twelve steps, both `gate_mode` settings — has now been
walked end to end on two synthetic project roots under R 4.6.1 with locally
installed `mixOmics` 6.36.0 and `MUVR2` 0.1.0, and every console block quoted here
and in the tutorial was captured from that walk. What that cannot establish is
anything that depends on the host: Bianca's R, its `R_packages/4.3.1` module and
the `MUVR2` inside it, Lustre's timing, and `move.sh` under bash 4.2. Verdicts and
rules do not depend on any of that; quoted diagnostics and quoted package numbers
do. `CLAUDE.md` is explicit that the tooling is not driven on Bianca from a script
or an agent, so this is an operator task by design rather than an omission. See
`doc/HANDOVER.md`.

---

## What it is for

Three jobs, in order of why they matter:

1. **Exercise the return leg for real.** `postrun.R` and `stage_review.R` are
   covered mechanically — `src/tests/test_roundtrip.R` drives both across two
   fake project roots — but no bundle has ever come out of Bianca. That is the
   direction where disclosure is possible, so it is the direction that should not
   be first exercised in anger.
2. **Make the gates visible.** A demo where everything passes teaches nothing.
   Every gate fires here, on an artifact a real PLS-DA actually produces, and the
   participant resolves each one the way it is meant to be resolved — which is
   not always with an override.
3. **Be runnable by someone with no data of their own.** `datasets::iris` is in
   every R installation, so the scenario needs no data files, no downloads, and
   no network on either host.

## What ships, and what does not

`doc/identifiers.tsv` and `doc/allowlist.tsv` **ship empty**, in this repository
and in every copy of it. That is D9, and it is the constraint the rest of this
design is built around.

So the scenario does **not** ship policy. The tutorial has the participant
*write* the M1 shape and the allowlist rows by hand, and that is the exercise
rather than a chore standing in front of it: writing an identifier shape is the
one step of setup nobody can do on your behalf, and a participant who has done it
once for iris has done it once before doing it for their cohort.

The reference answers live in `scenario/iris/reference/`, carrying the same
warning `src/tests/fixtures/identifiers.tsv` already carries — an example that
exists to exercise the matcher, never to be copied into a real project.

| | ships in the repo | generated on Bianca |
|---|---|---|
| analysis scripts | yes, `scenario/iris/cycle1/`, `cycle2/` | — |
| tutorial | yes, `scenario/iris/README.md` | — |
| reference policy rows | yes, `scenario/iris/reference/`, labelled as an example | — |
| the participant's live policy | **no** — ships empty, written by hand | — |
| simulated raw data | **no** | `data_raw/specimens.tsv` |
| individual-level results | **no** | `results_sensitive/` |
| shareable results | **no** | `results/` |

## Layout

```
scenario/iris/
  README.md                 the tutorial
  cycle1/                   copied into analysis/ for the FIRST push
    00_make_specimens.R     data(iris) -> data_raw/specimens.tsv
    01_plsda_mixomics.R     the naive fit
  cycle2/                   copied into analysis/ LATER, for the second push
    02_plsda_muvr2.R        repeated double CV
  reference/
    identifiers.tsv         the shape the participant should end up with
    allowlist.tsv           the rules the participant should end up with
```

`00_` rather than `01_` because it is **pre-analysis**, not analysis: it stands in
for the step where raw data arrives, and no result depends on it having been an
analytical choice.

The split into `cycle1/` and `cycle2/` is load-bearing, not tidiness. `02_` must
**not** travel in the first bundle: the second cycle exists to simulate a script
developed locally *after* the first exchange, so that the inbound leg is exercised
against an advanced baseline with a genuinely new file. Shipping all three
scripts in one directory invites a participant to copy them all at once and lose
the whole second half of the lesson. Separate directories make that mistake
harder than doing it right.

`scenario/` is a top-level directory **outside `track_dirs`**. Verified rather
than assumed: `list_tracked()` in `src/sync_check.R` walks `TRACK_DIRS` only, so
`scenario/` is never hashed, never enters a baseline, never travels in a bundle,
and is never reported as UNTRACKED. It is in git; it is invisible to the
protocol.

The participant's own copy of the scripts lands in `analysis/`, which *is* a push
directory — so their first act is to send the analysis to Bianca through the
normal inbound leg. The scenario teaches the inbound leg by using it, not by
describing it.

## The data, and the three trees it lands in

`analysis/00_make_specimens.R` runs **on Bianca** and writes exactly one file:
`data_raw/specimens.tsv` — the 150 iris rows, each given a synthetic specimen
code and a synthetic `site` label, with **96 synthetic pure-noise predictors**
attached. `[revised 2026-09-05]` That is 150 × 103: 100 predictor columns (the
four measurements, then the noise block, contiguous), `specimen`, `site`, and
`Species` last. Nothing else. It is pre-analysis, so it produces no results of any
kind. *Why* the noise columns are there is a decision with a rejected
alternative — see below, and D20.

`data_raw/` stands in for **regulated source data as it arrives**. It is not
`results_sensitive/`, and the distinction is the scenario's model of how a real
project is laid out:

| tree | what belongs in it | tracked? |
|---|---|---|
| `data_raw/` | raw data as received. Never derived, never edited | no — a `sensitive_dir`, gitignored |
| `results_sensitive/` | derived output that must not travel **by default**: per-specimen tables, the model fit, MUVR2's per-specimen plot, metadata on misclassified specimens, and any breakdown stratified below `small_cell` (D19) | no — a `sensitive_dir`, gitignored |
| `results/` | output intended to be shareable, and therefore gated | **yes** |

Both untracked trees are named in `sensitive_dir`, so both are invisible to the
protocol — `list_tracked()` walks `track_dirs` only, and `config.R` refuses a
`sensitive_dir` entry that is also tracked — and both are already in
`.gitignore`. Neither can travel and neither can enter a baseline, and either
holding anything makes this host the sensitive-tree owner.

**This originally forced an awkward dependency, and the tool was fixed instead.**
The host roles are decided by the sensitive tree being **non-empty** —
`.assert_baseline_author()` in `sync_check.R` and `.is_outbound_host()` in
`postrun.R` both test it, and `write` has a `--bootstrap` escape while
`postrun --pack` has **none**. When `sensitive_dir` was a single scalar defaulting
to `results_sensitive`, moving the specimen table to `data_raw/` left the
configured tree empty, so Bianca would not have been recognised as the owner
until some later script happened to write individual-level output.

That was a defect in the tool, not a constraint on the scenario: a real project
that keeps raw data in `data_raw/` and emits only aggregates to `results/` could
**never** pack an outbound bundle, on a host that plainly holds regulated data.
Fixed on 2026-09-04 — `sensitive_dir` is now a **list**, defaulting to `data_raw`,
and the role is "any of these trees holds something". See D18.

So the scenario sets `sensitive_dir = data_raw results_sensitive`, and the host
role is correct as soon as `00_` has written the specimen table — with no
`--bootstrap`, and nothing planted in a directory purely to satisfy a check.

`results_sensitive/` is therefore **empty for most of cycle 1**, which is correct:
nothing individual-level has been derived yet. It is first created by the
operator's own `mv` at step 6 and ends cycle 1 holding **four** files
`[revised 2026-09-05]` — the model fit, the two per-specimen artifacts and the
per-site table D19 sends there — and is then properly populated by MUVR2 in cycle
2, which brings it to eight. That ordering is worth preserving in the tutorial:
the tree earns its contents by the operator deciding what belongs there, rather
than being pre-seeded.

Other details of the generator:

- The specimen code is `IRIS-SPC-0001` … `IRIS-SPC-0150`, assigned in a shuffled
  order under a stated seed, with the RNG state saved and restored so the script
  has no side effect on a session that sourced it.
- `site` exists for one reason, stated in the script: **site C has 3 specimens**.
  See D15 below. Measured on the shipped seed, the realised tally is
  A 62, B 55, C 3, D 30 — and it is *allocated from a fixed table*, not drawn, so
  those four numbers are a property of the script rather than of the run.
- **`[revised 2026-09-05]`** the 96 noise columns are `N(0, 1)`, drawn without
  reference to `Species`, written to 3 decimal places and named
  `noise_001` … `noise_096`. They are drawn *after* the specimen shuffle and the
  site allocation, so those two consume the RNG stream exactly as they did before
  the columns existed. The rounding is not cosmetic: content identity in this
  protocol is the sha256 of raw bytes, and an unrounded double is the one column
  here that could plausibly hash differently on Bianca than on a workstation.

Nothing sensitive-shaped is ever committed.

### `[revised 2026-09-05]` Why the predictors are four measurements and ninety-six noise columns

The scenario's central claim is that cycle 1's in-sample accuracy is optimistic
and that cycle 2's repeated double cross-validation shows by how much. **On plain
`iris` that claim is false.** Measured, not argued — both rows below come from
running the shipped scripts at their own settings on the shipped seed, the second
row on the table `00_make_specimens.R` writes today and the first on the same
table with the noise block dropped:

| predictors | resubstitution (cycle 1) | rdCV (cycle 2) | gap |
|---|---|---|---|
| the four measurements, p = 4 | 0.8133 — 28 of 150 wrong | 0.8000 — 30 of 150 wrong | **1.3 points** |
| plus 96 noise columns, p = 100 | 0.9333 — 10 of 150 wrong | 0.8200 — 27 of 150 wrong | **11.3 points** |

Twenty-eight misclassified against thirty is not a demonstration. It is two
flowers; it is inside what a change of seed moves; and it can come out the wrong
way round — which is exactly why the previous revision of this document had to
retreat to *"the lesson survives the direction"* (still true, and still worth
saying, but a retreat). Four strong predictors over 150 rows leave a model nothing
to overfit, so cycle 2 has nothing to reveal and the reader is asked to take the
lesson on faith.

Two things appear only at p = 100, and both are worth more than the headline gap:

- **`MUVR2`'s variable selection is vacuous at p = 4.** It returns `nVar` 4 / 4 / 4
  for its min, mid and max models — every column, which is not a selection at all.
  At p = 100 it returns 9 / 12 / 17, and **five of the nine the min model keeps
  are noise**. Nobody has to *infer* that those five are spurious — there was
  nothing in them to find, by construction. That is the
  cleanest statement of what selection costs at this sample size the scenario can
  make, and plain `iris` cannot make it at all.
- **Cycle 1's VIP table tells the truth about itself.** `results/vip_table.tsv` is
  the top 20 of 100 and **16 of its 20 rows are noise**; 8 of the 96 noise columns
  clear the conventional VIP-of-1 threshold in-sample, and `noise_049` clears it
  on component 1 (1.293). Said precisely, because the overclaim is tempting: on
  this seed the four measurements hold ranks 1–4 and **no noise column outranks a
  real predictor.** The lesson is the milder and still useful one — an in-sample
  ranking puts pure noise within sight of a petal measurement. Any text claiming
  noise *beats* a real predictor here is false on this seed.

`n = 150` with 100 columns of which four carry signal is also the regime an omics
audience actually works in, which is the other reason to prefer it.

**The rejected alternative was to keep plain `iris` and soften the claim** —
teach only "an in-sample number is not an estimate", and let the gap be whatever
it is. That is honest and it is what the previous revision did. It was rejected
because the scenario then demonstrates nothing it could not have asserted, and a
demonstration whose sign can flip in front of an audience is a liability on the
morning it flips. See D20.

**This does not weaken D15.** No gate demonstration reads the noise columns. The
M2 findings fire from the constructed site sizes and from constructed component
counts — `site` is allocated from a fixed table, cycle 1's `ncomp` is a constant,
cycle 2's is capped below `small_cell` with a blocking assertion — never from how
a model behaves. Checked rather than asserted, twice over: the eight
verdict/rule/`needs` triples were compared before and against after the change and
came out identical, and re-running the real `name_gate()` and `content_gate()`
over the artifacts the p = 100 script writes today reproduces the gate map above
finding for finding — `vip_table.tsv` still silent on both gates in its new
20-of-100 shape, `model_summary.txt` still tripping `content:M2` on the
constructed `n=3` and on nothing else. Delete every noise column and the whole
gate map would fire exactly as it does now, while the scenario stopped teaching
anything about optimism.

**The cost, stated rather than buried.** Measured on the shipped seed: the
specimen table is 100,824 bytes and cycle 1's `plsda_fit.rds` is 160,808 — both
much larger than their p = 4 predecessors, and neither remotely a problem at this
scale. Worth knowing before someone assumes the generator is broken. The
generator prints the file size on every run, so a drift is visible without
anyone going to look.

## Methodological manifest

The scenario produces figures and tables that people will read, so it gets the
same floor as real analytical work.

- **Domain.** Multivariate classification of three iris species from **100
  predictors** `[revised 2026-09-05]` — the four morphometric measurements of
  `datasets::iris` and 96 synthetic `N(0, 1)` columns — with synthetic specimen
  and site metadata attached. The noise columns are part of the design, not
  padding: see *Why the predictors are four measurements and ninety-six noise
  columns*, and D20.
- **Estimand, and its status.** None inferential. This is **illustrative and
  exploratory**; it supports no scientific claim, and since 96 of the 100
  predictors are invented outright, nothing here is evidence about irises either.
  Cycle 1 deliberately reports a *resubstitution* (in-sample) classification and
  says so in its own output, so the number cannot be quoted as performance. Cycle
  2 replaces it with an honest estimate.
- **Multiplicity.** No hypothesis testing, so no testing family and no error
  criterion. VIP is a descriptive ranking, not inference, and the tutorial says
  so where it prints one. `[revised 2026-09-05]` With 96 noise columns in the
  ranking that stops being a formality: 8 of them clear the conventional VIP-of-1
  threshold in-sample, and none of the 8 means anything.
- **The class-assignment rule is pinned, and the pin is part of the result.**
  `[revised 2026-09-05]` See *The pinned distance* below. Cycle 1 fixes
  `dist = "max.dist"` rather than taking a default, because which of mixOmics'
  three distances is used moves the headline number by more than the effect the
  scenario is teaching about.
- **Confounding.** Nothing is adjusted for. `site` is synthetic metadata used
  only to create a small stratum and is deliberately **not** a predictor; the
  Table-2 fallacy does not arise because no coefficient is interpreted.
- **Missingness.** None. `iris` is complete; no imputation, so no mechanism to
  declare.
- **Sample normalization vs feature transformation.** These are morphometric
  measurements in centimetres, not compositions: **no CLR, no log, no
  sample-level normalization.** Feature-level scaling is mixOmics' centering and
  unit-variance scaling, and in cycle 2 it is fitted **inside** the resampling.
  Stated rather than defaulted.

The gap between the two cycles is a leakage-and-optimism lesson, and it is
deliberate. Cycle 1's accuracy is optimistic for reasons an omics audience meets
constantly: it is in-sample, its scaling saw every row, and **it is fitted on 100
predictors of which 96 are noise, which is what gives the first two something to
bite on** `[revised 2026-09-05]`. Cycle 2 fixes all three — it holds out what it
scores, and it fits the scaling *and* the variable selection inside the
resampling. Cycle 1's output must label its own number as optimistic, because an
unlabelled number in a tutorial gets copied.

### `[revised 2026-09-05]` The pinned distance, and the spread that makes pinning necessary

`mixOmics::predict()` turns predicted dummy responses into a class through a
**distance**, and it offers three. Which one is used is a *display* choice: it
changes no fit, only the label attached to each row. Measured on the shipped
specimen table, at both cycles' own settings:

| | `max.dist` | `centroids.dist` | `mahalanobis.dist` | spread |
|---|---|---|---|---|
| p = 4, `ncomp` = 2 | 0.8133 | 0.8600 | 0.9267 | **11.3 pts** |
| p = 4, `ncomp` = 3 | 0.8467 | 0.8733 | 0.9667 | **12.0 pts** |
| p = 100, `ncomp` = 2 *(shipped)* | **0.9333** | 0.9533 | 0.9133 | 4.0 pts |
| p = 100, `ncomp` = 3 | 0.9867 | 0.9933 | 0.9800 | 1.3 pts |

On plain `iris` a display choice was worth **12 points** — more than the entire
optimism gap the scenario exists to expose. Left unpinned, most of what a reader
would have read as "cycle 1 was optimistic" would have been metric choice.
`01_plsda_mixomics.R` therefore names `PRED_DIST <- "max.dist"` as a constant,
with the spread in the comment beside it, and `results/model_summary.txt` says on
its face that the rule was pinned rather than defaulted.

Three things about that pin are easy to get wrong, so they are stated here in the
form that survived measurement:

- **"`max.dist` is the least flattering" is FALSE**, and no document should say
  it. At the shipped configuration `mahalanobis.dist` comes out 2.0 points
  *below* it. The ordering of the three is not stable across `ncomp` or across p.
  The true and sufficient claim is the weaker one: **`max.dist` is never the
  highest at any configuration measured above**, so the gap cycle 2 opens up
  cannot have been manufactured by scoring cycle 1 generously. It is also what
  the script already used before the noise columns arrived, so pinning it records
  an existing choice rather than quietly moving the headline number.
- **The confound is smaller at the shipped p than the p = 4 figure suggests.**
  Over 100 predictors the three distances span 4.0 points at `ncomp` = 2 and 1.3
  at `ncomp` = 3: the noise columns make the in-sample fit so nearly separable
  that the assignment rule almost stops mattering. Four points still justifies a
  pin — but any text claiming *most* of the apparent optimism gap is metric
  choice is false at the shipped configuration, whatever it was at p = 4.
- **The pin cannot be symmetric, and pretending otherwise would be the worse
  error.** Cycle 2's number comes from `MUVR2`'s own internal PLS-DA, which
  exposes no distance argument at all; there is nothing to match. The two numbers
  are therefore **not computed the same way**, and the achievable discipline is
  only "cycle 1 names its rule and does not pick the flattering one". Both scripts
  say so in as many words, and `02_plsda_muvr2.R` carries
  `CYCLE1_DISTANCE <- "max.dist"` and checks it against cycle 1's own
  `model_summary.txt` at the end — as a *diagnostic*, since halting there would
  break a standalone cycle-2 run over something only cycle 1 can fix. **If anyone
  changes cycle 1's distance, that constant and cycle 1's comment must move with
  it**; the check reports the mismatch, it cannot repair it.

**Do not read the `ncomp` = 3 row as an invitation.** It gives a larger gap (16.7
points against cycle 2's 0.8200) and it is not what ships: `ncomp` is fixed at 2
under D15 so that `results/tuning_note.txt` carries the string `n=2`, which is the
scenario's only genuine override case. Choosing the configuration that flatters
the lesson is the same error the pin exists to prevent.

## Cycle 1 — `mixOmics::plsda`, and the gate map

`module load R_packages/4.3.1` on Bianca provides `mixOmics`. **The transfer
tooling deliberately does not need it** — the tutorial has to be blunt about
that, or people will conclude a module load is a prerequisite for the protocol
and carry that belief into a project where it is false.

Every artifact below is one a real PLS-DA workflow produces. None is planted to
trip a gate; the gates fire because this is what the outputs of this analysis
look like.

**Read the table as two halves.** The left half is what the tool tells you. The
right half is what you do about it, and it has *two* columns because almost every
finding needs both: an immediate fix to the file in front of you, and a change to
the script that produced it — or the identical finding returns at every future
exchange.

| artifact | what fires | verdict | ① do this now, on Bianca | ② and fix the producer, once |
|---|---|---|---|---|
| `results/plsda_fit.rds` | denylist — `.rds` in a tracked dir | WITHHELD | `mv results/plsda_fit.rds results_sensitive/` | `saveRDS(fit, "results_sensitive/plsda_fit.rds")` |
| `results/qc_outlier_IRIS-SPC-0042.png` | **M1** on the name — specimen code | withheld **and not named** | `mv` it to `results_sensitive/` | write per-specimen figures to `results_sensitive/` |
| `results/plsda_scores_per_specimen.tsv` | **content:M1** — specimen codes inside a clean-named file | WITHHELD | `mv` it to `results_sensitive/` | write per-specimen scores to `results_sensitive/` |
| `results/site_C_n3_summary.tsv` | **M2** on the name — `_n3_` | withheld **and not named** | **no one-line fix** — see *The per-site summary* below | write the per-site table to `results_sensitive/`; `results/` gets overall performance only (D19) |
| `results/model_summary.txt` | **content:M2** — the string `n=3` | WITHHELD | edit the line: `n=3` → `n<5` | render any count below `small_cell` as `n<5`, never the number |
| `results/tuning_note.txt` | **content:M2** — the string `n=2` | WITHHELD | add a reviewed row to `doc/sensitivity_overrides.tsv` | **nothing** — the output is already correct |
| `results/plsda_scores.png` | nothing — and its contents are **never scanned**, on account of its *extension* `[corrected 2026-09-05]` | INCLUDE | open it and look before the bundle leaves | nothing |
| `results/vip_table.tsv` | nothing | INCLUDE | nothing | nothing |

**`[revised 2026-09-05]` — the eight verdicts did not move when the data model
did.** The eight verdict/rule/`needs` triples were captured before the change and
compared against after: identical, and the 2 unnameable / 4 withheld / 2
travelling arithmetic unchanged. Re-checked again for this revision by running the
real `name_gate()` and `content_gate()` over the artifacts the p = 100 script
writes today: `vip_table.tsv` grew a `rank_of_100` column and 16 rows of noise
names and is still silent on both gates; `model_summary.txt` gained
"150 specimens, 100 predictors" and still trips `content:M2` on the constructed
`n=3` and on nothing else. That is D15 holding: the gate map is a property of the
constructed numbers and the file names, not of the fit.

**Column ② is the half that gets forgotten**, and forgetting it is not a small
cost: the move, the delete and the reword are all hotfixes to a file the script
will recreate byte-identically on its next run, so the same finding greets you at
every exchange until the script changes. `tuning_note.txt` is the only row where
② is genuinely empty — its output was right and the *gate* was the thing that
needed correcting, by a reviewed override.

**Column ① says "on Bianca" because that is where the files are.** Column ② has a
choice of host, and it is the one thing in this table you can get wrong in a way
the tool will punish — see *Where the producer fix goes* below.

**This table belongs in the tutorial, not only here.** It is the single most
useful page of the scenario: a participant can read it before running anything,
predict what the dry run will say, and then check themselves against it.

### "Withheld and not named" — what `WITHHELD-UNNAMEABLE` means

Two verdicts, and the difference is what the **outgoing paperwork** may say.

A plain `WITHHELD` file is **listed**: its path goes into `WITHHELD.tsv` and into
`REVIEW.md` with the reason, because the path itself is clean — only its contents,
or its file type, were the problem.

A `WITHHELD-UNNAMEABLE` file is **counted but never named**. Its path failed the
name gate, so writing that path into anything that crosses would be the very
disclosure the gate exists to prevent (I5: a name discloses through manifests,
journals and a wharf listing even when the file never travels). So the bundle
carries `n_withheld_unnameable = 2` and no paths, `REVIEW.md` explains why it
cannot list them, and the names are printed on the Bianca console and nowhere
else. Their contents are never **scanned** — the gate stops at the name, and
`gate_out()` leaves the branch before the content scan is reached.

**`[corrected 2026-09-05]`** — this document said "never even read", and
`src/name_gate.R` says "never opened or hashed beyond its name". Both are wrong,
measured: `classify_out()` calls `snapshot_rows()`, which content-hashes **every**
tracked file, before `gate_out()` runs at all. The proof is on screen — the dry
run prints a real sha256 of the unnameable file inside its own suggested override
row, so the file was opened and read in full.

Nothing discloses: the hash stays on Bianca and never enters the bundle. But the
promise as stated is not what the code does, and the accurate one is narrower and
still worth having: **the contents are never *interpreted*.** No detector reads
them, so nothing about them can reach a finding, a rule string, or a rationale —
which is the property I5 needs.

It is jargon, and the tutorial should use the plain phrase. The verdict string is
what appears on screen, so it needs explaining once, right here.

### The four kinds of answer, and the two that need explaining

The eight rows are only four kinds of answer, which is what makes "what does the
gate want from me" answerable in general rather than file by file:

| kind | rows | the answer |
|---|---|---|
| **wrong tree** | fit, per-specimen scores, per-specimen figure | it belongs in `results_sensitive/` |
| **wrong output** | per-site summary | a disclosure-control decision, not a file fix |
| **wrong wording** | `model_summary.txt` | the file is right, the sentence is not |
| **right all along** | `tuning_note.txt` | the gate was wrong; record why |

Two of those need more than a line.

**Why the model fit is "wrong tree" and not a dead end.** "The denylist has no
override" reads as "the fit is unusable", and that is a misreading worth heading
off. The denylist applies **inside a tracked directory**; `results_sensitive/` is
not one, so `saveRDS(fit, "results_sensitive/plsda_fit.rds")` is entirely
legitimate and no gate ever sees it. It is also what the tool's own refusal
already tells you — "these belong under one of this project's sensitive trees".
Two questions get conflated here, and separating them is the lesson:

- *"I want the fit kept, just not shipped."* → move it. Done. No override needed,
  because nothing is being released.
- *"I want the fit's information on my laptop."* → you cannot have the object.
  Export a derived aggregate. **This** is the part with no way out.

**Why the per-site summary is "wrong output"** takes a worked example, below. It
is the one row in the table with no mechanical answer, and it is the most valuable
thing in the scenario.

That distinction — surface versus substance — is the general form of the ruling
the originating study recorded against a disclosive spreadsheet sheet name: *the
durable fix is upstream.*

### The per-site summary: the one finding the gate cannot solve for you

Every other row has a mechanical answer — move it, reword it, override it. This
one is a **statistical disclosure control decision**, and the tool can only tell
you that a decision is needed.

Here is what the script writes. Sites A, B and D are ordinary; site C has three
specimens by construction (D15). **`[revised 2026-09-05]`** the right-hand
columns below are the ones the shipped scripts actually produce on the shipped
seed, re-measured for this revision rather than sketched:

```
results/site_C_n3_summary.tsv

site    n     n_correct   accuracy
A       62    56          0.903
B       55    52          0.945
C       3     3           1.000
D       30    29          0.967
```

**Only the left half of that table is guaranteed.** The site sizes and the
filename are constructed: `01_plsda_mixomics.R` derives the name from the
*realised* count and halts if site C is not the unique minimum with 3 members, so
`_n3_` and the M2 hit are certain. `n_correct` and `accuracy` are model outcomes
and will move with any change to the fit — which is D15 applied to this document
rather than only to the code, and the reason the numbers above carry no weight in
the argument that follows.

**And the argument does not need site C's rate to be a leaky one — which is
lucky, because on the shipped seed it is not.** `1.000` has many small-integer
preimages and discloses nothing on its own. Had the model got one of the three
wrong the same cell would read `0.667`, and `0.667` *is* `2/3`: essentially one
small-integer preimage, and it announces the denominator even if you delete the
`n` column entirely. So the *rate* is a leak for some values and not for others —
which is precisely why it cannot be relied on either way, and why the decision
has to be about **whether to stratify at all** rather than about which column to
drop. A participant whose run prints `1.000` has the identical finding in front
of them: the filename and the `n` column still say 3.

**The same fact is disclosed on three separate surfaces**, and only the first is
what the gate caught:

1. the **filename** says `n3` — this is the M2 hit;
2. the **`n` column** says `3`;
3. the **accuracy** column would say `0.667` for any run that missed one of the
   three, and `0.667` *is* `2/3`. A rate over a small denominator is a third
   surface whatever value it happens to take this time.

**Now the tempting fix, and why it is the trap.** Rename the file to
`site_summary.tsv` and M2 no longer matches the name. Demonstrated rather than
argued — a throwaway probe ran the renamed file through both gates:

| file | name gate | content gate |
|---|---|---|
| `site_C_n3_summary.tsv` as produced | **FIRES** (`M2:small_count`) | silent |
| `site_summary.tsv`, contents unchanged | **silent** | **silent** |

The rename gets it past **both** gates with the disclosure completely intact. No
detector says anything, and under `gate_mode = review` the file travels: site C's
three specimens leave with an accuracy that reconstructs its size. This is the
demonstrated recall gap from *What M2 is actually asking* meeting a real file: a
bare count in a TSV column has no `n=` marker and no keyword, so nothing matches
it.

**`[corrected 2026-09-05]` — "the file travels" needs its `gate_mode`.** Under
`allowlist`, which is the built-in default and the mode the tutorial switches to
at step 9, the renamed file is `WITHHELD` with rule `default-deny`. That does not
rescue the trap and it is not the gate catching the disclosure — nothing saw it;
the file simply was not admitted. A participant who then writes the natural
`_summary[.]tsv$` allowlist rule re-opens it in one line, which is the argument in
*Why not an allowlist rule* below arriving a step later. The distinction matters
at step 9, where a participant watching for the trap to fire would otherwise
conclude this section is wrong.

**And I was wrong to suggest "report a rate" earlier in this design.** A rate
does not solve it — a rate *is* the leak, when the denominator is small enough
that few fractions produce it. `0.667` has essentially one small-integer
preimage. If a rate is reported for a small group at all, it has to be coarsened
(a band such as "≥ 50%") or it discloses as surely as the count did.

**The three answers that do work**, with their costs:

1. **Suppress the stratum.** Emit per-site rows only for sites with
   `n >= small_cell`. Site C simply is not there. *The catch nobody remembers:* if
   the same file — or any other travelling file — reports an overall `n`, site C
   is recoverable by subtraction, `150 − 62 − 55 − 30 = 3`. Primary suppression
   without secondary suppression is not suppression. Either drop the total too, or
   suppress a second stratum.
2. **Pool the small strata.** Combine everything below `small_cell` into one
   "other" row. Clean when there are several small sites; here there is exactly
   one, so "other" would itself be 3 and pooling means merging C into a named
   site — which silently changes what that row means. State that in the output or
   do not do it.
3. **Do not stratify the shareable output at all, and keep the breakdown
   sensitive.** `results/` gets overall performance; `results_sensitive/` gets the
   full per-site table including site C. **DECIDED 2026-09-04 — this is what the
   scenario does.** It is exactly what an individual-level tree is for: "is site C
   different from the others in any way that matters" is a legitimate and
   interesting question, and the place to ask it is the host that never sends.
   See D19.

#### If the per-site table is later reviewed and deemed releasable

It might be. Nothing about option 3 says the table is forever unshareable — only
that it does not travel *by default*, unreviewed, because a script wrote it to a
tracked directory. When a human has looked at it and decided it may go, there are
three ways to act on that, and they are not equivalent:

| how | what it leaves behind | verdict |
|---|---|---|
| copy it into `results/` and add a **reviewed override row** | a reviewer, a date, a rationale, a hash pin, and a line in `REVIEW.md` | **this is the one** |
| add an **allowlist pattern** for it | a pattern that admits *this and every future file of the same shape*, unreviewed | wrong instrument |
| **carry it out of Bianca by hand** | nothing | pragmatic, and the cost is the record |

**The override is the sanctioned version of exactly that pragmatism**, and it is
what D8 exists for: "a decision without a reason is not one." The hash pin is the
part that makes it better than hand-carrying rather than merely more official —
regenerate the table and the override stops applying, so a *changed* table is
re-reviewed instead of inheriting a ruling made about different numbers. It also
surfaces in `REVIEW.md` under "travelled under a manual override … If you are
checking anything in this bundle, check these first."

**Why not an allowlist rule.** An allowlist pattern is a statement about a
*class* of file. `site_.*_summary[.]tsv` would admit next month's per-site table
too, including one for a site that has since dropped to two specimens. Reviewing
one file and admitting a shape are different acts; the override says the first,
the allowlist says the second.

**On hand-carrying, fairly.** Nothing forbids it — this is World A, the operator
is trusted, and for a genuinely one-off file it is a judgement call rather than a
violation. Two things are worth knowing before making it, and neither is about
the gates being clever:

- Since the table lives in `results_sensitive/`, which is untracked, hand-carrying
  it causes **no baseline divergence at all** — the objection that applies to
  hand-carrying a *tracked* script does not apply here. That is a real difference
  and it is why this is a reasonable question rather than a bad idea.
- What is lost is the **record**: no reviewer, no date, no reason, no hash, and
  nothing in any journal. In six months the file exists on a laptop and nobody
  can say who released it or why. That is the whole reason D8 made the override a
  tracked file instead of a flag.

So: hand-carry if the alternative is not doing the work, but the override costs
one line and answers the question a future reader will actually ask.

**Why this row is the one to dwell on.** The other seven teach you to operate the
tool. This one teaches the thing the tool exists to support and cannot replace: a
human deciding what may be disclosed. It is D2 made concrete — the gates screen,
they do not prove — and unlike the caveats in `REVIEW.md`, it is a case a
participant can watch pass through cleanly and still be wrong.

### Where the producer fix goes: pick ONE host

Column ② edits `analysis/01_plsda_mixomics.R`. There are two legitimate places to
make that edit, and the only rule is:

> **Fix it on Bianca in cycle 1, OR on local in cycle 2. Never both.**

Both work. They differ in what the tool then shows you, which makes the choice
worth understanding rather than just obeying.

**Option A — fix it on Bianca, right after the move (recommended).** You are
already there, looking at the finding, with the file open. This is the intuitive
place and it is fully supported: `postrun.R`'s header says so explicitly —

> `analysis/ src/ doc/` are code and documentation, not data, so they face gates
> 1 and 2 but not 3. **A Bianca-side edit to them is unusual (local authors those)
> and is reported prominently** rather than quietly bundled.

The edit classifies as **`CODE-CHANGED`**, is name- and content-gated but *not*
subject to the outbound allowlist, and travels home in the same review bundle as
the results. On local it lands in `archive/review_incoming/<bid>/files/analysis/…`
and `stage_review.R` flags it `DIFFERS from here`; you copy it into the tracked
tree, which is precisely what that tool's closing message asks for — "copy across
what you accept and push it back in the normal way".

Recommended because it needs no memory: the fix happens while the finding is in
front of you, rather than being carried in your head to the next session on
another machine. It also exercises `CODE-CHANGED` and the human reintegration
step, which nothing else in the scenario reaches.

**Option B — fix it on local at the start of cycle 2.** Equally valid, and the
more orthodox reading of the protocol's asymmetry (local authors `analysis/`, code
travels *in*). The cost is that the finding stays unfixed across one whole
exchange, and you have to remember it.

**Why never both.** These are the same file. Edit it on Bianca *and* on local and
the two hosts hold different bytes for one tracked path — so the next push finds
the destination differs from the agreed baseline and reports **DRIFT**: skipped,
never merged, never clobbered, resolvable only by a deliberate
`--force=analysis/01_plsda_mixomics.R`. That is the protocol working exactly as
designed, and it is also an afternoon spent working out which version you wanted.
If it happens: accept one host's version, discard the other, and carry on.

**And do not carry the script out of Bianca by hand.** Technically trivial, and
the one thing to avoid — not because an analysis script is risky, but because the
outbound gate is the only thing that inspects what leaves the secure host, and a
hand-copied file has been inspected by nobody. It also leaves no journal entry and
no bundle, so the baselines diverge with no record of why. The normal leg costs
one `postrun` and one `stage_review` and gives you a hash verification, a
`REVIEW.md` and a record. Hand-carrying is the mistake channel D2's threat model
is about.

Automating any of this — a helper that relocates a held file and rewrites the
producing script's path — is on the wishlist below. For Monday it is `mv` plus an
editor.

Four things about that table are load-bearing.

**The scores plot is the sharpest moment in the scenario and needs no
contrivance.** `plotIndiv()` draws one point per specimen. Its name is clean, its
contents are never scanned, and `postrun.R` admits it while printing the warning
that a figure can carry one point per subject with nothing in its name to say so.
That is a true statement about a file that is, in fact, exactly that.

**`[corrected 2026-09-05]` — and the mechanism is sharper than "it is binary".**
This document said twice that the plot is unscannable *because it is binary*. That
is true of the file and false of the tool: `hash_mode()` in `src/hash_util.R`
decides purely on the **filename extension**, against a list of text extensions.
It never opens the file. Measured both ways — a file named `.png` whose bytes are
the pure ASCII string `specimen IRIS-SPC-0042 was an outlier, n=3` reports
`binary -- contents cannot be scanned` and neither the code nor the count is ever
looked at; a `.tsv` full of raw binary bytes is treated as text and *is* scanned.

Teach the extension version. It is the same lesson, only harder: the gate's answer
to "what is in this file" is *the name said png*, which is a screening decision,
not an inspection. It strengthens D2 rather than softening it, and it is why the
tutorial tells the participant to open the figure with their eyes. It also means
nothing checks that `01_plsda_mixomics.R` really wrote an image — the script is
trusted to, and that trust is worth knowing about rather than discovering.

`[revised 2026-09-05]` Re-verified rather than inherited: `hash_mode()` is four
lines, it takes `basename()`, strips to the last `.`, lower-cases, and asks
whether the result is in `TEXT_EXT`. Running it over the eight artifacts the
current script writes classifies exactly the three `.png`/`.rds` files as
`binary`; nothing is opened to decide that. **Anywhere this document or the
tutorial says a figure is unscannable "because it is binary", the sentence is
true about the file and wrong about the tool.**

**The two `content:M2` files teach the discrimination that matters**, and it is
narrower than "true positive vs false positive". Almost every M2 hit is a
**rewording** job. An override is for the rare case where the number is not about
people at all. Splitting the two across separate files is deliberate: an override
is keyed on (path, rule), so one row would have covered both hits and released
the rewording case along with the genuine exception.

**`[revised 2026-09-05]` — and the VIP table is not the innocuous row it looks
like.** It travels, it clears both gates, and it is *correct* that it does: it
has no specimen dimension, so no row can be traced to a flower. What changed with
the data model is what it says. It is now the **top 20 of 100** predictors, and 16
of those 20 rows are noise columns; 8 of the 96 noise columns clear the
conventional VIP-of-1 threshold in-sample. The disclosure argument is untouched —
this is a methodological caveat, not a gate finding — but two things follow.
First, `results/model_summary.txt` says on its face that the ranking is truncated,
because a top-20 of an unstated field is a ranking that misleads by omission.
Second, **`scenario/iris/reference/allowlist.tsv`'s rationale for this file used
to describe it as "one row per PREDICTOR (the four iris measurements), ranked",
which the data-model change made false**; it now describes the truncated ranking
over 100 predictors. The pattern it admits, and the reasoning about why the file
is admissible at all, did not change — the disclosure argument was never about how
many rows there are.

### What M2 is actually asking, and the convention that answers it

Demonstrated, not read. Every case below was run against `src/name_gate.R` with
the scenario's own M1 shape, through **both** call paths — as a path component and
as the contents of a real file — first on 2026-09-04, again on 2026-09-05 against
the built scenario, and **once more after the data model changed**
`[revised 2026-09-05]` — that last pass re-ran every row of the table below
through `content_gate()` and every artifact through `name_gate()`, and all of them
reproduced exactly, with and without a trailing newline. The cases live in
`src/tests/test_iris_scenario.R`, which is where they belong and where they will
still be run next year.

| written as | fires? | why |
|---|---|---|
| `n=3`, `n3`, `n_3` | **yes** | `M2_MARKED` is `(^\|[^A-Za-z0-9])n[=_]?([0-9]{1,3})([^0-9]\|$)` — the digit must follow immediately |
| `n = 3` | **no** | the spaces break `n[=_]?[0-9]` |
| `site C had 3 samples in total` | **yes** | `M2_TRAILING`'s keyword list |
| `3 samples misclassified` | **yes** | same rule, a *numerator* |
| `site C had 3 specimens in total` | **no** | a denominator the rule **misses** — `specimen` is not a keyword |
| `3 specimens misclassified` | **no** | non-keyword noun |
| a bare count column in a TSV | **no** | no marker and no keyword — a raw confusion matrix does not trip M2 |
| `N=3`, `N3`, `3 Samples` | **no** `[added 2026-09-05]` | **M2 is case-sensitive.** Neither regex carries `(?i)` |
| `n-3`, `n:3`, `n.3` | **no** `[added 2026-09-05]` | the marker separator set is exactly `[=_]?` |
| `n<5` | **no** | the remedy, and it clears the gate rather than merely surviving it |
| `n=5` | **no** | 5 is the threshold, not below it. This one *matches* and is then suppressed by the `< small_cell` test — a different mechanism from the rows above, which do not match at all |

`[corrected 2026-09-05]` — the fragment quoted for `M2_MARKED` used to omit both
anchors. That is not cosmetic: the trailing `([^0-9]|$)` is why `n=1000` produces
no match at all, where the unanchored fragment predicts a capture of `100`.
Harmless here (both are ≥ 5) but the shortened form mispredicts it, and a reader
reasoning from a quoted regex deserves the real one.

**The rule that makes all of this coherent is a writing convention, not a
taxonomy of risk: do not write an exact count below `small_cell`. Write `n<5`.**

That is worth stating carefully because the intuitive alternative — "only small
group sizes matter, counts inside a large group are safe" — does not survive
contact with how these outputs accumulate. An exact numerator is not identifying
on its own, but exact counts published across several tables can be differenced,
and the cost of avoiding the question entirely is one character: `n<5` instead of
`3`. So a hit on "3 samples misclassified" is **useful**, not noise. The remedy
is the same as for "site C (n=3)": reword it.

Verified as part of the probe: `n<5` does **not** re-trip M2, so the remedy
actually clears the gate.

Three consequences:

- **A genuine override case is a number that is not about people.** `n=2`
  components retained is the scenario's example. No amount of rewording makes it
  a group size, and no rule can know that, so a reviewed row is the right answer.
- **Do not widen the keyword list, and do not narrow it.** The probe shows it is
  imprecise in *both* directions — it fires on a numerator and misses "site C had
  3 specimens in total", a real denominator. The noun is not tracking the thing
  that matters, so neither adding `specimen` nor removing `sample` improves it.
  The `n=` marker is the part that works, because `n=` is the convention — **but
  it works only in one exact spelling, and both halves of that have to be taught
  together or the sentence above overpromises.** `[revised 2026-09-05]`
  - **M2 is case-sensitive.** Neither regex carries `(?i)`, so `N=3`, `N3` and
    `3 Samples` evade it entirely, in a name and in contents alike — and `N=` is
    at least as common a scientific convention as `n=`.
  - **The marker separator set is exactly `[=_]?`.** So `n=3`, `n3` and `n_3`
    fire, and `n-3`, `n:3`, `n.3` and `n = 3` do not. A single space is enough to
    evade it.

  Both are recall limits, not remedy problems: `n<5` is safe either way. But a
  colleague who writes `N = 3` gets no warning at all, and telling them "the `n=`
  marker works" without telling them which four characters count is how that
  happens. **Loosening either is the wrong repair** — a looser M2 is a
  false-positive engine, and D6 says what becomes of a gate that cries wolf.
  State the limits; do not widen the rule.
- **The recall gap is the honest limit to show participants.** "site C had 3
  specimens in total" passing is a *demonstrated* miss, and one concrete miss
  teaches D2 — the gates screen, they do not prove — far better than a paragraph
  of caveats. It belongs in the tutorial next to the gate map.

**Both name-gate failures are withheld *and not named*, and that surprises
people.** `gate_out()` assigns `WITHHELD-UNNAMEABLE` to *any* name-gate hit, so
the sub-5 count in a filename is treated exactly as the identifier shape is: the
file appears in the bundle as a count, its name is printed on the Bianca console
and nowhere else, and `REVIEW.md` explains why it cannot be listed. Their contents
are never **scanned** — `[corrected 2026-09-05]`, they *are* hashed, like every
tracked file; see *"Withheld and not named"* above. This is the I5 metadata
extension made concrete, and it is the part of the design hardest to believe until
seen.

So the bundle's arithmetic is: **2 withheld and unnamed** (the two name-gate
hits), **4 withheld and named** (the denylist fit, the two `content:M2` files and
the `content:M1` scores), **2 travelling** (the scores plot and the VIP table).
The tutorial should have the participant predict those three numbers before
running the dry run.

**`[revised 2026-09-05]` — and 2/4/2 is the arithmetic of exactly one moment: the
FIRST dry run, before anything has been remediated.** It does not recur, and a
participant told to expect it again will think the tool has broken. The reason is
structural rather than incidental: `doc/sensitivity_overrides.tsv` is **itself a
tracked file**, so the moment the participant pastes the suggested row into it,
the overrides file is ahead of the baseline and classifies as `CODE-CHANGED` —
one more file in the "ahead" count, on the `INCLUDE` side. (`track_dirs` is
`analysis src doc results`; both policy files live in `doc/`, so both are
tracked.) The same is true of `doc/allowlist.tsv` at step 9. Counted off the
synthetic-host rehearsal, in order:

| after… | ahead | include | withheld | unnameable |
|---|---|---|---|---|
| the first dry run *(the 2/4/2 moment)* | 8 | 2 | 4 | 2 |
| the four `mv`s and the `n=3` reword | 4 | 3 | 1 | 0 |
| pasting the override row, still `<<…>>` | 5 | 4 | 1 | 0 |
| filling the row in | 5 | 5 | 0 | 0 |
| the step-7 producer fix | 6 | 6 | 0 | 0 |

The rise from 4 to 5 to 6 is not results appearing; it is `doc/` and `analysis/`
files that the participant edited becoming `CODE-CHANGED` includes. That is worth
naming in the tutorial, because "my withheld count went *up* after I fixed
something" is the confusing shape of it.

**The denylist has no override — but it is not a dead end.** `.rds` inside a
tracked directory is refused, and no reviewed row releases it. What that forbids
is the *object leaving*; it does not forbid keeping it. Move it to
`results_sensitive/` and the gate never sees it again. Only if you want the fit's
information off Bianca does the answer become "export a derived aggregate", and
that is the part with no way out. See *Acting on each finding* above.

## Cycle 2 — `MUVR2`, and why there is a second exchange at all

`MUVR2` is also in `R_packages/4.3.1`. Cycle 2 replaces the single fit with
repeated double cross-validation, and the point is methodological rather than
mechanical: **cycle 1's number was not an estimate of anything, and cycle 2
produces one that is.**

**`[revised 2026-09-05]` — "cycle 2 shows by how much" is safe to say again, and
the reason is the data model, not a change of nerve.** The history is worth
keeping because it is what forced D20. The claim predicts a *direction* — that the
honest estimate lands below the in-sample one — and on the four morphometric
predictors alone it did not reliably do so: 0.8133 against 0.8000, twenty-eight
misclassified against thirty, a margin two flowers wide that a change of seed can
invert. A tutorial promising a drop would have looked wrong in front of an
audience on a point that was never the lesson.

With the 96 noise columns the comparison is **0.9333 against 0.8200 — 11.3 points,
10 misclassified against 27** (`ncomp` = 2, `max.dist`, `MUVR2` min model at the
shipped settings; re-measured for this revision). That is a gap wide enough to
survive the seed-to-seed wobble, and it comes from the honest source: 96 columns
with nothing in them for an in-sample fit to be flattered by. See *Why the
predictors are four measurements and ninety-six noise columns* and D20.

**Three qualifications still stand, and the scripts still keep them.** The lesson
survives the direction — an in-sample number is **not an estimate**, whichever way
the honest one lands. The two cycles use *different PLS implementations* (MUVR2
carries its own; it does not call mixOmics) and different class-assignment rules
(MUVR2 exposes no distance at all), so the gap is a comparison of **procedures**,
not a controlled ablation. And the rdCV is deliberately underpowered for a demo
that has to finish while people watch. So `01_plsda_mixomics.R` labels its own
accuracy as in-sample in the file it writes, and `02_plsda_muvr2.R` still makes
**no comparative claim in any file that travels** — it names the cycle-1 file as
the thing to compare against and leaves the comparison to the reader. Neither the
11.3 above nor any other gap is hard-wired into an artifact.

**`[revised 2026-09-05]` — how underpowered, measured, because the tutorial quotes
0.820 and that number sits at the favourable end of its own spread.** At
`nRep = 3` the balanced error rate over three neighbouring seeds came out 0.1800,
0.2067 and 0.2067; at `nRep = 10` it was 0.2133 and 0.2067. The shipped seed gives
the lowest of all five, and `|BER(nRep = 3) − BER(nRep = 10)|` at that seed is
0.0333 — so the shipped 0.820 is 2–3 points optimistic against its own resampling
noise. The retained set is less stable still: `nVar` over those three seeds is
9 / 17 / 12, and the retained-set Jaccard between seeds is 0.53 to 0.75. **The
four morphometric columns are retained in every run.** Nothing here was chosen for
the number — the seed pre-dates this revision and is fixed by D16 — but a
tutorial that quotes 0.820 without the spread is quoting a lucky draw, and this
document should not let it. `nRep = 10` costs about 25 seconds against about 10;
that is the trade, and it is a legitimate thing for a participant to change.

**`02_plsda_muvr2.R` does not exist on either host after cycle 1.** It ships in
`scenario/iris/cycle2/` and is copied into `analysis/` only when the second cycle
starts, so it arrives on Bianca as a genuinely `NEW` file authored locally after
the first exchange. That is the whole point of splitting the directories.

**The cycle's second row depends on which host you chose for column ②**, and
either way it teaches something the first cycle could not:

| you fixed the producer… | `01_plsda_mixomics.R` classifies as | because |
|---|---|---|
| **on Bianca**, cycle 1 (option A) | **`ALREADY-PLACED`** | the fix came home in the review bundle and you accepted it, so both hosts already hold identical bytes — but the baseline still records the pre-fix hash, since `postrun` never advances it (I11). So the packer ships the file and `move.sh` finds the destination already correct. |
| **on local**, cycle 2 (option B) | **`UPDATE`** | Bianca has never seen the fix, so the placer writes it. The ordinary case. |

`02_plsda_muvr2.R` is `NEW` under either option.

**Option A's row is the more instructive**, and it is the case the README promises
that nothing else in the scenario reaches: *"`NEW`, `UPDATE`, `ALREADY-PLACED` and
`DRIFT` are decided by content rather than by timestamps or by whoever spoke
last."* A file both hosts already agree about is `ALREADY-PLACED`, **never**
`DRIFT` — and watching that hold on a file that took a round trip through the
*other* host is what makes the classification believable rather than asserted.

Option B's `UPDATE` is the more ordinary path and perfectly fine; a participant
who takes it simply sees one fewer classification. **Whichever is taken, the
tutorial should name the other**, because the interesting failure — editing on
both hosts and meeting `DRIFT` — is only visible to someone who knows both were
options.

MUVR2 also gives `results_sensitive/` its natural individual-level content — four
files: the rdCV fit, a per-specimen plot labelled with specimen codes, the
metadata on the specimens the model gets wrong (27 rows), and the per-site
breakdown D19 sends there. Those are exactly the artifacts that must never leave,
and having them appear in the tree without ever appearing in a bundle is a quieter
but real demonstration.

**`[revised 2026-09-05]` — "swimlane" is a description of the picture, not a
function name.** `MUVR2` 0.1.0 exports no `swimlane()`; the per-specimen plot is
**`plotMV()`**, and `plotStability()` and `plotVIRank()` are the other two worth
knowing. The file is still called `muvr2_swimlane.png` because the scenario's text
refers to it by that name, and `02_plsda_muvr2.R` carries a comment saying exactly
this — so that nobody searches MUVR2's index for a function that was never there.
Wherever this document or the tutorial says "the swimlane", read "the
`plotMV()` per-specimen figure".

So the second cycle exercises:

- the inbound leg a second time, against an **advanced baseline** — which is what
  proves I8 and I11 outside the test harness;
- `NEW` alongside either `ALREADY-PLACED` or `UPDATE` in one bundle, neither of
  which a first-ever transfer can show;
- a second outbound bundle whose withheld set differs from the first, including a
  **stale override**: `tuning_note.txt` is regenerated by a different procedure,
  its bytes change, its hash changes, and the cycle-1 override stops applying.
  `postrun.R` reports it as reviewed against different bytes. That is D8's hash
  pin doing its job, and the single best demonstration of why an override is
  pinned at all.

  **`[corrected 2026-09-05]` — the demonstration is made to depend on the bytes,
  not on the number.** The obvious construction is "cycle 2 retains a different
  component count", but that is a model outcome and D15 forbids leaning on it: if
  MUVR2 happened to return 2, the count would be unchanged and the stale-override
  lesson would evaporate. `02_plsda_muvr2.R` rewrites the note with a different
  *description of the procedure*, so the hash moves whatever the tuning returns.
  The retained count is also capped below `small_cell`, so the file still trips
  `content:M2` and still needs a decision.

  Worth knowing before it surprises someone: the row goes **stale**, not dead. The
  override was consulted and did not apply, so `postrun` does not additionally
  report it under "matched nothing in this run".

  **`[revised 2026-09-05]` — both halves are now blocking assertions, not
  intentions, and the second one had to be written carefully.** (1) The rendered
  `n=<k>` token must be present *and* `k` below `small_cell`, so a refactor that
  reworded the line into "3 components" HALTs rather than quietly retiring the M2
  finding and the override case with it. (2) The note must not open with cycle 1's
  first line — a different opening line **is** different bytes, whatever MUVR2
  returned and whether or not cycle 1's output is even on this host. The
  temptation is to compare the two files' bytes instead, and that is a trap: a
  *second* run of `02_` finds cycle 2's own note already on disk, where identical
  bytes are the correct outcome, and a byte-only check refuses a legitimate
  re-run. Measured: cycle 1's note is 407 bytes, `sha256:72f25ec8…`; cycle 2's is
  881 bytes, `sha256:438f6c05…`; the bytes differ, `content_gate()` still trips
  `content:M2` on the regenerated file, and `rdcv_performance.txt` beside it
  produces no finding at all — no model outcome creates a gate finding.

Cycle 2 was specified here and built second, on the reasoning that if something
slipped it should be the MUVR2 follow-up rather than the thing participants run on
Monday morning. **`[updated 2026-09-05]` — nothing slipped: `02_plsda_muvr2.R` is
built and was run end to end against the real generator.** It has not been run on
Bianca, and its `MUVR2` version there is unverified — the arguments the D15
guarantee rests on are named in the script's header so they can be re-checked at
rehearsal, and a blocking assertion turns a changed signature into a HALT rather
than a silently different demonstration.

## The tutorial arc

Ordered so that each step's failure is the next step's lesson.

**The arc as written here was incomplete, and `scenario/iris/README.md` is now the
authoritative version** — it was written against a full rehearsal on synthetic
hosts and carries the exact console output at each step. What follows is kept as
the rationale for the *ordering*. Three corrections from that rehearsal are folded
in below and marked; the tutorial has them in operational detail.

**`[added 2026-09-05]` — Step 0, which this arc omitted, and without which both
legs HALT.** Nothing in the list below authors the first baseline, and both
`postrun.R` and `pack_transfer.R` refuse outright with "no baseline at
`doc/FILE_MANIFEST.tsv`" until one exists. So the arc begins on Bianca with
`Rscript src/sync_check.R write`, and it refuses **twice** before it succeeds —
once because the sensitive tree is still empty so this host has not established
that it owns one (`--bootstrap`), and once because a tracked directory is empty
and an empty tracked directory could equally be one that failed to mount
(`--allow-empty=…`). Both refusals are correct and both are worth reading; the
tutorial walks through them rather than handing over the final incantation. This
is `doc/HANDOVER.md`'s bootstrap chicken-and-egg surfacing in the tutorial's first
five minutes, and it is the strongest argument for queue item 2 (`install.sh`).

**`[revised 2026-09-05]` — and the second flag is `--allow-empty=analysis,results`
on this arc, not `--allow-empty=results`.** At step 0 the scripts have not been
copied into `analysis/` yet — they arrive at step 3 — so *two* tracked directories
are empty and the refusal names both. The full line the rehearsal ended on was:

```
Rscript src/sync_check.R write --bootstrap --allow-empty=analysis,results
Wrote doc/FILE_MANIFEST.tsv: 17 files (analysis 0, src 13, doc 4, results 0), epoch 1, ...
```

Three things about that are worth carrying into the tutorial rather than
discovering. **Use the list the message itself names**, which is not always
`analysis,results`: a participant who put something in `analysis/` first gets
`--allow-empty=results`, and the message is computed from their own tree.
**`--bootstrap` and `--allow-empty` are first-baseline-only** — needing either a
second time means the host role changed, and that is worth stopping over.
And **`--bootstrap` does not escape the name gate**: it escapes the host-role
check and nothing else, which is why step 6 has to resolve the two name-gate
artifacts before any baseline write. See *A finding this design walked into*.

### Cycle 1

1. `Rscript src/preflight.R` — readiness, on both hosts. First thing anyone sees.
2. Write `doc/identifiers.tsv` by hand — the one setup step nobody can do for
   you. Reference answer in `scenario/iris/reference/`, to check against, not to
   copy.
3. Copy `scenario/iris/cycle1/` into `analysis/`. Pack and place it on Bianca:
   the inbound leg, dry run first.
4. On Bianca: `module load R_packages/4.3.1`, then `00_make_specimens.R` and
   `01_plsda_mixomics.R`. The tree now has simulated raw data in `data_raw/` and
   eight files in `results/`. `results_sensitive/` does not exist yet, and that is
   correct — nothing individual-level has been derived.
5. `Rscript src/postrun.R` — **the dry run, before any baseline write.** Read the
   classification against the gate map and check your predictions.
6. **Column ① — resolve each finding on Bianca.** `mv` the model fit, the
   per-specimen scores and the per-specimen figure into `results_sensitive/`,
   which is what creates that tree; reword `n=3` to `n<5`; and for the one genuine
   exception paste the suggested override row and fill in the two `<<…>>` fields —
   a row still carrying a placeholder is refused, which is worth demonstrating on
   purpose. **Stop at the per-site summary and read *The per-site summary* first**
   — it is the one finding with no mechanical answer, and trying to clear it by
   renaming is the trap the section demonstrates. The scenario's answer (D19) is
   to move the per-site table into `results_sensitive/` and leave `results/` with
   overall performance; if you decide it may be released after all, that is an
   override row, not a rename and not a hand-carry.
7. **Column ② — fix the producing script, so none of it recurs.** Do it **here on
   Bianca now (option A)**, or **on local at the start of cycle 2 (option B)** —
   *one or the other, never both.* Option A is recommended: the finding is in
   front of you, and the edit travels home as `CODE-CHANGED` in the same review
   bundle. See *Where the producer fix goes: pick ONE host* for why both hosts is
   the one mistake the tool punishes.

   **`[revised 2026-09-05]` — and after this fix `01_plsda_mixomics.R` lies on
   screen.** Its closing lines are a hardcoded literal: it prints "wrote 4 file(s)
   to `results/`" and then "**Six** of them will be refused by the outbound gate."
   Zero are. Reproduced by running it: the count in that sentence is not derived
   from anything, and a participant meets it here and again at step 11. It is
   cosmetic, it is in the scenario's own script rather than in the tool, and it is
   the kind of stale literal this whole document exists to catch — so it is
   recorded here as owed rather than left to be noticed by someone in front of an
   audience. Deriving it, or dropping the count, are both one line.
8. `--pack`, carry the bundle across **in binary mode**, `stage_review.R`. Nothing
   is written to the tracked tree; read `REVIEW.md`. If you took option A, the
   script fix is in there as `DIFFERS from here` — copy it into `analysis/`, which
   is the human reintegration this leg exists for, and the step that makes option
   A's `ALREADY-PLACED` happen in cycle 2.
9. **Switch `gate_mode` from `review` to `allowlist` with the allowlist still
   empty.** Everything in `results/` is now withheld. This is D7's lesson
   experienced rather than read, and it is also the check `doc/HANDOVER.md` asked
   for under *Known gaps* — whether that message is as clear in practice as it
   reads in the source. Then write the allowlist rules and re-run.

   **`[added 2026-09-05]` — do this before any baseline write, or the lesson does
   not appear at all.** If the baseline has been advanced first, `postrun` says
   "Nothing to review — the tracked tree matches the baseline" and the default-deny
   screen never renders. Observed in rehearsal, in that order, by mistake.

   **`[revised 2026-09-05]` — decide what `gate_mode` this step LEAVES BEHIND, and
   say so.** The step switches to `allowlist` and never switches back, so cycle 2
   runs in whichever mode step 9 ended in — and step 12 below reads differently in
   each. Measured on the same tree: in `review` mode step 12 gives *include 5,
   withheld 1*, and the only thing held back is the stale override, which is the
   quiet win step 12 is about. In `allowlist` mode it gives *include 3, withheld
   3*, because `rdcv_performance.txt` is a brand-new file no allowlist rule
   anticipated and default-deny holds it alongside `model_summary.txt`. Both are
   correct behaviour and neither is a defect; what is a defect is a document that
   quotes one and leaves the participant in the other. **Two honest choices:**
   switch back to `review` at the end of step 9 and say why, or stay in
   `allowlist` and use cycle 2's new file as the *next* lesson — default-deny
   catching an output nobody wrote a rule for is exactly what it is for. This
   design does not pick for the tutorial, but the tutorial must pick.

   **`[revised 2026-09-05]` — and step 9's edit is on the wrong host, which the
   rehearsal caught the hard way.** The step has the participant write allowlist
   rows into `doc/allowlist.tsv` **on Bianca**, but `doc/` is a *push* directory
   local owns. Step 10's inbound push then writes a baseline recording **local's**
   copy of that file while Bianca holds the edited one, and from that epoch onward
   `Rscript src/sync_check.R verify` on Bianca exits 1 with `~ DIFFER
   doc/allowlist.tsv`. The placer never says `DRIFT`, because the file was not in
   the payload — nothing was pushed for it, so nothing compared it. This is step
   7's own rule (*never edit the same tracked file on both hosts*) broken by the
   tutorial's own step 9, and it needs one of two fixes: move step 9's edit to the
   workstation and push it, or add a reintegration step that carries the allowlist
   home before step 10. Recorded here as a design defect rather than fixed in
   passing, because it changes the arc's step ordering.

   **And the answer to `doc/HANDOVER.md`'s question is: the sentence is clear, the
   screen is not.** Three findings, in order of cost. (i) `postrun` prints a file
   under "MANUAL OVERRIDE — these travel" while also listing it as `WITHHELD`, and
   `REVIEW.md` — the document that *travels* — repeats the contradiction. It fires
   on `tuning_note.txt`, which is the exact file this step's lesson is about, so
   the one screen that teaches "clearing one gate does not clear a file"
   contradicts itself while doing it. (ii) The machinery offers a paste-ready
   *override row* for each withheld file where the right instrument is an allowlist
   pattern — steering the participant to the tool this design spends a page arguing
   against. (iii) The same explanation prints once per withheld file, which makes
   it unmissable and then unread. All three are recorded in `doc/HANDOVER.md` as
   defects with fixes owed; none is worked around in the tutorial, which names them
   as rough edges instead.

**`[added 2026-09-05]` — and between the cycles, leave the baseline alone.** This
arc did not say, and it is a real decision rather than an omission: `postrun`'s own
closing text invites you to run `sync_check.R write` once local has reviewed the
bundle. **Do not, here.** Advancing Bianca's baseline records the fixed bytes, so
`01_plsda_mixomics.R` is no longer ahead on either host and cycle 2's
`ALREADY-PLACED` demonstration simply does not happen — and you then have to carry
the new manifest to local immediately, or the next exchange refuses on an epoch
mismatch. The cost of leaving it is stated rather than hidden: `results/` never
enters the baseline, so cycle 1's results keep reporting as `RESULT-NEW`. Cycle
2's inbound push advances both hosts together, which is the ordinary way this is
meant to happen.

Whether Bianca-side `results/` should *ever* enter the shared baseline is a
protocol question this scenario surfaced and did not settle. It belongs in
`doc/HANDOVER.md`, not in a tutorial.

### Cycle 2

10. On the workstation: copy `scenario/iris/cycle2/` into `analysis/`. If you took
    **option B**, make the producer fix now, here — this is its moment. If you
    took **option A**, do *not* touch the script: the fix arrived at step 8 and
    editing it again is how you manufacture `DRIFT`. Pack and place against the
    advanced baseline: `02_plsda_muvr2.R` is `NEW`, and `01_plsda_mixomics.R` is
    **`ALREADY-PLACED`** under option A or **`UPDATE`** under option B.
11. On Bianca: rerun. MUVR2's honest accuracy against cycle 1's optimistic one
    (0.820 against 0.933 on the shipped seed); the rdCV fit, the `plotMV()`
    per-specimen figure, the misclassified-specimen metadata and the per-site
    breakdown land in `results_sensitive/` and never travel. Cycle 2 puts two
    files in `results/`: `rdcv_performance.txt` and a rewritten
    `tuning_note.txt`.

    **`[revised 2026-09-05]` — warn the participant what this step looks like.**
    `MUVR2` prints about forty lines of segment progress before the script says
    anything of its own, and an un-silenced top-level `dev.off()` leaks
    `null device / 1` into the middle of the script's diagnostics — reproduced by
    running it under `Rscript`. It looks like an error and it is not. Wall clock
    is about ten seconds. Both are cosmetic; both are worth naming in the tutorial
    so that nobody stops to debug them. Re-running `02_` is also safe: verified,
    a second run exits 0 rather than tripping the stale-override guard.
12. `postrun` again: a different withheld set, the **stale override** on
    `tuning_note.txt`, and — the quiet win — **none of cycle 1's location findings
    recur**, because column ② was done and not just column ①. That absence is the
    proof the producer fix mattered, so the tutorial should point at it explicitly
    rather than let it pass unnoticed.

Three things belong in the prose rather than left to be discovered.

**At step 6, the writing convention:** do not put an exact count below
`small_cell` in a file, whether it is a group size or a count of events — write
`n<5`. That single rule covers nearly every M2 finding a participant will ever
see, and it is what tells them the difference between a rewording and the rare
number that is not about people at all and needs an override. Pair it with the
demonstrated miss ("site C had 3 specimens in total" passes) so nobody leaves
believing the gate is the boundary.

**At step 9, that clearing one gate does not clear a file.** Under
`gate_mode = allowlist`, `tuning_note.txt` needs **both** its `content:M2`
override and an allowlist rule. Overrides are keyed on (path, rule), and a file
must satisfy every gate that applies to it.

**At the end of step 8, the sheet-name lesson** from `doc/HANDOVER.md`:
`small_cell` governs file names and file contents, and there is always some third
surface nobody applied it to. In the originating study it was an Excel export's
sheet names. The general form — *what surface have I not checked?* — is the part
that generalises.

## Testing

The suite is base-R only and must stay that way, so the pedagogy and the analysis
are tested separately.

**`src/tests/test_iris_scenario.R` — package-free, and the one that matters.**
**Built 2026-09-05: 82 assertions, suite total 897, 0 failed.** It builds a
fixture tree, installs the reference policy files from `scenario/iris/reference/`,
writes the eight artifacts above as *minimal byte-shapes* rather than real
outputs, runs the real `gate_out()` over them, and asserts the exact verdict and
rule for each. This is the test that fails if someone adjusts an M2 lookaround and
the tutorial silently stops teaching. It needs no `mixOmics`, no `MUVR2`, and no
Bianca.

Beyond the eight verdicts it pins: the 2/4/2 arithmetic; the `needs` key for each
unnameable file; unscannable-*by-extension*; a real `--pack` followed by an I5
sweep with `grepRaw` over every byte of the bundle, with positive controls that a
*content*-withheld file **is** named; the four-step override lifecycle on
`tuning_note.txt` including the placeholder refusal and the stale hash pin; and the
step-9 `allowlist` behaviour, which is how the `gate_mode` qualifier corrected
above stays corrected.

Three things it does **not** cover, recorded so nobody assumes otherwise: it
writes its own minimal `sync.conf` rather than the repository's, so the scenario's
`sensitive_dir = data_raw results_sensitive` line is *not* exercised here and
cycle 2's `results_sensitive/` tree is untested by this file; it depends on
`scenario/iris/reference/` existing, so those files and this test must stay
committed together; and it proves nothing about Bianca.

`[corrected 2026-09-05]` — **assert the rule, never the hit count.** A
`content:M1` finding reports a token of the form `xN` from `gregexpr`, and each
match consumes its own anchor characters, so three codes adjacent in a TSV column
report `x2`, not `x3`. `halt` and the rule string are stable; the count is a
property of the anchoring convention and will move.

**It must also assert the two known LIMITS, not only the catches.** A test suite
that only checks what fires will happily go green while the tutorial's central
lesson stops being true:

- `site_summary.tsv` — the per-site table **renamed**, contents unchanged —
  must be asserted to pass **both** gates. If a future change to M2 starts
  catching it, that is good news for the tool and it means *The per-site summary*
  section is now wrong and must be rewritten. Either way somebody needs to know,
  and a passing-by-design assertion is how they find out.
- `site C had 3 specimens in total` must be asserted **not** to trip
  `content:M2`, for the same reason.

Both are the unusual kind of test that documents a hole. Each needs a comment
saying so, or a later reader will "fix" the assertion.

**The real analysis is verified by rehearsal, not by the suite.** A test that
needed `mixOmics` would either break `Rscript src/tests/run_tests.R` on a clean R
or degrade to a skip that nobody notices. The scripts are run for real, once,
before Monday.

Per `CLAUDE.md`: every assertion in the new test file is checked against a
deliberately broken variant and watched to fail before the file is considered
done. A test that passes both ways is not a test.

### `[revised 2026-09-05]` The gap this leaves, stated plainly

**Nothing in `src/` or `src/tests/` references `00_`, `01_` or `02_.`** The suite
was 897 before the data model changed and 897 after, and it would have gone green
on a generator that stopped writing the noise columns, on a cycle 1 that quietly
fitted four predictors while cycle 2 fitted a hundred, and on a parse error in a
top-level `if`/`else`. Each of those really happened during the change and each
was caught by *running* the scripts, not by the suite. That is a real coverage
hole and it should be recorded as one rather than left implicit in "verified by
rehearsal".

The tension is genuine, not an oversight: `test_iris_scenario.R` states in its own
header that it needs no `mixOmics`, and pinning a real model output would make the
suite depend on two analysis packages and on a `MUVR2` version. So the cheap
things that keep that property are the ones worth adding, and they are recorded
here for whoever owns the file:

- **Run `00_make_specimens.R` in a `tempdir()` and assert its output.** It is base
  R only, so this costs nothing and breaks no property. The sha256 of
  `specimens.tsv` alone (`bfcdc412…` on the shipped seed, 100,824 bytes, 150 × 103,
  site tally 62/55/3/30) catches every data-model regression named above, and a
  `.Random.seed`-unchanged check pins the D16 promise that sourcing it has no side
  effect.
- **Add the real `vip_table.tsv` bytes as a ninth fixture shape** — the
  `rank_of_100` column, 20 rows, 16 noise names — and assert it still returns
  `INCLUDE` / not flagged. That catches an M2 regression on the new column name
  without running a model.
- **Simulate the step-9 divergence with no model at all:** edit a `doc/` file on
  the Bianca-side fixture root, run an inbound push, and assert `sync_check.R
  verify` on that root still exits 0. That is pure tooling, it fits the existing
  fixture style, and it is the one test that would have caught the
  `doc/allowlist.tsv` defect recorded at step 9.

Any of these moves the suite total, so `CLAUDE.md`'s tripwire number has to move
with it — that is the point of the tripwire.

## A finding this design walked into: an M1 path in the baseline bricked both legs

**FIXED 2026-09-05.** The suite stood at 815 assertions when the fix landed; it is
**897** now, with `test_iris_scenario.R` added. What follows is the record of the
defect and the reasoning, kept because the fix is only obvious once you have seen
the failure. Verified against the same probe that demonstrated it: `write` now
refuses at the moment the name would first be recorded, and no manifest is
produced, so the brick cannot form.

`[corrected 2026-09-05]` — the block below is the **verbatim** refusal, captured
from a run. The version this document quoted before was paraphrased: it padded the
path field short, truncated the M1 explanation, and dropped the closing paragraph
entirely — which is the half that tells the operator what to do.

**`[revised 2026-09-05]` — re-checked line by line, and it holds.** The six lines
below were diffed against a fresh `Rscript src/sync_check.R write` on a fixture
root carrying both name-gate artifacts: **all six identical**, including the
column padding (two leading spaces, the rule column starting at the same offset on
both rows) and the closing `RENAME the file…` paragraph. The one thing this block
omits is what R appends after it — a `Calls: .sc_cli -> sc_write` line and
`Execution halted`. That is deliberate here and worth knowing when someone
compares the two: a participant sees two lines this document does not show.

```
Error: refusing to write doc/FILE_MANIFEST.tsv: 2 tracked path(s) fail the sec 13 name gate:
  results/qc_outlier_IRIS-SPC-0042.png                 M1:specimen_code   identifier shape in a name - unconditional HALT
  results/site_C_n3_summary.tsv                        M2:small_count     count of 3 in a name, below small_cell = 5
The baseline travels: it is copied into every review bundle as MANIFEST_BIANCA.tsv, so a name recorded here leaves this host even when the file itself never does.

RENAME the file, or route it out of the tracked tree -- sensitive_dir (data_raw, results_sensitive) sits outside it and is where individual-level output belongs. Renaming is the remedy that works; an override is for a reviewed FALSE POSITIVE, and it must name the exact path, the exact rule and the file's current hash.
```

Two further things measured on that refusal, both of which the arc above had to
account for. **`--bootstrap` does not escape it** — that flag escapes the host-role
check only. And **`write` refuses twice, in a fixed order**: resolving the two
name-gate artifacts leaves `results/plsda_fit.rds`, and the next `write` refuses
on the *denylist*, with a different message and no override of any kind ("There is
deliberately no override — move them there and re-run"). An operator who does
exactly what step 6's first sentence says meets a second refusal, so the tutorial
says so in advance.

`[corrected 2026-11-15]` — T-11 moved the denylist check before the snapshot, so
the order is now the reverse: the **denylist** refuses first, and resolving
`results/plsda_fit.rds` leaves the two name-gate artifacts for the second
refusal. The paragraph above records the order as it was when measured; the
tutorial's step-6 box and its pointer are updated to the new order in the same
change.

Both of the scenario's name-gate artifacts are caught there, which is why this had
to be done before the tutorial's step ordering was written: cycle 1 step 6 now
resolves them *before* any baseline exists to poison.

---

### The defect, as found

**`sync_check.R` did not name-gate the tracked set.** There was no `name_gate`
call anywhere in `src/sync_check.R`, so `sync_check.R write` will put a path that
fails M1 into the baseline manifest. From there:

- **Outbound.** `postrun.R` runs `assert_name_gate()` over `base$rows$path` among
  others. The path is exempt only if an override released it *in this run*, which
  requires it to be ahead of the baseline — and it no longer is. The leg aborts.
  (Only when something else is includable: `postrun` returns early when `inc` is
  empty, before the assertion.)
- **Inbound.** `pack_transfer.R:202` calls `assert_name_gate()` over `merged`,
  which includes `base$rows` for every non-push subtree — that is `results/`.
  It passes **no `exempt` argument at all**, so there is no override escape on
  this leg. The push aborts on the workstation, naming a path whose file is not
  even present there.

So one un-renamed file stops the protocol in both directions. Recovery is rename
on Bianca and re-run `write`, which is straightforward once known and quite
hard to deduce from an error that points at the manifest.

Fail-closed, and defensible in itself: the baseline travels inside the bundle as
`MANIFEST_BIANCA.tsv`, so an M1 path in a manifest is exactly the metadata
disclosure I5 exists to prevent. What is wrong is *where* the refusal lands —
one command and one leg away from the act that caused it, with no suggested
remedy, on hosts that in the inbound case cannot even see the file.

### Demonstrated, 2026-09-04

A throwaway probe — not in the repository; its cases now live in the suite —
constructed two fake roots, authored a baseline with an M1-failing path in
`results/`, and ran both legs:

```
write accepted the M1 path             : TRUE   (exit 0, path entered the baseline)
postrun aborted before the override    : TRUE   (exit 1, on the BASELINE path)
pack_transfer --pack aborted on local  : TRUE   (exit 1)
the tool's OWN suggested row fixes it  : FALSE
```

**The last line is a second, separate defect: the suggested remedy is a dead
loop.** What an operator experiences:

1. `postrun` refuses and prints a paste-ready override row as the remedy.
2. They paste it, correctly filled in, with a real reviewer and rationale.
3. `postrun` **still refuses** — and now additionally reports the row it just
   asked for as a `STALE OVERRIDE` ("they matched nothing in this run"), because
   the path is not ahead of baseline so `override_for()` is never consulted for
   it.
4. And it prints the same suggestion again.

The correct remedy — rename, then re-write the baseline — *is* in the message
text. But the machinery points the other way, which is exactly the friction D8
was built to remove, arriving through D8's own mechanism.

On the inbound leg it is worse: local prints the row with
`<<sha256 of the file; it could not be read here>>`, because the file is not on
that host. The operator is handed an uncompletable row for a file they do not
have, on a leg that passes no `exempt` and would ignore it anyway.

Both probes were throwaway. **`[updated 2026-09-05]`** their cases are fixture
tests now, and per `CLAUDE.md` each was watched failing against pre-fix code
before the fix was accepted.

### The fix, as built 2026-09-05

All of it except the last bullet, which turned out to be unnecessary and is
recorded below as such. What was built:

- `sc_write()` gates `list_tracked()` through the sec 13 name gate and refuses,
  naming every failing path and its rule.
- `name_gate.R` and `overrides.R` are loaded **lazily, on the write path only**,
  and **re-sourced on every call** — a wrinkle worth knowing: `name_gate.R`
  resolves its shapes *at source time* from a path relative to the cwd, so a
  session that baselines one project and then another would otherwise gate the
  second with the first one's shapes. `.SC_TOOLDIR` is resolved and stored
  absolute at source time, because the `ofile` probe every other resolver here
  uses only exists inside `source()`'s own frame.
- **`ng_released()` in `overrides.R`** is the one shared answer to "is this path
  fully released", used by all three call sites. *Fully* is the rule: every
  finding on a path needs a row, so an M1-and-M2 file with one override is still
  held. That was already `gate_out()`'s behaviour; this is it named and shared
  rather than reimplemented twice more.
- `postrun.R` and `pack_transfer.R` both gained exemptions computed from it, so
  an override-released name that `write` accepted into the baseline does not
  abort either leg.

**The last bullet was dropped, and the reason is the good kind.** Suppressing the
override suggestion for a baseline-only path is now unreachable in normal
operation: the write gate means such a path only exists in a baseline authored
before the fix. Adding a special case for a state the tool can no longer produce
would be carrying the defect's shape around after the defect is gone. The
`test_pack_transfer.R` fixture that needs one now writes the manifest row by
hand, and says why — it is testing the legacy case deliberately.

**Two things the change turned up in the suite**, both real:

- `test_pack_transfer.R` seeded a tombstone by baselining a name-gate-failing
  path, which `write` now refuses. That fixture was relying on the defect.
- Two `--repair` tests kept only the *last* warning from `sc_write()` and asserted
  on it, so they broke the moment a second warning existed. They collect all
  warnings now, which is what they should have done.

### The fix as recommended, 2026-09-04 — kept for the reasoning

- **Gate in the `write` path only**, sourcing `name_gate.R` and `overrides.R`
  lazily inside the function. `write` is the right single place: it is where a
  disclosive string is first written into the shared artifact that travels.
  Keeping it out of the file's top level leaves `verify`, `history` and
  `stage_review.R` with no new dependency — `stage_review.R` runs on local, where
  `identifiers.tsv` is legitimately empty, and it should not gain a parse
  dependency on it.
- **It must consult overrides**, or `write` and `postrun` disagree about the same
  path and one deadlock is traded for another.
- **Warn, do not refuse, when M1 is unconfigured**, matching `pack_transfer.R`'s
  posture. Refusing would stop a fresh project from authoring its first baseline,
  which is the state every new project begins in.
- **Pass an `exempt` list at `pack_transfer.R:202`** too, or the inbound leg stays
  un-escapable after `write` is fixed.
- **Suppress the override suggestion when the finding is on a baseline-only
  path**, and say "rename it and re-run `write`" instead. A suggestion that
  cannot work is worse than none, because it costs an operator a round of doing
  as they were told before they start doubting the tool.
- No new config keys, so no two-parser work.

Sequenced **before** the tutorial's cycle-1 steps are written, because whether
`write` refuses changes the ordering advice the tutorial gives. The tutorial
should resolve M1-named files before any baseline write regardless.

## Deployment — deliberately not settled here

`doc/HANDOVER.md` item 4 leaves packaging open, and this design does not close
it.

For the rehearsal, the participant works **inside a clone**. That is harmless
here: no real data, no real identifier shapes, nothing to disclose.

It is not the answer for real work, and the tutorial must say why. If a real
project is a clone of this repository, then the project's real
`doc/identifiers.tsv` — its cohort's ID format — sits in a working tree whose
`origin` is public NBIS GitHub. That is D9's failure through a door the gate does
not watch, and it needs one absent-minded `git push`. The standing answer for
real projects is `install.sh` (queue item 2), which copies the tooling and an
empty policy set into a separate project root; the tutorial's closing section
hands over to it.

Nothing here forecloses the package option. If the local half later becomes an R
package, `init_project()` is a thin wrapper over the same layout decision
`install.sh` makes.

## The decisions this scenario produced — now in `doc/DECISIONS.md`

**Added 2026-09-05.** They were drafted here and are now recorded there, in the
form the rest of that file uses. They are **not** duplicated here: a decision
record kept in two places drifts, and the copy nobody edits is the one somebody
reads.

| | |
|---|---|
| **D14** | The scenario ships scripts and reference answers, not policy |
| **D15** | No gate demonstration may depend on a model outcome |
| **D16** | The scenario's data is generated on the secure host, never shipped |
| **D17** | Every remedy has two halves, and the second one is a choice of host |
| **D18** | `sensitive_dir` is a list, and its default is `data_raw` *(built 2026-09-04)* |
| **D19** | A breakdown stratified below `small_cell` goes to `results_sensitive/` |
| **D20** | The predictors are four measurements and 96 pure-noise columns, and the class-assignment distance is pinned *(added 2026-09-05)* |
| **D6** | amended: **what M2 is actually asking for** — a writing convention, and why the noun list is not the lever |

Each was checked against what was built before it was written down, and three of
the drafts changed as a result. D14 gained the finding that **one** identifier
shape is the right answer for a reference file where the test fixture carries six.
D15 gained the mechanism — a blocking assertion and a filename derived from the
realised count, rather than a comment saying the number is constructed. D19 gained
the qualifier that the rename trap travels only under `gate_mode = review`.

**`[revised 2026-09-05]` — why D20 is a new decision and not an amendment to D15
or D16.** Both were considered. It is not D15: D15 is about what a *gate
demonstration* may depend on, and D20 changes nothing there — the gate map fires
from the same constructed site sizes and constructed component counts, verified
by re-running the real `gate_out()` over the new artifacts and getting the same
eight triples. Folding D20 into D15 would blur the one line D15 exists to draw.
It is not D16 either: D16's alternative is *"check a synthetic specimen table into
the repository"*, a **shipping** decision, and D20 would stand unchanged if the
data were shipped. D20's own alternative — *keep plain `iris` and soften the
claim* — is a different question with a different rejection, and a decision record
whose entries carry two unrelated alternatives is one nobody can cite. What D20
does inherit from D16 is the determinism contract: the noise draw happens under
D16's seed and is placed **after** the specimen shuffle and the site allocation,
so those two consume the RNG stream exactly as they did before the columns
existed. `sample()` and `rnorm()` share one stream, so a draw inserted anywhere
above would re-deal every specimen code and every site label — and silently: the
site *tally* is fixed by the allocation table, so 62/55/3/30 survives and no
assertion in the generator fails. What would move is which flower carries which
code and which three land in site C. `00_make_specimens.R` records that both
columns were diffed against a pre-noise run and came out identical.

## Wishlist — wanted, deliberately not built for Monday

Each of these is a real improvement and each would need its own tests. None of
them blocks the scenario, and the tutorial works with plain `mv` and a manual
edit.

- **A "this was held, put it where it belongs" helper.** Relocate a withheld file
  from `results/` to `results_sensitive/` in one command, preserving its relative
  path. Wanted because the move is the single most common correct response to a
  finding. Not built yet because it writes to the tracked tree, so it has to
  reason about what the baseline then says about the vanished path — `postrun`
  reports it under `GONE`, and the receiving side deletes nothing automatically,
  but that interaction wants tests before a tool does it silently.
- **Rewriting the producing script's output path automatically.** The obvious
  next step from the helper above, and the one to be most careful about: a tool
  that edits analysis code is a different kind of tool. Probably it should
  *print* the one-line diff to apply rather than apply it. Worth discussing
  before building.
- **A third cycle: the site C investigation.** `03_site_c_check.R` — are the
  three site C specimens different from the rest in any way that matters? It is
  a natural question, it is exactly the kind of individual-level enquiry
  `results_sensitive/` exists for, and it would add a third epoch. Optional, and
  a good candidate if the hackathon wants more to do.
- **Splitting the tool and the scenario into two repositories.** Kept cheap by
  the `scenario/` seam; deliberately not done. See `doc/HANDOVER.md` item 4.

## Out of scope

- The real Bianca run. **The operator drives it.** `CLAUDE.md` is explicit that
  the transfer tooling is not run on Bianca from a script or an agent, and half
  the design exists so a human reads the dry run before the write.
- `install.sh` (queue item 2), packaging (item 4), and the pre-publication audit
  (item 5). **`[updated 2026-09-05]` — the tutorial (item 3) is no longer out of
  scope: it was written, and it is `scenario/iris/README.md`.**
- **`[updated 2026-09-05]`** the `write`-gate fix under *A finding this design
  walked into* was its own task and is **done**, sequenced before the tutorial
  text exactly as planned.
- The missing protocol specification. This document adds no `spec §` references;
  `doc/HANDOVER.md` records why the existing ones dangle.
