# Design decisions

This repository starts at commit 1. The design that produced it was argued out
over a longer history, in a private project whose log cannot be published — so
the reasoning lives here instead. Read it as *why*, not *what*: the code is the
what, and where the two disagree the code is right and this file is stale.

Each entry says what the alternative was, because a decision recorded without its
alternative reads like a fact and stops being reconsidered.

---

## The invariants

Referred to as I5, I7…I13 throughout the source. **They are reconstructed here
from how the code uses them** — the numbered specification they came from was
never a file, and by the time that was noticed the only faithful record was the
code itself. Treat this table as authoritative for now and correct it if you find
the original.

| | statement |
|---|---|
| **I5** | Nothing identifying leaves the secure host — the file, *and its metadata*. A path discloses through a manifest, a journal, a wharf listing, or the explanation of why a file was withheld. A file held for its name is counted, never named, in anything that crosses. |
| **I7** | A CRLF↔LF difference in a text file is never a `DIFFER`. Since content identity became raw bytes, this is achieved by normalising to LF on disk (`.gitattributes`), not by filtering in the pipeline — see D4. |
| **I8** | After a successful exchange both hosts hold the same baseline: same epoch, same content hash. |
| **I9** | Placement is atomic per file. A destination is either fully replaced or untouched; there is no half-written state a reader can observe. |
| **I10** | Every run is journaled and resume-aware. An interrupted placement converges when re-run: committed files are skipped, not redone. |
| **I11** | Two-sided commit. The new baseline is installed only when the whole placement succeeded. Anything less leaves the old baseline and the bundle in the wharf. |
| **I13** | Containment. Every destination stays inside the configured tracked tree: no absolute paths, no `..`, nothing outside the push scope, no duplicate destinations. |

---

## D1 · Content identity is sha256 of the raw bytes

**Alternative:** md5 of the bytes with CRs stripped, which is what this used to do.

Two hosts must agree, byte for byte, on whether a file changed. The CR-stripping
version tried to make Windows and Linux agree by filtering in the pipeline. That
filter was the bug (D4). Raw bytes have no filter to disagree about.

**Consequence:** line endings must be settled *on disk* instead, by
`.gitattributes`. And every hash is tagged — `sha256:<64 hex>` — so a baseline
written under a different algorithm is refused rather than silently compared.
A transfer client in text mode now corrupts every payload; the tooling warns
about it at the moment you are about to upload.

## D2 · The threat model is a trusted-but-fallible sender ("World A")

**Alternative:** defending against a malicious insider.

Ruled by the project owner: everyone with access is trustworthy, and **mistakes
are the enemy**. Wharfs are personal — only their owner writes to one.

**Consequence:** the gates screen, they do not prove. Anyone with a shell on the
secure host can defeat them, and that is accepted, not overlooked. This must be
stated wherever the tool is documented or taught, so nobody inherits a stronger
belief than the design supports. `doc/THREAT_MODEL.md` is that statement.

## D3 · Two parsers for one config file

**Alternative:** one parser, in R, and have `move.sh` shell out to it.

`move.sh` places the bundle, and a bundle routinely *contains* `src/hash_util.R`,
`src/manifest_io.R` and `move.sh` itself. A placer written in R would have to
source the files it is in the middle of replacing.

**Consequence:** `sync.conf` is deliberately minimal — no quoting, no escaping, no
nesting — because two hand-written parsers in two languages must not be able to
disagree about what a line means. `test_config.R` runs both over the same files
and compares every key. That agreement test is the design; without it this is
just two parsers that will drift.

## D4 · No text filter anywhere in the pipeline

**Alternative:** normalise line endings in the hashing pipeline, on both sides.

The evidence that settled it: **GNU sed 4.9 on MSYS strips both CRs from
`x\r\r\n`**, because the C runtime translates before the regex ever runs. So the
same "portable" filter gives different bytes on Windows and Linux — and a
normaliser that is not identical on both hosts is worse than none, because it
manufactures agreement where there is none.

**Consequence:** D1. Nothing filters; `.gitattributes` settles it on disk.

## D5 · Deletion is deferred, not destructive

**Alternative:** delete on apply, and rely on the sender's copy.

A tombstone unlinks the live path, but `move.sh` copies the bytes into
`archive/transfer_log/<bundle>/backup/` first, so a mistaken delete is
recoverable. Expired backups are purged at the start of every `--apply`, so the
retention promise is kept by ordinary use rather than by someone remembering.

**Consequence:** a file deleted *because* it should never have existed is still
on disk for `backup_retention_days`. `--purge-backups=now` exists for exactly
that case. Ruled acceptable on the reasoning that on the workstation git is the
real history, and on the secure host a deletion is assumed intentional.

## D6 · M1 and M2 are separate rules

**Alternative:** one "does this name look disclosive" rule.

They are different kinds of claim. **M1** — a name matches a configured
identifier shape — is a *prohibition*: unconditional, no threshold, no force.
**M2** — a name carries a count below `small_cell` — is a *threshold*: it passes
at 5 or more. Conflating them produced a rule that was wrong in both directions.

**Consequence:** both apply to names *and*, via the content scan, to contents —
which is why override rules carry a `content:` prefix for the latter. A false
positive here is a real defect, not a conservative default: a gate that cries
wolf on the source tree gets switched off. The M2 rule was measured against a
real tree before being adopted.

**Amendment, 2026-09-05 — what M2 is actually asking for.** The entry above
records that M1 and M2 are different kinds of claim, and that an M2 false positive
is a real defect. It does not record what M2 *wants*, and the iris scenario made
that omission expensive, because a participant who cannot answer "what does this
gate want from me" reaches for an override.

The answer is a **writing convention**, not a taxonomy of risk: **do not put an
exact count below `small_cell` in a file — write `n<5`.** It applies to a group
size and to a count of events alike, because exact counts published across
several outputs can be differenced, and the cost of avoiding the question
entirely is one character. So a hit on a *numerator* is useful rather than noise,
and the remedy for it is the same reword.

That framing is forced by a measured fact: **`M2_TRAILING` is imprecise in both
directions.** It fires on "3 samples misclassified", a numerator; and it misses
"site C had 3 specimens in total", a real denominator, because `specimen` is not
in its noun list. Both were run against the real matcher, not read off it. The
noun is not tracking the thing that matters, so widening the list only moves the
gap to the next noun and narrowing it drops a hit that was worth having. **The
noun list is not the lever.** Leave the rule alone and teach the convention —
`n<5` was checked and does not re-trip M2, so the remedy really clears the gate.

Two recall limits, both measured, both to be stated wherever M2 is taught rather
than quietly fixed. M2 is **case-sensitive**: `N=3` evades it entirely, in a name
and in contents, and `N=` is at least as common a scientific convention as `n=`.
And its marker separator set is exactly `[=_]?`, so `n-3`, `n:3` and `n = 3` all
pass. Loosening either is the wrong repair — a looser M2 is a false-positive
engine, and the *Consequence* above says what happens to a gate that cries wolf.
State them instead: a concrete miss teaches D2 — the gate screens, it does not
prove — better than any amount of caveat.

## D7 · Default-deny for the outbound leg, but not for a new project

**Alternative:** always default-deny.

`gate_mode = allowlist` requires enumerating everything a project may emit, which
is only knowable once the project is mature. Shipped as the only mode, it gets
widened to `.*` the first time it blocks real work.

**Consequence:** two modes. `review` runs every detector and lets unflagged files
travel, labelled "not flagged, not reviewed" so that *checked* and *nothing
objected* stay distinguishable. `allowlist` adds default-deny on top. A new
project starts at `review` and tightens later. The built-in default is
`allowlist`, so a project with no `sync.conf` fails closed.

## D8 · An override is a file, not a flag

**Alternative:** `--force`.

A flag leaves no trace beyond a shell history. `doc/sensitivity_overrides.tsv` is
tracked, so every override is a reviewable diff with an author, a date and a
reason — which is what a disclosure decision actually is. Four things are
required or the row is dropped, loudly: the exact path (no globs), the pinned
hash, the exact rule, and a rationale.

**Consequence:** the hash pin means a regenerated file loses its override and is
re-reviewed rather than inheriting a decision about different bytes. The
*denylist* stays absolute — that gate is about file type, and the answer to "I
need this .rds out" is to export a derived aggregate.

Later addition, from watching a real operator hit a gate: the tool now **prints
the row to paste**, with the path, current hash and exact rule key filled in and
the two judgement fields left as `<<...>>` placeholders that the reader
*refuses*. Without that, acting on a false positive meant knowing a six-column
schema by heart and working out how to hash a file — which is the friction that
gets someone editing the detector instead, a silent permanent widening in place
of one recorded exception.

## D9 · Policy belongs to the project, not to the tool

**Alternative:** ship sensible defaults for identifier shapes and the allowlist.

This one was learned late, during the lift. Three things were baked into shared
code: the identifier shapes (via the test suite reading the live file), the
outbound allowlist (a `data.frame` in `postrun.R` under the comment "THIS TABLE
IS THE POLICY" — one study's policy), and a second exception mechanism.

Defaults are wrong here in a specific way: a shape copied from another study
*looks* configured and catches nothing, and an allowlist copied from another
study lets things out. Note the asymmetry — a wrong identifier list fails closed,
a wrong allowlist fails open.

**Consequence:** `identifiers.tsv`, `allowlist.tsv` and `sensitivity_overrides.tsv`
all ship empty and say so loudly. The test suite uses `src/tests/fixtures/`.
`OUT_PINNED`, the second exception mechanism, was deleted as redundant: an
exact-path allowlist exception is a row in the overrides file with
`rule = "allowlist"`, which `gate_out()` already consulted, and that file carries
a reviewer, a date and stale-row reporting the pin never had. One way to record a
disclosure decision beats two, especially when the weaker one had no author.

## D10 · A flat bundle and hand-rolled hashing, not rsync

**Alternative:** rsync, or `rsync --checksum` over the wharf.

Evaluated properly, including independent review across model families. rsync is
better at *moving bytes*; it is not a fit for the thing this protocol is actually
for, which is deciding — under review, on the receiving host, before writing —
what may cross and what a difference *means*. rsync's answer to a conflict is a
policy flag; here the answer must be a human reading a dry run.

**Consequence:** more code, and a bundle format to maintain. In exchange: the
classification is auditable, the placement is journaled and resumable, and the
gate sits where it has to sit. The wharf is also not a filesystem both hosts can
see at once, which removes most of rsync's advantage anyway.

## D11 · Bundle identity is derived from content

The bundle id is the first 12 hex of the sha256 of `PLACEMENT.tsv`. Renaming a
bundle directory, or hand-editing its placement table, is therefore caught by the
same check.

**Consequence:** re-pack rather than rename. Ever.

## D12 · The dry run is the default

`move.sh` with no flags validates, classifies and plans, and writes nothing. It
is also allowed to run anywhere, including off the secure host, because reading
the classification is how people learn the tool.

**Consequence:** `--apply` is a separate, deliberate act. Every instruction in
this repo shows the dry run first.

**Reversed by D33 (2026-11-30):** a tool run with no flag now writes when its
own checks find nothing to decide, and `--dry-run` is the look-only call.

## D13 · This repository starts at commit 1

**Alternative:** filter the originating project's history into it.

That history carries identifier shapes, a hash of a real sensitive file, and
rationales naming a sub-threshold subgroup. Scrubbing git history is error-prone
and a missed blob is permanent once pushed.

**Consequence:** the log cannot explain the design, so this file does. The
originating project stays private and remains the full record.

---

D14–D19 come from the iris scenario (`doc/IRIS_SCENARIO.md`), designed 2026-09-04
and built 2026-09-05. D18 was implemented on 2026-09-04, ahead of the rest,
because the scenario could not be laid out correctly until it was.

## D14 · The scenario ships scripts and reference answers, not policy

**Alternative:** ship a filled `identifiers.tsv` and `allowlist.tsv` inside
`scenario/iris/` and have the tutorial copy them into `doc/`.

That reintroduces D9's failure one directory removed. Writing an identifier shape
is the one setup step nobody can do on your behalf, and a participant who has
copied a file has not done it. So `doc/identifiers.tsv` and `doc/allowlist.tsv`
still ship empty, and the tutorial has the participant type the rows by hand.

The reference answers do ship, in `scenario/iris/reference/`, carrying the same
warning `src/tests/fixtures/identifiers.tsv` carries: check yourself against
this, do not copy from it.

**Consequence:** the tutorial has a manual editing step, on purpose, and a
participant who typos the shape watches the gate go quiet — which is the lesson.
Two smaller consequences, both settled by measurement while the reference files
were written:

- The reference carries **one** identifier shape where the test fixture carries
  six, and that is not an omission. The fixture's job is to exercise six distinct
  matcher behaviours; the reference's job is to make one documented gate map fire.
  Two candidate second shapes were probed: one matched nothing the scenario
  produces — precisely the "looks configured, catches nothing" failure D9 is
  about — and the other moved a file from `WITHHELD` to `WITHHELD-UNNAMEABLE`,
  which changes the arithmetic the tutorial has participants predict.
- The reference's `note` column deliberately contains no literal example code.
  With one in it, the reference file matches its own shape and reports
  `content:M1` on itself. Inert — `scenario/` is outside `track_dirs` and is never
  scanned — but a policy file that trips its own rule teaches the wrong thing to
  whoever reads it.

## D15 · No gate demonstration may depend on a model outcome

**Alternative:** let the analysis supply the small numbers — misclassification
counts, a tuned component count — and let the M2 demonstrations fall out of them.

Whether PLS-DA misclassifies three specimens or six is not under our control, and
a demonstration that stops demonstrating when the model behaves differently is
worse than no demonstration: it fails quietly, in front of an audience, on a
machine nobody can debug in the moment.

**Consequence:** `site` exists in the synthetic data for one reason — so that one
stratum has 3 members **by construction** — and the design is enforced in code
rather than asserted in a comment:

- `00_make_specimens.R` assigns `site` from a fixed table, not a draw. A random
  assignment would give site C three members but leave their *species* to chance;
  the fixed table makes site C exactly one of each species, so the label carries
  no species information and only which flower lands where is random.
- `01_plsda_mixomics.R` holds the stratum and its size as constants, checks with
  a blocking `stopifnot` that site C really is the unique minimum with 3 members,
  and then builds the filename from the **realised** count. Constant and data
  cannot drift apart without the script halting.
- `ncomp` is fixed rather than tuned, and the QC specimen is a constant, because
  a fitted quantity must never rename a file or retire a gate row.
- In cycle 2 the same guarantee is bought differently: `MUVR2` is capped at four
  components, so every value it can return is below `small_cell`, with a blocking
  assertion if a future version ignores the cap.

The rule generalises past this scenario: **a gate demonstration may depend on a
constant or on an assertion, never on a fitted quantity.** Numbers that are model
outcomes — an accuracy, a misclassified count — are illustrative wherever they
appear in the design, and the documents say so where they print one.

## D16 · The scenario's data is generated on the secure host, never shipped

**Alternative:** check a synthetic specimen table into the repository.

`data_raw/` and `results_sensitive/` are gitignored by design, and a data file
committed to either invites someone to put a real one beside it. Nothing
sensitive-*shaped* is committed here, so the habit never forms.

**Consequence:** `00_make_specimens.R` must be deterministic, and **its seed is
part of the scenario's contract** — the bytes it produces are what any pinned
override hash and any test that quotes the output are pinned to. Changing it later
silently invalidates both. The value in the script is `20260907`, chosen for the
HaCathon date and **not yet deliberately frozen**: if anyone wants a different
one, now is when it costs nothing.

Two things that cost more than expected:

- The seed is pinned *with its generator*: `set.seed(seed, kind =
  "Mersenne-Twister", sample.kind = "Rejection")`. R 3.6.0 changed the default
  sample kind, so a session that had selected the old one for backwards
  compatibility would otherwise produce different specimens with no sign that
  anything differed. The cost is that R 3.6.0 becomes a **hard** floor rather than
  a soft one — `sample.kind` does not exist before it — which was judged the right
  trade: an error on an older R is loud, and quietly different data is not.
- The generator's body is a function purely so that `on.exit()` has a frame to
  attach to. `on.exit()` at the top level of a script is **silently a no-op**
  (measured), so the RNG save-and-restore the scenario promises cannot be written
  as a top-level idiom. A script that claims to leave the caller's RNG alone and
  does not is a reproducibility defect wearing a comment.

## D17 · Every remedy has two halves, and the second one is a choice of host

**Alternative:** treat the immediate fix — the `mv`, the delete, the reword — as
the whole remedy.

The producing script is unchanged, so the identical finding returns at every
future exchange. The hotfix is to a file the script will recreate byte-identically
on its next run.

**Consequence:** the gate map carries **two** action columns — ① what to do now,
② what to change in the producer — and ② may be done **on Bianca in cycle 1 or on
local in cycle 2, never both**. Both hosts editing one tracked path is precisely
what `DRIFT` exists to catch, and resolving it costs an afternoon of working out
which version you wanted.

Bianca is recommended, because the finding is in front of you there: a Bianca-side
edit to `analysis/` is supported by design and travels home as `CODE-CHANGED`,
which `postrun.R`'s header states explicitly. Rehearsal confirmed the payoff is
visible rather than theoretical — with ② done, **none** of cycle 1's four location
findings recur in cycle 2, and the tutorial points at that absence deliberately
rather than letting it pass unnoticed.

This is the general form of the ruling the originating study recorded against a
disclosive spreadsheet sheet name: *the durable fix is upstream.*

## D18 · `sensitive_dir` is a list, and its default is `data_raw`

**Built 2026-09-04, not deferred.**

**Alternative:** have the deploy step create `results_sensitive/` with a dummy
file, so the host role is established at setup.

Rejected on the tool's own prior reasoning. `sync_check.R` keys the role on
non-emptiness precisely so that a `dir.create()` cannot confer authorship, and
`postrun.R` had already rejected "a marker file (it would be copied by the very
bulk transfer it is meant to distinguish)". A dummy file *is* that marker, and an
`scp -r` off Bianca would make the receiving laptop claim it owns the sensitive
tree.

**What was actually wrong:** the role keyed on one conventional directory name
rather than on the property that matters. A project keeping raw data in
`data_raw/` and emitting only aggregates to `results/` could never pack an
outbound bundle at all — and `--pack` has no `--bootstrap` escape.

**Consequence:** the role is "any named tree holds something"; the containment
check covers **every** entry, not just the first; and the default is the generic
name `data_raw`, which is likelier than `results_sensitive` to exist by accident
on a workstation. `preflight.R` printing the resolved role and the whole list is
the only mitigation for that, and it is thin — so the resolved role is worth
reading, not skimming. Both parsers were re-checked against the list form together
(D3), agreeing on every key and on the fingerprint, and both refuse an empty value
rather than silently taking the default: an empty `sensitive_dir` would demote a
host to a consumer that cannot author a baseline, which is too quiet a way to lose
a role.

## D19 · A breakdown stratified below `small_cell` goes to `results_sensitive/`, and `results/` gets the unstratified result

**Decided 2026-09-04**, built in cycle 2. The scenario's per-site table is the one
finding with no mechanical answer: it is a statistical disclosure control
decision, and the tool can only say that a decision is needed.

**Alternatives, all three genuinely considered:**

- **(a) Rename the file so M2 stops matching.** Rejected — and *demonstrated* to
  clear both gates with the disclosure entirely intact, which is why it appears in
  the tutorial as the trap rather than as an option. A bare count in a column has
  no `n=` marker and no keyword, so nothing catches it.
- **(b) Report a rate instead of a count.** Rejected: over a small denominator a
  rate can reconstruct it. `0.667` has essentially one small-integer preimage.
  Note the honest form of the objection — `1.000` has many and discloses nothing
  on its own, so a rate is a leak for *some* values and not others. That is worse
  than a reliable leak, not better: it means you cannot tell by looking, and the
  question has to be answered before the number exists rather than after. If a
  rate is published for a small group at all it has to be coarsened to a band.
- **(c) Suppress the stratum from the shareable table.** Sound, and the catch is
  the one everybody forgets: primary suppression alone leaks by subtraction the
  moment a total is also published. Remembering secondary suppression at every
  exchange is a worse bet than not stratifying.

**Consequence:** the interesting per-site question is asked on the host that never
sends. Verified on the built scripts, and the verification is the argument: the
full per-site table in `results_sensitive/` is **silent on both gates** — the tree
choice caught it and the tool would not have — while the misclassified-specimen
table beside it trips `content:M1`, so the tree is doing real work rather than
being a place to file things.

Releasing such a table later is a reviewed, hash-pinned override row: not an
allowlist pattern, which would admit every future file of that shape unreviewed,
and not a hand-carry, which leaves no record of who released it or why.

One qualifier the demonstration needs, measured after the fact: **the rename trap
travels only under `gate_mode = review`.** Under `allowlist` the renamed file is
withheld by default-deny — not because any detector saw the disclosure, but
because nothing admitted it. That is D7 working, and it does not rescue the trap:
a participant who writes the natural `_summary[.]tsv$` allowlist rule re-opens it
immediately, which is the same argument as (a) arriving one file later.

## D20 · The predictors are four measurements and ninety-six pure-noise columns, and the class-assignment distance is pinned

**Decided 2026-09-05**, after the scenario was built on plain `iris` and its
central claim was measured for the first time.

**Alternative:** keep plain `iris` — four predictors — and soften the claim to
"an in-sample number is not an estimate", letting the gap be whatever it comes
out as.

Rejected, because on four strong predictors over 150 rows there is nothing to
overfit and therefore nothing to demonstrate. Measured at both cycles' own
settings on the shipped seed: resubstitution 0.8133 against an rdCV of 0.8000 —
**28 misclassified against 30**, a margin two flowers wide, inside what a change
of seed moves, and able to land the wrong way round. A demonstration whose sign
can flip in front of an audience is a liability on the morning it flips, and a
scenario that has to ask the reader to take its central lesson on faith is
teaching by assertion. With 96 `N(0, 1)` columns drawn independently of `Species`
the same comparison gives **0.9333 against 0.8200 — 11.3 points, 10 misclassified
against 27**. `n = 150` with 100 columns of which four carry signal is also the
regime the intended audience works in.

Two things only exist at p = 100, and both are worth more than the headline gap.
`MUVR2`'s variable selection is **vacuous at p = 4** — `nVar` 4 / 4 / 4 for its
min, mid and max models, which is not a selection — where at p = 100 it returns
9 / 12 / 17 and **five of the nine the min model keeps are noise**. Nobody has to
*infer* that those five are spurious: there was nothing in them to find. And
cycle 1's VIP table becomes honest about itself — the top 20 of 100, 16 rows of
noise, 8 of the 96 noise columns clearing the conventional VIP-of-1 threshold
in-sample. Stated precisely, because the overclaim is tempting: on this seed the
four measurements hold ranks 1–4 and **no noise column outranks a real
predictor**.

**Consequence — the comparison is now load-bearing, so the things that could
forge it are pinned:**

- **Both cycles must fit the same 100 columns.** Each script discovers the noise
  block by shape and then counts it against a literal `N_PREDICTORS <- 100L`, and
  HALTs otherwise. Without that, a generator that quietly stopped writing the
  noise columns would leave both cycles running, both reporting, and the optimism
  they exist to demonstrate gone — and cycle 1 fitting 4 while cycle 2 fitted 100
  would produce a "gap" that is mostly the two cycles reading different data.
- **The class-assignment distance is pinned, because it is a display choice worth
  more than the effect being taught.** Measured across mixOmics' three distances:
  at p = 4 they span 11.3 points at `ncomp` = 2 and 12.0 at `ncomp` = 3 — larger
  than the optimism gap itself. Cycle 1 names `max.dist` as a constant. The
  defensible claim is the weak one: **`max.dist` is never the highest** at any
  configuration measured, so the gap cannot have been manufactured by scoring
  cycle 1 generously. "Least flattering" would be false — at the shipped p = 100,
  `ncomp` = 2 the spread is only 4.0 points and `mahalanobis.dist` is 2.0 points
  *below* `max.dist`.
- **The pin cannot be symmetric.** `MUVR2` classifies with its own PLS-DA and
  exposes no distance argument, so there is nothing to match; the two numbers are
  not computed the same way. Cycle 2 carries `CYCLE1_DISTANCE` and checks it
  against cycle 1's own summary as a diagnostic. Change one and the other must
  move with it.
- **Every quoted figure is configuration-bound.** Change either cycle's `ncomp`,
  its distance or `nRep` and the numbers in this entry are stale. They are quoted
  with their configuration for exactly that reason.
- **`nRep = 3` is underpowered and the shipped seed is favourable, so the spread
  is quoted with the number.** Measured: BER at `nRep = 3` over three neighbouring
  seeds is 0.1800 / 0.2067 / 0.2067, and at `nRep = 10` it is 0.2133 / 0.2067. The
  shipped seed gives the lowest of the five, so 0.820 sits 2–3 points at the
  favourable end of its own resampling noise. Retained-set Jaccard between seeds
  is 0.53–0.75; the four morphometric columns are retained in every run. Nothing
  was selected for the number — the seed pre-dates this decision and is fixed by
  D16 — but quoting 0.820 without its spread would be quoting a lucky draw.

**This does not weaken D15**, and that was checked rather than assumed: the eight
verdict/rule/`needs` triples `gate_out()` returns were captured before the change
and compared against after, and came out identical; re-running `name_gate()` and
`content_gate()` over the artifacts the p = 100 cycle 1 writes today reproduces
the gate map finding for finding. Every gate demonstration
still fires from a **constructed** quantity — the fixed site allocation, cycle 1's
constant `ncomp`, cycle 2's component cap — and none reads a noise column. Delete
every noise column and the whole gate map would be unchanged while the scenario
stopped teaching anything about optimism.

**Relation to D16.** The noise draw sits under D16's seed and is placed *after*
the specimen shuffle and the site allocation, so those consume the RNG stream
exactly as before; a draw inserted earlier would silently re-deal every specimen
code and site label while leaving the tally 62/55/3/30 and every assertion intact.
The columns are written at 3 decimal places, because content identity here is the
sha256 of raw bytes and an unrounded double is the one thing in the file that
could plausibly hash differently on another platform.

## D21 · The review-back leg places what it receives, and the baseline arbitrates

`stage_review.R` used to write only to `archive/review_incoming/`, never to the
tracked tree. Reintegration was a human running `cp`. Since 2026-09-06 the second
step is `--apply`, and it archives the bundle **and** places it.

**What the old design was protecting** was a real thing: output comes out of the
GDPR boundary, and a script deciding on its own that it belongs in your working
tree is not a decision a script should make. That argument stands. The mechanism
did not serve it.

- **The bump carried no information.** The dry run already names every file and
  says, for each, whether the local copy differs, matches or is absent. By the
  time the operator typed `cp`, no decision was left — only typing.
- **It produced the unsafe automation it was meant to prevent.** The obvious
  workaround is `cp -r archive/review_incoming/<id>/files/* .`, which has no drift
  detection, no backup and no journal. A speed bump people route around is worse
  than none, because the route around is unguarded.
- **It left received output with no common home** — one directory per bundle, for
  ever. The first question the first real Bianca rehearsal produced was "when do I
  copy these to the project root?", and the honest answer was "you don't, by
  design", which nobody wants.
- **It was the only leg with three steps.** `pack_transfer`, `postrun` and
  `move.sh` are all dry-run-then-do. This one was dry run, then stage, then do it
  yourself by hand.

**The judgement is preserved where it belongs**: in the dry run, which is the
review surface, and in `--apply` being a word you type. What is automated is the
*copy*, and it uses the baseline as arbiter — the same rule `move.sh` uses
inbound, decided by content and never by recency:

| local copy | verdict | what happens |
|---|---|---|
| absent | `NEW` | placed |
| identical to the bundle | `ALREADY` | left alone |
| identical to the **baseline** | `UPDATE` | placed; replaced bytes backed up |
| differs from both | `DRIFT` | **skipped** and reported |

`DRIFT` is the case the rule exists for. A local copy that no longer matches the
baseline carries local work, and choosing between two versions is not the tool's
call. Nothing is ever clobbered.

**The consequence that had to be fixed alongside it, in `sync_check.R`.** Before
this, local held none of the Bianca-owned subtree at all, so §12's "a wholly-absent
tracked subtree is INFO" covered it. Now that subtree on local is **present but
partial** — it holds what the gate passed and never what it withheld — and that
rule, deliberately keyed on the *directory* being absent so that a wrong-way
`rsync --delete` stays fatal, cannot see the difference. So a second, narrower
exemption: **a missing row in a tracked subtree this host does not push is INFO on
a host that does not own the sensitive tree.** Scoped to non-push subtrees and to
consumers only, because the hazard the first rule guards against is exactly the
one being reopened. On Bianca, where that subtree is authored, every missing row
stays fatal.

**Cost, stated rather than hidden.** On a consumer, a catastrophically emptied
Bianca-owned subtree now verifies clean. Accepted: on that host it is a mirror of
another host's output, the authoritative copy is Bianca's, and the baseline still
records what should exist. The same loss in `analysis/`, `src/` or `doc/` — the
push dirs, which local authors — remains fatal, which is where it matters.

**A second consequence, found the same day and fixed 2026-09-07.**
`pack_transfer.R` needed the same treatment for the same reason, and for one
cycle it did not get it. Because the baseline does not advance when `--apply`
places, the *next* pack dry run found files in `results/` the baseline had never
heard of, classified them as local edits, and printed a NOTE telling the operator
to *"reconcile them through review-back"* — the leg that had delivered them
minutes earlier. Nothing was ever shipped by this (`results/` is not a push dir)
and it cleared itself once Bianca's next baseline arrived, which made it harder
to diagnose rather than easier: by the time anyone looked, it was gone.

The fix is to give the packer the evidence it was missing rather than to soften
what it reports. `--apply` already writes `STAGED.tsv`, and writes it **last**, so
its presence means placement completed; it records the path and hash of every
file placed. `pack_transfer.R` now subtracts those from the drift set. **Keyed on
path *and* hash**, which is the part that matters: a received file the operator
subsequently edits no longer matches its ledger row and is reported again, so the
NOTE still does the job it exists for. A key on path alone would have silenced
that file permanently, which is the failure this whole leg is built to avoid.

That read is the one deliberately non-fatal read in the packer. An unreadable or
truncated ledger contributes nothing and the pack proceeds — the worst case being
the false alarm it was added to remove, which is a better trade than a packer that
refuses to run because a file in the archive is malformed.

---

## D22 · The outbound content scan covers code and documentation too, and a hit withholds

**Decided 2026-09-08**, by the operator, after the scope was measured rather than
argued. Answers a question that had never been asked either way.

Gate 4 — the check that reads what is *inside* a file rather than its name — was
`results/`-only from the day it was added (2026-09-01, after a hand review found a
sub-threshold cell count in a file whose path was clean). The exemption for
everything else was justified in the source by a sentence about the **allowlist**,
gate 3: *"code and documentation are not subject to the outbound allowlist."* True
of gate 3, carried across to gate 4 without a reason of its own.

**What that left open.** A `doc/` or `analysis/` file authored *on Bianca* travels
outbound with its contents never inspected. Rename it `doc/DR904_notes.md` and the
name gate stops it instantly; put the same string *inside* `doc/analysis_notes.md`
and nothing looks. The operator's reason for closing it is the one that matters
here and is recorded verbatim: *"I think that I may make errors in both doc and
analysis — and it would be good to have the bianca filter fire on potential errors
so that I can clean stuff up."* Notes typed while looking at data are exactly where
a participant code gets written down.

**Alternative rejected: scan and WARN, letting code and docs travel noisily.** It
was the recommendation, on the reasoning that these files are *authored* by the
operator — who is the one person able to tell an example from a mistake — where
`results/` is machine-generated and unread, which is what makes withholding right
there. Rejected deliberately, and the operator named the reason: *"I totally accept
the cost of writing a manual override — that's going to track the choice and keep
the audit trail."* A warning leaves no record; an override row is a dated,
hash-pinned, signed artifact that travels in the bundle. The audit trail was worth
more than the friction. **This is D8's logic applied to a second surface**: an
exception is a reviewed row, never a flag.

**The cost is measured, not estimated.** Running the real `content_gate()` over the
files the tutorial shows leaving Bianca as `CODE-CHANGED`, with the scenario's
identifier shapes loaded:

```
scenario/iris/cycle1/01_plsda_mixomics.R   WOULD HOLD  content:M1:specimen_code; content:M2:small_count
scenario/iris/cycle1/00_make_specimens.R   clean
scenario/iris/cycle2/02_plsda_muvr2.R      clean
doc/{identifiers,allowlist,sensitivity_overrides}.tsv   clean
```

So exactly one file is affected today — and it is the tutorial's own analysis
script, which legitimately contains specimen-code examples and a small count
because it is the script that *generates* them. It will need a reviewed override
row, and the tutorial gains a step that teaches the mechanism on a real case
rather than a contrived one. That is a fair trade and arguably an improvement.

**THE SELF-REFERENCE TRAP, and why the three policy files must be exempt.** They
measure clean above only because they ship empty. `doc/sensitivity_overrides.tsv`
records that `n=2` in `tuning_note.txt` is a false positive — and the row stating
that contains the string `n=2`, which M2 matches. Content-scanning it would
withhold **the file that records reviewed exceptions, for containing the string it
exempts**, and the only way to release it would be another row in the file that
cannot travel. The same holds for `doc/allowlist.tsv`, whose rationales describe
what they exclude, and for `doc/identifiers.tsv`, which is a list of the shapes
being detected.

This does not appear until someone actually uses the override mechanism, which is
why it is written down here rather than discovered on Bianca. The exemption is
**definitional, not a convenience**: these files' content *is* a description of
the thing the scan looks for. `NAME_GATE_EXEMPT` (`name_gate.R:147`, extended
per-run at `postrun.R:548`) is the existing precedent for a path being outside a
check, and the mechanism to reuse.

**What is NOT changed.** Gate 3 stays `results/`-only — code and documentation
remain outside the outbound allowlist and its default-deny, which is what that
original sentence was actually about. Only gate 4 widens.

**Consequence for the `unscannable` flag.** Under the old scope, `unscannable =
FALSE` on a `doc/` binary was honest: the gate never ran, so nothing failed to
scan. Widening makes the gate run, so a binary in `doc/` becomes *genuinely*
unscannable and must be flagged and reported like one in `results/`. The date
field the operator asked about in the same breath already exists and is already
enforced — `reviewed_on`, validated against `^[0-9]{4}-[0-9]{2}-[0-9]{2}$` at
`overrides.R:102` and `postrun.R:175`, and echoed into `REVIEW.md`.

### D22 addendum, 2026-09-08 — the measurement was too narrow, and the real cost is larger

Written the same day, while implementing D22 (T-29). **The decision stands; its
cost does not.** The number recorded above — "exactly one file changes verdict" —
came from a probe that looked only at the files the tutorial shows leaving
Bianca. `TRACK_DIRS` is `analysis/ src/ doc/ results/`, so every source file in
this repository is eligible to travel outbound, and gate 4 now reads all of them.
Sweeping the whole tracked tree instead:

| policy in force | files that would be WITHHELD |
|---|---|
| the live `doc/identifiers.tsv`, shipped empty (M1 unconfigured) | **10 of 41** |
| the scenario's shapes (M1 configured) | 11 of 41 |

**Those numbers are a correction, made 2026-09-08 within the hour, and the first
attempt is worth recording because it failed in the same direction twice.** The
sweep that produced this addendum reported *12 of 47* — but it walked
`scenario/` as well, and `track_dirs = analysis src doc results`, so nothing
under `scenario/` can leave by this leg at all. Two of the twelve could never
have travelled, and the denominator was inflated by the same mistake. So the
paragraph that corrected D22's estimate needed correcting itself, for a
narrower version of D22's own error: **measuring a wider set than the one the
gate actually sees.**

Every one is a false positive, and they fall into two classes that want different
answers.

**Class 1 — files that describe or test the rule. NINE of the ten.**
`doc/DECISIONS.md` (this file), `doc/IRIS_SCENARIO.md`, `doc/TASKS.md`,
`src/name_gate.R`, and five `src/tests/test_*.R` files. They contain the strings
the gate hunts for *because* they document them — this very paragraph is an
instance. It is the same self-reference trap as the three policy files, only
wider, and it cannot be fixed by a longer exemption list: "files that discuss the
policy" is not mechanically definable, and a list that grew to cover them would
be a list of everything anyone had written about the gate.

**Class 2 — `n=<digit>` as an assignment, not a count. ONE file, two lines.**
`src/move.sh` is withheld on: `local mode="$1" root days n=0 d` and `n=0;
tmp="$ddir/.sync_tmp…"`. Those are shell variable initialisations. `M2_MARKED` is
`(^|[^A-Za-z0-9])n[=_]?([0-9]{1,3})([^0-9]|$)`, which was written for prose and
for filenames, where `n=3` means a group of three. Read against *code* it also
matches every counter named `n` below `small_cell`. `n <- 3` and `n = 3` do not
match (the pattern allows no space), so R style is largely spared and bash style
is not. This class is not self-reference at all — it is a detector meeting a
context it was not designed for.

**Two consequences of the corrected count, and they cut against each other.**
First, **the two classes do not line up with the code-versus-prose axis** that
T-30 option B narrows along: class 1 spans `src/` (the five test files) and
`doc/` (the three design documents) equally, and class 2 is a single file. So
dropping M2 on code bodies releases seven of the ten, but five of those seven
are released for the wrong reason — they are class 1, not class 2 — and the
three `doc/` files stay withheld. Second, **nine of the ten are this template
repository auditing itself.** A downstream project has none of them: its `doc/`
and `src/tests/` hold its own material, and the tool's own source arrives
inbound and so is never ahead of the baseline outbound. The realistic
false-positive rate for an actual user is therefore near zero, which makes
option B a smaller win than the first figure implied — it removes noise from
this repo's maintenance, not from a user's exchange.

**The consequence that matters, and it is not in the tutorial's favour.** The
iris scenario's step 7 recommends **Option A: fix the producer on Bianca, and let
the corrected script travel home in the same review bundle**. Under D22 that
script — `analysis/01_plsda_mixomics.R` — is WITHHELD, on
`content:M1:specimen_code` from its line `QC_SPECIMEN <- "IRIS-SPC-0042"` and on
`content:M2:small_count` from three comments. The step-7 edit does not touch any
of those lines, so the fix does not clear it. So the tutorial's recommended path
now requires the operator to write a reviewed override row for their own analysis
script in order to get their own fix home — and the row is hash-pinned to bytes
they just typed, so **it cannot be pre-printed in the tutorial and must be
written afresh on every Bianca-side script edit**.

That line had a comment beside it asserting it was safe *because* code was not
content-scanned. The comment was correct when written and is now corrected in
place — a comment cannot check the claim it makes, which is the more general
lesson and the reason this is recorded rather than quietly fixed.

**Not decided here.** Whether M2 should apply to code bodies at all is a
DETECTOR question, not the SCOPE question D22 settled, and it is left open as
**T-30** rather than folded in — narrowing a detector to make a cost acceptable
is exactly the move CLAUDE.md forbids doing quietly ("do not weaken a gate to
make a test pass"). What is implemented is what was decided: gate 4 reads code
and docs, a hit withholds, the three policy files are exempt.

---

## D23 — the tool is ported to Python, targeting `/usr/bin/python3` 3.6.8

**TIMING CHANGED 2026-11-26 by the operator: the tool serves Bianca only, and the
port is deferred until Arrhenius is actually in use** (probably in parallel with
Bianca, which stays in use for years). The reasoning below still holds for that
day; it no longer orders today's queue. See `TASKS.md`, constraints table, and T-32.

**2026-09-08. Decided by the operator after a day of measurement. This supersedes
no earlier decision — R was never chosen on the record; it was inherited from the
project the tool was lifted out of.**

**The question.** Not "is Python nicer than R". It is: *what language can one
codebase use to run on **both** secure platforms, with nothing loaded?*

**What made the question live.** Until 2026-09-08 there was one secure host. There
are now two: Bianca continues at Uppsala University with permanent access, and
**Arrhenius Sens** arrives in October 2026, taking most of the operator's projects
end-2026/early-2027. This is not a migration. It is a coverage requirement.

**PROVENANCE OF THE FACTS BELOW, because it is uneven and the difference matters.**
The Bianca column was measured. The Rocky 9 column, and the Python and git version
claims throughout this entry, are stated from knowledge and **were not
independently verified** — a fact-checking pass was launched on 2026-09-08 and
died on a session limit before returning anything. Treat every Rocky 9 number as
provisional until someone runs the one-liners on the real system. **The decision
does not rest on any of them individually**; it rests on R being absent from the
base repositories of both distributions, which is the one claim to check first if
you check only one.

### The evidence

Bianca runs **CentOS 7**, Arrhenius will run **Rocky 9** — confirmed by the
sysadmins. Every portability floor in `CLAUDE.md` is a consequence of the first of
those, which is why they always looked arbitrary and never were.

The Bianca column is **measured**, on a login node and on an `interactive` compute
node, 2026-09-08, identical on both. The Rocky 9 column is the distribution's
shipped package set — a strong expectation, **not a measurement**; re-run the same
one-liners on Arrhenius when it exists and correct this table if it is wrong.

| | Bianca (CentOS 7) | Arrhenius (Rocky 9) | binding floor |
|---|---|---|---|
| `/usr/bin/python3` | **3.6.8**, stdlib verified (`hashlib pathlib csv tarfile re`) | **3.9.x** | **3.6.8** |
| `python` unversioned | 2.7.5 | **absent** — no Python 2 in RHEL 9 | never invoke `python` |
| bash | 4.2 | 5.1 | **4.2** |
| `git` | **1.8.3.1** (2013) | 2.31–2.43 | **1.8.3.1** |
| R | 3.6.0, base only, **site-installed** | **not in base** — EPEL or a site module | **unknown** |
| `sha256sum` | present | present | present |

### The decisive argument, in one line

**Python is guaranteed by both operating systems. R is guaranteed by neither.**

RHEL 7 ships no R and RHEL 9 ships no R. Bianca has R 3.6.0 because someone at
UPPMAX installed it — a site decision, not a platform property. On Arrhenius R
will be EPEL or a module, and if it is module-only then the tool's defining
property, *runs with nothing loaded*, fails on the platform most of the work is
moving to, with a module name that differs per site. That is the portability
problem the port exists to solve, arriving from the one direction the operator
cannot control.

Everything else that favours Python is real but secondary, and would not have been
sufficient on its own: `hashlib` retires the external `sha256sum`/`shasum`/
`openssl` discovery fallback that exists only because base R 3.6 cannot hash;
`src/config.sh` disappears and with it the second `sync.conf` parser, subsuming
T-02; and the SIGPIPE pipeline race — the nastiest defect this project ever found,
invisible on a local disk and fatal on Lustre past a 64 KiB pipe buffer — is
**structural to bash** and simply does not exist in Python.

### Why 3.6.8 and not 3.9

Bianca persists, so the **intersection** binds. Python written for 3.6.8 runs on
3.9; the reverse is false. One codebase therefore covers both hosts, and the same
tool can drive both ends of a project's move between them.

The 3.6 → 3.9 span is the mildest available for a base-stdlib, byte-oriented tool:
every sharp edge is 3.10 or later — `collections.Mapping` aliases removed in 3.10,
the PEP 594 "dead batteries" removed in 3.12, invalid string escapes hardening in
3.12 (so every regex is a raw string, which is correct anyway). The one genuine
cost is the loss of a global UTF-8 escape hatch: `-X utf8` / `PYTHONUTF8` is 3.7+,
so on 3.6 an unset `LANG` makes `open()` default to ASCII and a UTF-8 byte raises.
The mitigation is the discipline this protocol already requires — read binary,
pass `encoding=` explicitly — because content identity is the sha256 of raw bytes.

### Rejected alternatives, and why

**git (or `git bundle`) as the versioning substrate.** Rejected on three counts,
any one sufficient. (i) The intersection is git **1.8.3.1**: SHA-1 only, and
predating the `sha1dc` collision detection added in 2.13 — adopting it would
*downgrade* the integrity primitive of a protocol whose entire contract is a
shared sha256. (ii) git's unit of transfer is a **range of history**; the outbound
unit here is a **reviewed set of files**. History carries content that was
reviewed, rejected and deleted — D13's own insight turned into an egress channel.
(iii) Invariant 2 says *never merge*; merging is git's headline feature.

**`git-secret` / `git-crypt`.** A category error here. They make *carrying*
secrets safe. The requirement is **not to carry them**: encrypted or pseudonymised
personal data is still personal data, and moving it off an approved environment is
still a transfer.

**Targeting a module-loaded Python** (Bianca offers up to `python3/3.13.11`).
Rejected: module names and versions differ per site and over time, which forfeits
exactly the portability being bought, and stacking a Python module beside
`R_packages/…` invites `PATH`/`LD_LIBRARY_PATH` interference for no gain. Permit a
newer interpreter; never require one. The exception is T-19's batch scan of large
files, where a submitted job may load whatever it likes.

**Two implementations — keep R for Bianca, write Python for Arrhenius.** Rejected.
Two implementations of a disclosure gate is the worst outcome available, and it is
worse than 3.6-era syntax by a wide margin.

**A full bash implementation.** Rejected by the SIGPIPE class above, and by 1,318
lines of `move.sh` being the evidence for how that goes.

### The price, stated rather than minimised

**5,709 lines of source and the whole assertion suite** (988 at the time this was
written; `CLAUDE.md` carries the current count, and the `888` originally written
here was a slip), rebuilt in a language whose failure
modes differ, on a boundary that **has already carried real data**. The assertions
are the asset, not the code: each encodes something that actually broke. They port
as *specifications*; the code does not.

Two further costs are accepted knowingly:

- **The regex engine changes.** `doc/identifiers.tsv` holds operator-authored
  PCRE, evaluated by R with `perl = TRUE`. Python's `re` is a different engine and
  notably has **no POSIX bracket expressions** (`[[:digit:]]`). This is mostly
  defused by D9: the file **ships empty**, so there is no corpus to migrate and
  Python `re` becomes the documented contract from day one. The single exposure is
  the existing the originating project project's shapes, which need one revalidation pass.
- **A python-first team will break a 3.6 floor** far more casually than an R team
  breaks R 3.6.0, because modern Python idioms are everywhere. Mitigated by the
  discipline already in force: run the suite under the exact floor interpreter as
  well as a modern one — the R 3.6.0 / R 4.6.1 habit, transferred one-for-one —
  and add an automated version check (`vermin` or equivalent).

### How it is de-risked

**Bianca keeps R 3.6.0 permanently, so the differential oracle never expires.**
That is the single fact that makes this affordable, and it is why the port happens
*before* any project moves rather than during a move: changing language and
platform in the same window destroys the oracle, because a disagreeing hash cannot
then be attributed to either.

1. **Differential testing against the R implementation as the oracle** — both run
   over the same trees, asserting identical manifests, verdicts and content hashes,
   byte for byte.
2. **Frozen fixtures from a real exchange.** A live oracle only exists where R
   runs. Capture real manifests, bundle contents, verdicts and hashes from an
   actual Bianca run (T-26 is the moment) and commit them as test vectors, so the
   Python side must reproduce known-good bytes from a real platform rather than
   merely agree with a copy of itself. This is already the project's idiom — the
   tutorial's console blocks are captured from real runs, never hand-written.
3. **The gates go last and get the most scrutiny.** Gates 1–4 are the highest-stakes
   code in the repository.
4. **A bash shim survives, deliberately.** The placer is the one component whose
   interpreter availability is a *correctness* question rather than a convenience:
   it runs from inside a bundle before anything is installed. So roughly twenty
   lines of bash check for `python3`, print a real `HALT` naming what is missing,
   and `exec` the Python placer. Invariant 4 is preserved on the single machine
   dependency that could bite; the other ~1,300 lines move.

### What this does NOT change

The protocol is unchanged. The four things that must not break, invariants I5, I8,
I11 and I13, the four gates and their order, the verdict vocabulary, the epoch and
baseline semantics, the wharf model, and every policy decision D1–D22 are all
**language-independent** and carry over verbatim. This decision is about the
implementation language and nothing else.

The third `sync.conf` parser — `readSyncConf()` in the operator's machine-wide LLM
egress hook, written in JavaScript and outside this repository — is unaffected and
still reads `push_dirs` only.

### Consequences for the queue

**T-01, T-02, T-14, T-18 and T-20 must not be built in R.** All five are plumbing
reshapes that the port would redo or subsume; T-02's two-parser problem disappears
with `config.sh`. **T-20 is additionally wrong as specified** — renaming
`supr_user` to `uppmax_user` names the centre that runs *Bianca*, which will be
wrong on a second platform; the key wants a role-based name.

### The one thing still open, and why it does not block this

Whether Arrhenius provides R with no `module load` is unknown. **It does not change
this decision** — the coverage argument stands on the distro facts already. It
determines only whether the port is *also* forced: if there is no default R there,
the current tool cannot run on the platform most of the work is moving to, and the
port becomes the condition for the tool remaining usable at all.

**The adversarial pass on this entry was designed and never ran.** Four checks —
the distro facts, the Python and git version claims, a red team on the
"language-independent" claim, and a repo-consistency sweep — were launched on
2026-09-08 and died on a session limit. The facts are flagged above; the
unexamined DESIGN assumptions are enumerated under T-32 in `doc/TASKS.md`, and
the one that could break I8 silently is manifest row order. **T-33 (the suite
vacuity sweep) is a prerequisite for the port**, because those assertions
become its specification and at least one of them was recently found unable to
fail.

---

## D24 — the M2 narrowing: tried 2026-09-08, REVERSED 2026-09-09

**CURRENT STATE: there is no exemption. The outbound content scan reads every
tracked file's contents, the tool's own source included, for both rule families.**
The gate withholds its own source, and that is now the accepted cost rather than a
defect to be engineered around.

**What reversed it, and the first reason is the one that matters.**

1. **The exemption could only ever fire on a host-edited tool file.** Gate 4 is
   called from exactly one place, inside `gate_out(ahead, ...)`, and `ahead` is
   NEW + CHANGED against the baseline. An *unchanged* tool file is never scanned
   because it is never in a bundle at all. So the population the exemption
   covered was precisely: files created or edited **on the secure host** — for
   which "it arrived inbound, so it is not a data artefact" is false by
   construction. Combined with the D22 addendum's own measurement (nine of the
   ten affected files exist only in this template), the narrowing bought a
   downstream user nothing and applied only to the risky case. Found by testing
   an external reviewer's hash-pinning proposal, which collapses to the same
   conclusion: pin against the baseline and the exemption covers the empty set.
2. **A reproduced bypass.** A data table written into a real tool filename
   travelled with M2 off. **Bounded, and the bound is worth recording:** postrun
   *sources* some of its own files, so clobbering `manifest_io.R` breaks the run
   instead of leaking. `config.sh`, `move.sh` and `stage_review.R` are not
   sourced by the outbound run and would have travelled.
3. **A reproduced marker hijack.** With the tool installed elsewhere, planting a
   file named `hash_util.R` in `src/` made the gate resolve its "tool directory"
   to the operator's own source tree — F1 again, through the marker. The cause
   was mine: the helper added for D24 used only a candidate list, where
   `postrun.R`'s existing `.tool_dir()` prefers the actual script directory. The
   new helper was weaker than the one already in the codebase.
4. **The premise contradicts published practice, checked at source.** The ONS
   Secure Research Service states, verbatim: *"Code comments must not be
   disclosive in any way - for example, result returns 5, John Doe returned"*,
   and *"Normal statistical disclosure control (SDC) checks will be applied to
   any code being shared within the code library."* A comment reading
   `n=3 remained` is exactly that class. Code is a checked output category in
   every framework two independent reviews could find; no framework carries an
   "it is code, not data" exemption. (URL fetched and the quotes confirmed
   on the page, 2026-09-09.)
5. **Both of the justifying beliefs were unsupported.** No source was found for
   "publication-eligible, therefore less checking", nor for "reporting a narrowed
   scan substitutes for scanning uniformly". The load-bearing argument — that
   noisy rules get circumvented — has **no evidence in the output-checking
   literature**; it rests on transplanted warning-fatigue research from usable
   security (Sunshine et al.'s SSL warning study, Anderson/Jenkins on
   habituation, NIST on security fatigue). Real work, different domain. The
   original entry presented it as though it were domain evidence. It is an
   analogy, and is labelled one here.

**WHAT IS KEPT, because it was never about the narrowing.** `rules_applied` and
its reporting survive: `content_gate()` still returns which families read the
bytes on all five branches, `REVIEW.md` still names them instead of saying only
"scanned and nothing matched", `CONTENTS.tsv` still carries `scanned_for` so the
receiving host can see it, and the sentence is still emitted on the *overridden*
branch, which used to skip it. That machinery is what would make a future
narrowing visible rather than silent, and `test_name_gate.R` now carries a
**tripwire**: every file whose bytes were read must report both families, swept
over the real tracked tree. Reinstating an exemption without updating the report
fails seven assertions, that one included.

**The cost of reversing, stated plainly.** The gate withholds its own source
again — this file's own `_n3` example, `move.sh`'s loop counters, and the test
files that quote the patterns. For a *downstream* project that costs nothing,
since its tool files are never ahead of the baseline. For maintenance of this
template it costs reviewed override rows in the maintainer's own clone, which is
option A from T-30 and was the conservative choice all along.

**The `scanned_for` column is a PROVISIONAL KEEP, decided 2026-09-09.** It is a two-host bundle-format change made while narrowing one rule, which is a wider
blast radius than the task asked for -- T-02 exists because two-host schema
changes are hazardous. Backward compatibility was verified (`stage_review.R`
tests its schema with `%in%`, a subset test) and it changes every `bundle_id`.
The operator chose to keep it and revisit **if it causes a problem**, rather
than settle it now. So: if a bundle-format or `bundle_id` question surfaces --
especially during T-02 -- this column is the first thing to look at, and
removing it is an isolated change.

**The packets, the responses and the adjudication are in `devel/reviews/`** --
outside the tracked tree, so they never travel, and outside `push_dirs`, so the
egress hook does not govern them. Read
`devel/reviews/2026-09-09_D24_adjudication.md` before acting on anything a
reviewer said: it records which claims were tested and which did not survive.

**On the two reviews, because their reliability is itself a finding.** The
literature review was careful and explicit about what it could not find. The
adversarial review produced three findings that do not reproduce — its accidental-
leak scenario named files that were never exempt, its marker-hijack test targeted
a directory that is not a candidate, and its claim that string path comparison
fails toward *under*-scanning is wrong in direction (every non-canonical form
fails safe, verified). It rated all seven answers HIGH confidence and labelled the
false one a THEOREM. Its most valuable contribution was not a finding at all but
an omission it raised: hash-pinning, which is what exposed point 1. Weight
accordingly next time: the citation-backed reviewer beat the confident one, and
where they contradicted each other — the adversarial review proposed stripping
comments before scanning, which is precisely the surface ONS names — the citation
won.

---

## What was tried, kept below as the record

### The original ruling, 2026-09-08 — M2 stops reading the CONTENTS of `src/`

**2026-09-08. T-30 option B, at `src/` granularity. Chosen by the operator.
This is a DELIBERATE WEAKENING of gate 4, and it is recorded as one** — CLAUDE.md
forbids narrowing a gate quietly, and the whole value of this entry is that the
cost below is written down beside the benefit.

**Alternatives, all three of which were live** (the full statement is in T-30):

- **A — leave it.** M2 fires on code bodies; every false positive gets a reviewed
  override row. Honest and conservative. Cost: an override row per affected
  script, hash-pinned to bytes the operator just typed, so it can never be
  pre-written and must be redone on every edit.
- **B — M1 only on code bodies.** Chosen, and narrowed further to `src/` alone.
- **C — keep M2 on code but require the marker to be prose-shaped.** Rejected as
  the most dangerous of the three: it makes the detector's behaviour depend on a
  guess about syntax, expressed as a regex, per language.

**The ruling.** `content_gate()` takes an `m2` argument defaulting to
`!startsWith(path, "src/")`. M1 is unchanged everywhere. The NAME gate is
untouched: `src/within_DR_V2_n3_lm.R` still halts on its path, because a name
discloses through a listing (I5).

**Why `src/` and not `src/ analysis/ doc/`.** *(The premise in this paragraph was
corrected on 2026-09-09 — "never a data artefact" is overstated, and the fix
changed the predicate from a directory to the tool's own file list. Read the
revision section below before relying on anything here.)* `src/` is the transfer
tool's own source. It is authored on the local host, arrives on the secure host *inbound*,
and is therefore never a data artefact: a token like `n=0` in it is a loop
counter, twice in `move.sh` alone. `analysis/` and `doc/` are the operator's own
work, where a count is a count of people — and they are half the reason D22
widened this scan at all, in the operator's own words: *"i think that I may make
errors both in both doc and analysis."* Narrowing them would have given back
exactly what D22 was for.

**What it buys, measured on the tracked tree** (the corrected figures from the
D22 addendum, not the overstated first pass): 7 of the 10 withheld files travel
again. **And the honest qualifier: 9 of those 10 are this template repository
auditing itself** — `doc/` design documents and `src/tests/` files that contain
the strings the gate hunts for *because* they document them. A downstream project
has almost none of them. So this removes noise from this repo's maintenance, not
from a user's exchange, and the realistic false-positive rate for an actual user
was already near zero. Of the seven released, five are class 1 (self-reference)
and are released *for the wrong reason* — the axis this option narrows along is
not the axis the two false-positive classes fall on.

**THE COST, stated plainly.** A genuine sub-`small_cell` count written into a
comment in the tool's own source now travels unflagged. That is a real hole and
not a theoretical one: someone debugging a gate refusal could write
`# only n=3 rows survived the filter here` into `src/postrun.R` and no gate would
stop it. Three things bound it, and none of them removes it: `src/` holds the
tool, not the study; the tool travels inbound far more often than outbound; and
M1 still reads every byte of it, so an identifier in the same comment is still
WITHHELD.

**The emblematic case, and the reason the ruling is not merely a convenience.**
Before D24 the content gate withheld **its own source**. `src/name_gate.R` was
WITHHELD on the `_n3` token inside the comment that exists to document the M2
rule. A gate that cannot ship the file that defines it is the clearest possible
statement of a detector meeting a context it was not written for.

**The narrowing is anchored to the repo-relative path form, and fails safe.**
`postrun.R` walks the manifest, so every path it gates is exactly `src/…`. A
caller passing an absolute path — `test_iris_scenario.R` does — gets the
*unnarrowed* gate, because `startsWith()` does not match. A default that is wrong
must be wrong in the direction of more scanning, never less. Pinned by assertion
rather than left as an accident of the prefix test.

**IT CANNOT BE SILENT, and that is a condition of the ruling rather than a
nicety.** `content_gate()` now returns `rules_applied` on all five of its return
branches, and `REVIEW.md` prints it: a narrowed file reads *"its CONTENTS were
scanned for M1 only"* where a fully scanned one reads *"scanned for M1 and M2"*.
Before this, both produced *"scanned and nothing matched"* — a sentence true of a
full scan and of a narrowed one alike, which is the T-03 defect class exactly: a
report claiming a check it had not done. The unread branches report
`character(0)`, never `NULL`, so an absent rule family cannot be confused with a
misspelled field name.

**What was watched failing, and against what.** Two assertions fail against
pre-D24 code — the tool's own source travelling, and the report saying "M1 only".
The edge pins (`analysis/` keeps M2, `doc/` keeps M2, `results/` keeps M2, M1
still reads `src/`, gate 2 still reads `src/` names) all *pass* against pre-D24
code, so they were proven by mutation instead, and the mutations are recorded
here because a test whose failure was never observed is a test of nothing:

| mutation | what failed, as it should have |
|---|---|
| `m2 = startsWith(path, "results/")` — the over-wide fix, dropping M2 for every non-`results/` subtree | **7 assertions** across both test files: `analysis/ KEEPS M2`, `doc/ KEEPS M2`, the both-families report assertion, D22's own existing assertion, and three in `test_name_gate.R` |
| `rules_applied = c("M1", "M2")` unconditionally — the report lies while the narrowing still happens | **2 assertions**: the REVIEW.md row assertion, and "it REPORTS that only M1 was applied" |

*The two counts in bold were corrected on 2026-09-09. As first written they said 3 and 1, because they were measured on `test_postrun.R` alone and written up as though they covered the suite — see the revision section below.*

**IT DOES NOT FIX T-31.** The iris tutorial's step-7 breakage is
`content:M1:specimen_code` on `QC_SPECIMEN <- "IRIS-SPC-0042"`, and M1 is
untouched by this entry. The recommended path still needs a reviewed override row
the reader must write themselves. T-31 was never blocked on *which* option was
chosen — only on the rule list the suggested row would name.

**A load-order defect found while writing the tests, and deliberately not fixed
here.** `content_gate()` calls `hash_mode()` from `hash_util.R`, but
`name_gate.R` sources `config.R` for itself and *not* `hash_util.R` — so a bare
`source("src/name_gate.R")` yields a content gate that errors on its first call.
Nothing had caught it because every existing caller happened to load
`hash_util.R` first. Queued as **T-35**: making the gate self-sufficient changes
what every caller loads, which is not this entry's business.

### D24 revision, 2026-09-09 — the narrowing keyed off the wrong thing, and the premise was overstated

**The ruling stands. Its implementation and one of its stated reasons do not.**
Two red-team passes ran the day after this entry was written — one hunting escape
routes around the narrowing, one hunting assertions that cannot fail. Between
them they reproduced three defects end to end. All three are fixed; this section
records them, because the first version of this entry read as settled and was not.

**F1 — the narrowing was anchored to the literal string `"src/"`, and the tool
does not have to live there.** `preflight.R:137` discovers the tool directory from
`c("src", ".", "tools", ".sync")`, and `postrun.R:62`, `pack_transfer.R:33` and
`stage_review.R:53` each carry the same comment: *"Resolve it rather than assuming
`src/`: this tool is meant to drop into projects that do not necessarily call that
directory src/, and hardcoding it is the same class of assumption the config file
exists to remove."* So a `tools/` install is an anticipated layout, and in it `src/`
is what it conventionally is — **the operator's own source**.

The consequence is this entry exactly inverted. Reproduced with the tool in
`tools/` and identical bytes in three files: `tools/tool_notes.R` WITHHELD,
`src/model_notes.R` INCLUDED, the string `3 patients` present in the bundle. The
benefit this ruling was bought for — that the gate can ship itself — was gone,
and the one tree that lost M2 was the one whose counts are counts of people. No
code change was needed to get there, only a config the tool advertises support
for.

**F2 — a directory is not a guarantee about what is inside it.** `deny_ext`
covers `rds`/`xlsx`/`parquet` but **not** `csv`, `tsv`, `txt`, `md`, `json`, so a
data table parked beside the tool travelled with M2 off, labelled `code/doc`:
`src/cohort_counts.csv` left with its sub-threshold counts intact. Gate 3 cannot
catch it either — `gate_out()` returns for everything outside `results/` before
the allowlist is consulted, which was verified under `gate_mode = allowlist`
rather than assumed. A directory *link* inside the tool's directory is worse:
`list_tracked()` walks straight through it, there is no symlink guard anywhere on
the tracked-tree side, and the linked bytes need never have arrived inbound at
all.

**So the premise in this entry was overstated, and the correction matters more
than the code change.** It said `src/` "is authored on the local host, arrives on
the secure host *inbound*, and is therefore never a data artefact". But
`postrun.R:56` — in this repository, before D24 — already said: *"A Bianca-side
edit to them is unusual (local authors those) and is reported prominently rather
than quietly bundled."* And `IRIS_SCENARIO.md` recommends exactly such an edit as
its Option A. **"Unusual" is not "never", and a justification that needs "never"
does not survive its own codebase.** This is the same failure mode as the comment
D22's addendum had to correct in place: a claim about the world asserted in a
comment that cannot check it.

**The fix, and it is what this ruling always said it meant.** The predicate is now
`.is_tool_file(path)` — the basename must be one of `TOOL_FILES` (the canonical
list of what the tool ships) *and* `dirname(path)` must be the resolved tool
directory, found with the same candidate list and marker file `preflight.R`
already uses. `dirname()` rather than a prefix, so a subdirectory never matches.
Both halves are load-bearing: the directory alone was F2, and the basename alone
would exempt an operator's own `analysis/postrun.R`.

`TOOL_FILES` is asserted against the real directory listing, because the nearest
thing to such a list before this was `TOOLS` in `test_postrun.R` and **it had been
missing `preflight.R` for as long as `preflight.R` existed**. A stale list here
does not throw; it silently stops narrowing one file, or starts narrowing one it
should not.

**F3 — non-silence is a condition of this ruling, and it was not met.** Three
surfaces, all now fixed:

- **the overridden row.** The scan sentence sat inside `if (!overridden[k])`, so a
  tool file released by a reviewed override row reported the override and nothing
  about the narrowed scan. The one file class this ruling narrows was also the one
  class that could travel with the narrowing unstated.
- **the dry run.** `rules_applied` reached `REVIEW.md` only, which `--pack` writes
  *after* the operator has decided. CLAUDE.md: *"The operator drives it, reads the
  dry run, and decides. Half of the design exists so that a human sees the plan
  before the write."* The dry-run table now carries `[contents scanned for M1
  only]` on the affected rows.
- **`CONTENTS.tsv`.** The receiving host parses it and had no way to recover the
  narrowing. It now carries a `scanned_for` column. Two things make that safe, and
  both were checked rather than assumed: `stage_review.R` tests the schema with
  `%in%`, a subset test, so an extra column passes; and no test pinned the column
  set. It does change every `bundle_id`, since `bundle_id_of()` hashes those
  lines — acceptable, because a bundle id is per-exchange and nothing persists one
  across tool versions.

**THE MUTATION TABLE ABOVE UNDER-COUNTED, and the error is the same shape as the
one D22's addendum records about itself.** The counts were measured on
`test_postrun.R` alone and written up as though they were the suite's. Re-measured
across both files: the over-wide subtree rule fails **7** assertions, not 3; the
lying `rules_applied` fails **2**, not 1; `isTRUE(m2)` fails 2, which was right.
The named lists were accurate as far as they went — the counts were of one file's
failures presented as the whole. **Measuring a narrower set than the claim
describes** is precisely what the D22 addendum had to correct in itself, in the
opposite direction.

**Two test defects found by the vacuity sweep, both fixed.** Of the 27 assertions
this entry shipped, **none was vacuous** — every one was observed failing under at
least one mutation of production code. But:

- **`test_name_gate.R` was blind to content-M1 entirely.** Deleting the M1 loop
  inside `content_gate()` left all 57 assertions in that file green. That is the
  property this entry's safety argument rests on — *"M1 still reads every byte of
  it"* — and it was covered only by a slow subprocess test in another file. A
  positive control now sits next to the preconditions.
- **the row-scoping of assertion 1b had no discriminating power.** This entry
  claimed the tightening mattered because "the loose one passed". Measured, no
  mutation distinguishes the scoped form from the unscoped one, because
  `src/tool_counter.sh` was the only narrowed file travelling on that host. Two
  narrowed tool files now travel, so an unscoped grep could be satisfied by the
  wrong row.
- also: the `if (length(EBID) == 1L)` guard silently dropped 11 assertions while
  the run reported a single failure. It now has an `else` that fails loudly and
  says how many did not run. This is T-33's shape, mitigated rather than absent.

**What was watched failing, this time.** The F2 pair and both F3 assertions fail
against the first implementation — verified by three mutations run on 2026-09-09,
which restored clean afterwards:

| mutation | failed, as it should have |
|---|---|
| predicate back to `!startsWith(path, "src/")` | both F2 assertions, plus the "withheld by the content scan, not the denylist" control (3) |
| scan sentence back inside `if (!overridden[k])` | F3a, the overridden row (1) |
| dry-run marker removed | F3b, the dry run (1) |

**ONE GAP, NAMED RATHER THAN CLOSED.** F1's regression test is at unit level, on
`.is_tool_file()` with an injected tool directory — which is where the logic
lived. There is no *end-to-end* test of a relocated install, because
`make_fake_tree()` hardcodes the four tracked directories and cannot build a
`tools/` layout. That harness limitation is **T-36**. Until it exists, F1 is
pinned by logic and by the shared discovery idiom, not by a run.

---

## D25 · "Unscannable" was one word for three situations, and for one of them it was false

**Decided 2026-09-09, closing the reporting half of T-04. The travel half stays
open, deliberately — see the end.**

**Alternative:** leave the single label, and answer T-04's "does an unread file
still travel?" with a verdict change (relabel to a new verdict, or promote to a
hold requiring a reviewed row).

`content_gate()` reported every file it did not read as
`binary -- contents cannot be scanned`. That sentence is a claim about the file's
nature, and the function that produced it had **not looked at the file**.
`hash_mode()` (`hash_util.R`) decides from the **extension alone**, against a
fixed ten-item `TEXT_EXT` — `r rmd md txt tsv csv json sh yml yaml` — which is
not a config key and never was. So `.svg`, `.py`, `.qmd`, `.sql`, `.html`,
`.tex`, `.log` and every extensionless file (`Makefile`, `LICENSE`, `.Rprofile`)
were all announced to the operator as binary.

**An SVG is the case that makes this concrete, and it is not hypothetical for a
project that plots.** An SVG is plain text. It carries one coordinate pair per
point and whatever label was written beside it, so a figure exported as SVG with
specimen codes as point labels holds those codes in readable ASCII. The name gate
reads the *name* and sees nothing; the content scan declines the *extension* and
reads nothing; and the operator was told the file was binary — which invites
"nothing to be done about a picture" rather than "then look inside it".

That is the **T-03 defect class inverted**: T-03 was a report claiming a check it
had not performed, and this is a report explaining a check it *could* have
performed as one it *could not*.

**What was built.** `content_gate()` now returns a `reason` on every branch, and
the extension branch takes one short look at the bytes to tell two situations
apart:

| reason | what it means | the operator's remedy |
|---|---|---|
| `binary` | NUL byte, or the probe does not decode as UTF-8 | open it and look; no rule can speak for a picture |
| `unlisted-ext` | text, but the extension is not one the scan reads | put the extension on the list, or look |
| `too-large` | the scan reads this extension and declined on size | raise `content_scan_max`, or split the file |
| `exempt` / `unreadable` / `scanned` | unchanged | — |

The console section is renamed `CONTENTS NOT READ` and grouped by reason, and
`REVIEW.md`'s equivalent section is grouped from **the same table** (`.UNREAD_GROUPS`
in `postrun.R`), because the two surfaces had drifted into describing the same
files differently and the reviewer at the far end should be told what the
operator was told. A reason outside the vocabulary is printed under
`reason not classified` rather than dropped — invariant 4 in miniature.

**The sniff, and why it is not just NUL.** Git's heuristic is "a NUL byte in the
first 8 KiB". The suite's own 4-byte PNG stub (`0x89 P N G`) holds no NUL, so
NUL-only would have called it text — the same false claim in the other direction,
and the test suite said so on the first run. The test is therefore: no NUL **and**
the probe decodes as UTF-8. A truncated 8 KiB window can end mid-character, so a
trailing run of high bytes is trimmed first; without that, every UTF-8 text file
over 8 KiB whose window split a character would be called binary. It errs toward
`binary`, which is the safe direction — that label sends the operator to *look*.

**THE COST, STATED.**

- **A latin-1 or otherwise non-UTF-8 text file is called binary.** Conservative,
  and it matches the old behaviour, but it is a wrong label of the kind this entry
  exists to remove.
- **The 8 KiB window can be fooled** by a file whose first 8 KiB are clean text and
  whose remainder is binary. Reading whole binaries to write one console line is
  not worth it; the accepted answer is that the label is wrong and the *behaviour*
  — nothing was read — is right either way.
- **One short extra read per unlisted-extension file**, on a filesystem chosen for
  being slow. Bounded at 8 KiB and only for files the scan was going to skip.
- **`TEXT_EXT` is now visible to the operator**, printed in the console note. That
  is deliberate — it is the remedy — but it means the ten-item list is now a
  documented interface, and shortening it is a user-visible change.
- **The tutorial's captured blocks change**: the section heading and its paragraph.
  Folded into T-31's single capture rather than paid for separately.

**WHAT THIS DELIBERATELY DOES NOT DO, and it is the larger half.**

**No verdict changes. Nothing is held that was not held; nothing travels that did
not travel.** That is not timidity, it is the cheap half being separable from the
expensive one, and the expensive one has a trap in it: the bundle selects rows by
verdict **equality** in three independent places (`postrun.R`, the `WITHHELD`,
`WITHHELD-UNNAMEABLE` and `INCLUDE` selectors) and nothing reconciles their sum
against the row count. A fourth verdict consumed by none of them yields a file in
no `CONTENTS.tsv`, no `WITHHELD.tsv`, no count and no `REVIEW.md` — visible only
in one console listing. Any verdict change therefore needs a reconciliation
assertion written alongside it, which **passes against today's code** and so
cannot be watched failing first.

**So T-04's original question stays open: should an unread file travel at all?**
Three things now bear on it that did not before, and all three argue for deciding
it later rather than sooner:

1. The population is **unmeasured**. Nobody has counted how many files in a real
   project exceed 5 MB or carry an unlisted extension. D22's addendum is the
   precedent for that estimate being wrong by an order of magnitude, twice.
2. The `too-large` remedy has a **hard ceiling**. `config.R` parses
   `content_scan_max` with `as.integer()`, so a value at or above 2^31 is `NA` and
   errors, and `name_gate.R` reads the file through `rawToChar()`, which an R
   string cannot hold past 2 GiB either. Meanwhile `config.sh` bounds the value
   only by "is it digits". So `content_scan_max = 3000000000` is readable by bash
   and unreadable by R — **a live two-parser divergence reachable by following the
   recommended remedy**, and it must be closed before that remedy is taught.
3. Holding a file pending a reviewed row is only worth doing if the row is a
   review. The project owner's objection, recorded because it is the right test to
   apply to any default-deny tightening: a project emitting many safe figures
   would need a hash-pinned row per figure per regeneration, "and the copy-paste
   may become automated and in practice lose its function". **A rubber-stamped
   override is worse than an honest label, because it looks like someone looked.**

**A separate question this exposed, not decided here.** `TEXT_EXT` predates D22.
D22 widened the *directories* the content scan covers; nobody widened the *file
types*, so the scan still declines `.py`, `.sql`, `.qmd`, `.html`, `.svg` and
`.tex` — several of which are ordinary analysis outputs. Whether `TEXT_EXT`
should grow, and whether it should become a config key, is a **gate-coverage**
question with a real cost (files that travel unread today would start being
scanned, and some would be withheld). It is queued separately rather than folded
in, on the same reasoning D22 used for T-30: changing what a gate *reads* is not
the same decision as changing what it *says*.

---

## D26 · `stage_review --apply` installs Bianca's manifest (T-13, return half)

**Decided 2026-11-18 by the operator, on four points the session proposed. Closes
the return half of T-13; the code-only half stays open — see the end.**

**Alternatives:** keep the hand copy of `doc/FILE_MANIFEST.tsv` home after every
`move.sh --apply` (the status quo); or install only when nothing was skipped as
DRIFT, which is the rule T-13 was postponed on in September.

Every review bundle already carries Bianca's baseline as `MANIFEST_BIANCA.tsv`
(`postrun.R`, "this is the manifest-exchange leg"). `stage_review.R` read it,
printed its epoch, archived it — and stopped. The hand copy was the only route
home, and the T-26 run showed what forgetting it costs: a cycle-2 pack built
against a stale baseline, five payload files instead of three, and an `A0 STALE
BASELINE` refusal caught only because the dry run was read. `--apply` now
installs it, under four rules.

**1. DRIFT does not block the install.** The baseline records what the two hosts
agreed was *exchanged*. It makes no claim about local's working tree, which is
expected to differ from it — local's edits are the next payload. The hand copy
this replaces had no condition at all. The case that looks dangerous is a file
edited on both sides while the review bundle was in flight: after the install,
local's next push carries its version, Bianca's copy differs from the installed
baseline, and `move.sh` skips it as DRIFT there — so no work is clobbered on
either host. **That premise is a test, not this paragraph:** `test_roundtrip.R`
cycle 3 drives exactly that case end to end. The narrower rule would have blocked
the install in the ordinary rhythm — editing code while Bianca computes — and sent
the operator back to the hand copy it exists to remove.

**2. When the incoming manifest is newer, placement is decided against it, not
against local's stale baseline.** This moves the arbiter of invariant 2, so it is
the part of this decision that changes what gets placed. The reason is the T-26
near-miss again: with local one epoch behind, a file local had pushed and Bianca
then changed differs from the stale baseline and is skipped as a "local edit"
nobody made. Against Bianca's manifest — which records the push — it is correctly
an UPDATE. Red test in `test_postrun.R`.

**3. Refusals, all decided before anything is written; the dry run prints the
plan.**

| situation | action |
|---|---|
| `MANIFEST_BIANCA.tsv` unreadable, or its (epoch, content_hash) differs from `BUNDLE_META`'s `base_epoch`/`base_content_hash` | **HALT** — the bundle disagrees with itself |
| same epoch as local, different content_hash | **HALT** — the hosts disagree about the same epoch, and placing against either would be a guess |
| older than local's | no install, a NOTE; placement against local's baseline as before |
| more than one epoch ahead | install, and the jump is printed (someone ran `sync_check write` on Bianca) |
| no `MANIFEST_BIANCA.tsv` in the bundle, or local's header unreadable | no install, a NOTE; placement as before |

Refusing the jump was considered and rejected: the manifest is Bianca's own,
verified against its header, and refusing would only send the operator to the
hand copy, which installs the same bytes with no check at all.

**4. The replaced manifest is archived first**, with `archive_manifest()`, the
function `sync_check write` uses for the same job. The install is copy to a
temporary file, re-hash, rename, re-read — and it runs after placement and
before `STAGED.tsv`, so an interrupted `--apply` is recovered by re-running it,
as before.

**What it costs.** `test_roundtrip.R` had asserted since Plan 2 that "local's
baseline is still 1: applying a review is not agreeing a baseline", followed by
the hand copy. That assertion is **rewritten, not weakened**: the hand copy is
deleted, and the epoch and content_hash equality that followed it — labelled
knowingly inert, because it compared a file with its own copy — now tests the tool.
**I11 is untouched**: it governs the host that receives a *candidate*. Bianca
installed this manifest only after a complete placement, and local adopting it is
the manifest-exchange leg the hand copy performed. `stage_review`'s console output
changes, so the tutorial's captured step-7/8 blocks join T-31's re-capture set.

**Not solved: two pushes with no review bundle between them.** Local still lags
after the first, and the second halts on A0 until the manifest is carried home by
hand. Closing that needs a receipt riding the wharf from `move.sh --apply`, and it
stays in T-13. It does not reduce the step count either — local can learn Bianca's
new epoch only from something that comes back — but it would turn an unchecked
copy into a checked one. *Closed by D27, without a receipt in `move.sh`.*

## D27 · A baseline-only review bundle when nothing else goes home (T-13, code-only half)

**Decided 2026-11-19 by the operator, who proposed it. Closes T-13.**

**Alternatives:** keep the hand copy for the code-only case (D26's status quo);
or have `move.sh --apply` leave the new manifest in the outbound wharf itself,
which saves one command on Bianca.

`postrun.R --pack` now builds a bundle even when nothing goes home, both when the
tree matches the baseline ("Nothing to review") and when the gate withholds every
file. That bundle has no payload and carries `MANIFEST_BIANCA.tsv`, so
`stage_review.R --apply` installs Bianca's baseline under all of D26's checks. The
second push no longer meets A0. `move.sh`'s closing advice now names this route
instead of the hand copy.

**Bianca does not know whether the baseline already went home, and does not need
to.** Packing one is always safe. If local already holds that epoch,
`stage_review` says "UNCHANGED: already holds" and writes nothing; if local is
ahead, the D26 "older" rule refuses the install. So `postrun` builds a
baseline-only bundle whenever nothing else goes home. Making it conditional on
"there was a push since the last bundle" would need state on Bianca that this
design does not need.

**Why not the `move.sh` route.** `move.sh` is bash. It would need a second writer
for the bundle format, a hand-written pair like `config.R`/`config.sh` with no
test keeping them in agreement. And a bundle it left behind would collide with the
next `postrun --pack` on the one-bundle-in-flight rule. `postrun` already writes
this format and the manifest is already one of its outputs. The cost is one more
command on Bianca.

**The bundle id.** Ids derive from the file list, and every empty list is the
same header, so the second baseline-only bundle ever made would have been refused
on local as already applied. With no payload, the id also hashes the baseline's
content hash, the withheld rows and the gone list. **Unnameable paths are left
out:** a hash of a name that must not travel is still derived from it. One edge
remains. A repacked bundle with the same baseline and the same lists gets the same
id, and local refuses it as "already applied", which is true. That refusal is loud
and harmless, and the operator deletes the bundle.

**No new disclosure.** The manifest already left Bianca inside every review bundle
and in the hand copy. The baseline's rows are name-gated before the bundle is
written, on this path as on any other.

**`stage_review`** accepts a bundle with no payload only if it carries
`MANIFEST_BIANCA.tsv`. With neither, the bundle carries nothing, and that is still
a HALT. Tests: `test_postrun.R` (packs with nothing to review, the dry run writes
nothing, install, "already", the empty refusal, distinct ids, everything withheld);
`test_roundtrip.R` cycle 4 (two pushes with nothing between, the second placed
with no A0); `test_move_sh.R` (the advice).

## D28 · The content scan reads any file whose bytes look like text, and reads it as bytes (T-37, T-44)

**Decided 2026-11-25 by the operator ("go with c"), after examples and edge cases.
Built 2026-11-26. Closes T-37 and T-44.**

**Alternatives:** (a) grow `TEXT_EXT` with `.svg .py .sql .qmd .html .tex .log
.xml`; (b) make `TEXT_EXT` a config key; (c) scan any file that D25's sniff calls
text. Chosen: (c).

**What changed.** In `content_gate()`, a file whose extension is not in `TEXT_EXT`
but whose first 8 KiB have no NUL and are valid UTF-8 now falls through to the
scan, under the same size cap. So the `unlisted-ext` reason no longer occurs. It
is gone from `content_gate()`, and its group is gone from `.UNREAD_GROUPS`
(console and `REVIEW.md`). Two unread reasons remain: `binary` and `too-large`.

**Why not (a) or (b).** `TEXT_EXT` also sets the manifest `mode` column through
`hash_mode()`, which `sync_check.R`, `pack_transfer.R` and `postrun.R` compare.
Growing it would report every existing `.svg`/`.py` as changed and re-send it, and
`pack_transfer.R` would HALT on any of them that holds CR bytes. (c) touches
neither: `TEXT_EXT`, `hash_mode()` and the manifest are unchanged, and a test pins
`hash_mode("x.svg") == "binary"`.

**The reading path first (T-44).** The sniff sees 8 KiB; the scan reads the whole
file. Before this, `content_gate()` read the file as a string in the session's
encoding. Measured 2026-11-25: under R 4.6.1 in a UTF-8 locale, one latin-1 byte
(a CSV saved by Excel on Swedish Windows) made every regex match nothing, with only
a warning, and the file was reported "scanned, 0 findings". A NUL byte was a raw R
error rather than a HALT. Now the bytes are read with NULs **deleted**, and the
string is marked `Encoding(txt) <- "bytes"`, so every regex, `substring()` and
line count works byte-wise. Deleted, not replaced by a space as T-44 first
proposed: UTF-16 text (Excel's "Unicode Text", PowerShell 5.1's `Out-File`) has a
NUL after every ASCII character, and a space reads `n=3` as `n = 3`. M2 misses
that, so a file that used to abort `postrun` (fail-safe) would have passed clean.
The price is that a lone NUL between two tokens no longer separates them.
Building it found a second defect of the same class:
M2's leading capture can hold one non-ASCII byte, and `as.integer()` on it is an R
error, so the numeric capture is now tested as ASCII digits before conversion. One
side effect, measured: in an M1 shape, `\b` and `\w` are ASCII on both R 4.6.1 and
3.6.0 in this mode. Before, 3.6.0 treated a UTF-8 letter as a word character.

**Known costs.**
- A self-contained HTML report (base64 images) carries about 31 false M2 hits per
  MB (simulated, 20 draws, range 20–46). It is withheld below
  `content_scan_max` (5 MB default) and travels unread, as `too-large`, above it.
- An SVG from base R's `svg()` probably draws text as glyph outlines, so "scanned,
  clean" says less for it than for a hand-written SVG. **Unverified**; check one file.
- The sniff's boundary is pinned, not moved. A file with an unlisted extension and
  one non-UTF-8 byte in its first 8 KiB is `binary` and unread, though a `.txt` with
  the same byte is read. It errs toward "binary", which sends the operator to look.
- Any short run of control bytes with no NUL is now text. One test stub (`c(1, 2,
  3)` as a `.png`) stopped standing for "binary" and was replaced with a real PNG
  signature. Real PNG, gzip (`.rds`) and most PDF headers still sniff as binary.

**Measured, and what is still missing.** Over this repository's tracked tree, with
the fixture M1 shapes: 4 tracked files lie outside `TEXT_EXT` (`.gitattributes`,
`.gitignore`, `.githooks/pre-commit`, `sync.conf`). All 4 are now scanned and
none is withheld. That is a template's tree, not an analysis tree, so it does
**not** settle T-37's "measured over a real tracked tree". That measurement has to
run on a real project with its own `identifiers.tsv`, by the operator, because
those trees are governed.

**Tests:** `test_name_gate.R`, the T-44 block (latin-1, NUL, UTF-16LE, non-ASCII byte
directly before the token, line numbers across mixed units) and the T-04/T-37
block (`.svg` with an identifier label, extensionless file, NUL past the sniff
window, the latin-1 sniff boundary, over-cap unlisted text, `TEXT_EXT` untouched);
`test_postrun.R` (a `.svg` point label withheld on the console, no unlisted group).
Under R 4.6.1 every behavioural assertion was watched failing before its change.
The adjacent-byte and UTF-16 cases were watched failing against the intermediate
builds they were written for (`as.integer()` on a captured byte; NUL to space). Two assertions are invariants and passed
throughout by design: `TEXT_EXT` untouched, and the latin-1 sniff boundary.

## D29 · An unread file is held where nothing else has judged it (T-04, option C + E)

**Decided 2026-11-26 by the operator ("go with C plus E"), after a page of ten
worked examples. Closes T-04's travel half.**

**The question.** Should a file whose contents nothing read still leave Bianca?
After D28 a file goes unread for two reasons only: it is **binary**, or it is text
**over `content_scan_max`**.

**Alternatives:** (A) travel, labelled, as before; (B) hold every unread file
until a reviewed row releases it; (C) hold over-cap text; (E) hold anything
unread outside `results/`. Last session's option D (hold data containers) is
already covered by the denylist.

**Chosen: C + E.** In `gate_out()`, a file that is unread and either over-cap or
outside `results/` is `WITHHELD` with rule `content:unread`. It is released by an
exact-path, hash-pinned row in the overrides file with that rule, and the console
prints the paste-ready row. The hold sits before the code/doc branch and the
`gate_mode = review` branch, so it applies in both gate modes.

**Why these two and not B.** An unread binary in `results/` reaches the allowlist
only if an operator-written class rule (`[.]png$`) admits it, and that rule is
the review of the class. Outside `results/` no allowlist rule ever applies
(`postrun.R`, gate 3 is results-only), and an over-cap text file has the shape of
a data table. In those two places nothing had decided anything. B would hold
every figure and need a new row per regeneration: the operator's D25 objection,
"the copy-paste may become automated and in practice lose its function".

**No new verdict.** A held file is plain `WITHHELD`, which `CONTENTS.tsv`,
`WITHHELD.tsv` and the unnameable count already account for. The reconciliation
check T-04 asked for is now in `test_postrun.R`: those three sum to the files
ahead, with no path in two of them. It passed before the change, by design.

**Known gaps, stated on the decision page:**
- In `results/`, an unlisted-extension text file with a non-UTF-8 byte in its
  first 8 KiB sniffs as binary and still travels unread if the allowlist admits it.
- Under `gate_mode = review`, an unread binary in `results/` still travels; that
  mode is the declared weaker posture.
- The "over the size cap" unread group now only ever lists override-released
  files, and its note no longer suggests raising `content_scan_max`. R and bash
  still disagree on values of 2^31 and above (D25); that is unfixed.
- The population is unmeasured. The first real dry run shows how many rows C + E
  asks for.
- A file released by a `content:unread` row outside `results/` is labelled `name
  gate OVERRIDDEN` in the table. That label was already imprecise for content
  overrides; it is not changed here.

**Tests:** `test_postrun.R` host `pr_t04_hold` (E holds a PNG in `analysis/`, C
holds an allowlisted over-cap `.tsv`, an allowlisted PNG in `results/` still
travels, paste-ready `content:unread` rows, one row releases exactly one file), the
reconciliation guard in host `pr_bianca`, and D22's assertion 4 rewritten, since
`doc/diagram.png` is now held rather than travelling unread. Under R 4.6.1 the six
behavioural assertions failed before the change. The two release assertions passed
before it by construction, so they were checked by mutation instead: with the
release branch disabled, both fail.

## D30 · `move.sh --apply` checks the whole tree, and a mismatch is exit 5 (T-16)

**Decided 2026-11-27 by the operator, while approving the plan
`doc/TASK_T16_tree_verify.md` ("approve as is"). Closes T-16.**

**The question.** The placer's last line told the operator to run `Rscript
src/sync_check.R verify` by hand. That is one more step, and one an operator can
forget. If `move.sh` runs the check itself, what should it do when the tree does
not match the baseline it has just installed?

**Alternatives:** (A) halt before installing the baseline; (B) install it and
exit 0, printing the verdict; (C) install it and exit a new status.

**Chosen: C, exit 5.** It means *placed in full, baseline installed, wharf
retired, but the tree does not match the new baseline*. The check runs on every
`--apply` that ends with the baseline installed: the normal path, and the ALREADY
APPLIED recovery path, which before this exited 0 without looking. It never runs
in a dry run or after a HALT or an exit-2 placement. **No opt-out flag.**

**Why not A or B.** The files this bundle placed were already re-hashed by the
scoped verify. A mismatch the full check finds is in files the bundle did not
touch. On Bianca that is usually results not yet sent home, which is the normal
state. A would block every push in that state. B would make the check weaker than
the manual step it replaces, because a script or an operator reading only the
exit status would see success.

**Bash, no R.** The bundle routinely replaces the R files, so R may be absent or
mid-replacement while the check runs. `tree_verify` follows `sc_verify`'s rules
(DIFFER, MISSING with the absent and foreign-subtree exemptions, UNTRACKED,
DENYLIST) and prints the same verdict lines. The text/binary classifier
`hash_mode_sh` lives in `move.sh`, not `config.sh`: `move.sh` sources the
*installed* `config.sh`, so on the first exchange that ships this check a new
function there would not exist yet. The phase-C messages say the placement is
complete if the check itself is interrupted, and the journal writes `TREE_VERIFY
INTERRUPTED`, not `ABORTED`.

**Known divergences from R, stated in `move.sh`:** a symlinked directory below a
start point is not followed (its files show as MISSING, a loud false alarm, never
a silent pass); a non-portable name is listed as UNTRACKED where R stops with an
error; an unreadable file is marked `(could not be read)` on its DIFFER line.

**Tests:** `test_move_sh.R` T-16a (the classifier and its extension list pinned
to R), scenario 2 (clean run, agreement with R line for line), scenario 19 (the
ALREADY APPLIED path), T-16b (exit 5; each fatal cause alone; an unreadable
manifest), T-16c (no R on PATH with a positive control; hidden, space-named and
denylisted files; consumer host; absent subtree; an interrupt during the check).
Coded through llm-relay (Qwen, reviewed by Opus). After the relay's run, two
review findings were fixed here. An unreadable manifest read through a process
substitution passed the tree with "OK" and exit 0; it now warns and exits 5. And
no test had DIFFER or a fatal MISSING as the only cause. Under R 4.6.1 the
manifest test failed before its fix. Each single-cause test was checked by
mutation: with that cause's `TV_FATAL=1` removed, it fails and the combined T-16b
does not.

## D31 · One byte-identical `sync.conf` serves both hosts (T-02 + T-20)

**Decided 2026-11-27 by the operator, while approving the plan
`doc/TASK_T02_plan.md` on the spec `doc/TASK_T02_shared_config.md`. Closes T-02
and T-20 (code; the migration exchange itself is pending on Bianca).**

**The question.** `sync.conf` used to exist per host: two files, three lines
different, and the keys named one host's facts (`supr_user`, a single `wd_name`,
a single wharf key). The workstation and Bianca drifted apart silently, and the
wharf the placer used was whatever one host's copy said.

**Chosen: one file, shared, byte-identical.** The keys that name one host's
facts now come in suffixed pairs — the workstation reads the `_local` keys,
Bianca the `_bianca` keys — and the identity keys were renamed to what they are:
`uppmax_user` (the UPPMAX login, which UPPMAX owns, not SUPR) and the two workdir
labels. The file never travels in a bundle, so a bundle cannot overwrite the
receiver's settings; the operator carries it by hand, and the drift WARN reports
when the copies differ.

**The cutover is one exchange.** The exchange that carries this change is placed
by the *old* parser reading the *old* file, because `move.sh` sources the
installed `config.sh` before any bundle can replace it. So `move.sh` carries the
only dual-layout code in the change — a fallback to the old wharf key, marked
for removal (T-47) — and the new file waits in the project root as
`sync.conf.new`, swapped in only after the exchange places. The swap and its
swap-back are guarded two-line `mv` sequences, so a stray run cannot leave the
host with no `sync.conf`, which every tool would silently read as "use the
built-in defaults".

**The retired keys are refused, by name.** Both parsers reject a file in the old
per-host layout, naming every retired line in file order, with byte-identical
text from R and bash. An unknown key was already an error; this makes the one
realistic error — an old file — name its own fix.

**Drift is warned, not halted.** Each bundle records the sender's root
`sync.conf` hash (or the literal `absent`) in its META, and the receiving tool
prints a WARN naming both hashes when they differ, then carries on: the two
hosts are meant to hold the same file, and the operator compares before the next
exchange. It is expected on the T-02 exchange itself and on the first
review-back leg.

**Why warn, not halt.** A halt would strand the secure host mid-exchange, and the
mismatch the check finds is the state the cutover is moving through, not a
corruption. The operator chose the warning.

**Tests:** `test_config.R` (both parsers refuse the old layout, byte-identical;
the retired lists agree; the T-20 sweep — no retired key name on a live surface
outside a `RETIRED-OK`-marked line, the pinned fixture, or a captured console
line), `test_preflight.R` (both wharves, labelled by the key, never the host),
`test_pack_transfer.R` (the receiving commands print the shared file's
`wharf_bianca`, and say so), `test_move_sh.R` (the migration exchange under the
pinned pre-T-02 `config.sh`), and the half-built-bundle checks in
`test_pack_transfer.R` / `test_postrun.R`. Coded through llm-relay (Qwen,
reviewed by Opus).

## D32 · `postrun.R --approve` may write an override row, but only for a finding the gate raises now (T-48)

**Decided 2026-11-29 by the operator, before T-46 and T-48 were built. Settles
T-48 item 1's "decide first"; the code is T-48's.**

**The question.** Until now the tool printed a suggested override row and never
wrote one: `src/overrides.R` said "a tool that writes its own exemptions has no
gate". On Bianca, 2026-11-27, the paste route broke twice in one edit. A word
processor added a byte-order mark, and a terminal copy turned tabs into spaces.
The file had to be repaired by hand. T-48 proposes `postrun.R --approve <path>
--rule <rule> --by "<name>" --why "<reason>"`, which appends the row itself.
May it?

**Alternatives.** (A) No: the tool never writes, and T-48 ships only the
forgiving readers. (B) Yes, after checking only that the row is well formed.
(C) Yes, but only for a rule the gate raises on that file at that moment.

**Chosen: C.** `--approve` hashes the file, runs `gate_out()` on that one path,
and may write only a rule key listed in that file's `needs`. That is the exact
key `override_for()` matches, not the label the report prints. Before it writes,
it prints the finding the row clears and whether the file then passes. It
refuses:
- a rule the gate does not raise on that path now: a typo, or a printed label
  such as `default-deny` in place of the key `allowlist`, or `M2:small_count`
  when the finding is `content:M2:small_count`;
- the denylist, whose `needs` is empty;
- a `<<...>>` placeholder or an empty reason, as `read_overrides()` already does.

A file already cleared by a valid row is not in `needs`, so `--approve` reports
the row that clears it ("already cleared by the row reviewed by X on D") and
writes nothing. A file with two findings needs one call per rule. After the
first call the output says the file is still withheld on the other finding.

**A stale row is replaced in place.** A stale row names the same file and rule
under a different hash. Appending beside it is not possible:
`read_overrides()` stops on a duplicate (path, rule). Refusing would send the
operator back to the editor, which is the step this removes. Stale rows will be
common, because every rerun that rewrites a released file makes its row stale.
So `--approve` rewrites that one line, prints the old row and the new one, and
leaves every other line byte-for-byte as it was. The old row released nothing
already. The replacement is an ordinary diff once the file is back on the
workstation.

**Why not A.** The paste route keeps a terminal copy and a word-processor edit
on the secure host for every override. A forgiving reader repairs only the kinds
of damage seen so far. A new kind is another hand repair. D8's own addendum
says this friction is what gets the detector edited instead.

**Why not B.** It writes rows the gate never asked for. A wrong key makes a
well-formed row that releases nothing: the file is withheld again on the next
run, and a dead row travels between hosts. A row for a file that is not gated at
all approves those bytes in advance. That is the "writes its own exemptions"
case the principle was written against.

**Why this does not undo D8.** D8 rejected a flag because it leaves no record.
`--approve` leaves the same record a pasted row does: a row in the tracked file,
with a reviewer, a date and a reason, readable as a diff. The decision stays in
the file. The command only removes the mechanical half of typing it.

**Known gap, accepted: when the hash is taken.** `--approve` hashes the file
when it runs, not at the dry run the operator read. If an analysis rerun
rewrites the file in between, the row pins bytes nobody looked at. A pasted row
does not have this gap: it carries the dry run's hash, and a changed file makes
it stale. The mitigation, an optional `--hash <prefix>` that must match, is not
built. The operator's 2026-11-27 specification says "the hash computed at that
moment", and `--approve` prints the hash it pinned. Reopen this if a file is
seen changing between a dry run and its approval.

**Also unchanged:** `--by` is free text and does not prove who reviewed, which
is no weaker than a pasted row. Pasting a suggested row keeps working
(T-48 item 2). The comment at `src/overrides.R` that states the old principle is
rewritten with the code, to say what this entry says.

## D33 · A writing tool writes in one call when its run is clean, and one flag overrides it (T-46)

**Decided 2026-11-29 and 2026-11-30 by the operator. Reverses D12. Settles
T-46's "decide first"; the code is T-46's.**

**The question.** The operator, 2026-11-27: *"if everything plays nice, it's
only one function call."* A one-call write already existed: `--pack` and
`--apply` ran the checks and wrote in the same call. But they also wrote when
the run was not clean. `move.sh --apply` with a drifted file does a partial
placement (exit 2), and `pack_transfer.R --pack` packs past its
uncommitted-files warning. What was missing was a call that writes only when
nothing needs a decision. Later the operator added that the agent should do the
workstation's packing and unpacking.

**Alternatives.** (A) A new flag, with a no-flag run still a dry run. (B) A
no-flag run writes when clean. (C) `--pack`/`--apply` write only when clean,
plus a new flag for the unclean write. **Chosen: B.**

**The rule, for every writing command.** The five writing commands are
`pack_transfer.R`, `move.sh`, `postrun.R`, `stage_review.R` and
`sync_check.R write`. Each one behaves the same way:

| Call | What it does | Exit |
|---|---|---|
| no flag, run is clean | prints the plan, then `CLEAN -- writing`, then writes | as today for a write |
| no flag, run is not clean | prints the plan, then `NOT CLEAN: <reasons> -- nothing written` | **6** |
| `--dry-run` | prints the plan and what a no-flag run would do (`would WRITE`, or `would STOP (exit 6): <reasons>`), writes nothing | 0, as today's dry run |
| `--force` | writes even if not clean, as `--pack`/`--apply` did | as today for a write |

Exit 6 is new and means "stopped before the write, nothing written". It is a
distinct status for D30's reason: a script reading only the exit status must
not see a stop as success. A HALT is still exit 1.

**Flags, one spelling each.**
- `--apply` and `--pack` are retired. Each is refused by name, with the new
  usage, as `stage_review.R` already refuses the retired `--stage`. The same
  applies to `--dryrun`, which points at `--dry-run`.
- `move.sh --force=<path>` (overwrite one drifted file) becomes
  `--discard=<path>`. The old form is refused by name. The two differed by one
  `=` and did opposite things: `--force` skips a drifted file, `--discard=`
  overwrites it.
- `--accept-new-placer` stays separate and is never implied, including by
  `--force`.
- The flags that state a decision are `--discard=`, `--accept-new-placer`,
  `--bootstrap`, `--allow-empty=` and `--repair`. They do not make a run
  unclean, because they are what the operator typed.
- `move.sh --purge-backups` is the one exception: it deletes only with
  `--force`. It removes the placement backups, the only way to recover a
  placement, and it is housekeeping, not packing or unpacking.
- `postrun.R` with no flag on a host that is not the sensitive-tree host stays
  inspection, with its NOTE, and exits 0. `--force` there is refused, as
  `--pack` was.
- `preflight.R`, `sync_check.R verify` and `sync_check.R history` write
  nothing, so none of this applies. They do not accept `--dry-run`: a flag
  that does nothing invites the belief that something was skipped.

**What "clean" means.** Clean means nothing in the output asks the operator to
act or decide. Each tool computes it from its own state, as an explicit list of
conditions. It never searches its own output for words. A HALT is never clean.

*`pack_transfer.R`*
- Not clean: the uncommitted-payload WARNING (committing first is its own
  remedy); the M1-unconfigured WARNING (postrun would halt on the same missing
  file); git not answering within its time bound.
- Clean: the NOTE that git reports no repository in this root (blocking it
  would make copy-installed roots never write); the NOTE that local
  `results/` differs from the baseline (the push does not touch `results/`).

*`move.sh`*
- Not clean: any DRIFT or CONFLICT; the WARN that `sync.conf` differs from the
  sender's, or that the sender recorded no config hash; the WARN that there is
  no installed placer to compare against.
- Clean: a different placer accepted by `--accept-new-placer`; files
  discarded by `--discard=`; a stale lock left by a dead process, which the
  placer breaks and the resume logic handles (operator, 2026-11-30).

*`postrun.R`*
- Not clean: any file withheld, named or unnameable; CONTENTS NOT READ; GONE
  ON BIANCA; a STALE override row; `gate_mode = review` with any file
  included, since every such file is "not flagged, not reviewed".
- Clean: files that travel because a reviewed override row releases them
  (D32: approve, then one call); a baseline-only bundle (D27).

*`stage_review.R`*
- Not clean: any file that would be DRIFT; the `sync.conf` WARNs, as on
  `move.sh`; any NOTE that Bianca's baseline will not be installed (the local
  header is unreadable, the bundle's baseline is older, or the bundle carries
  none).
- Clean: NEW, UPDATE and ALREADY rows; the counts of files withheld on Bianca
  (the operator already decided those there, since `postrun.R` cannot write
  them without `--force`); a baseline-only bundle.

*`sync_check.R write`* (Bianca only; it had no dry run until now)
- Not clean: the warning that the write drops baseline rows absent on this
  host ("is this really Bianca?"); M1 unconfigured; an existing archive for
  this epoch that differs from the manifest being replaced.
- Clean: the REPAIR warning, which only `--repair` produces.

**The agent.** The operator asked the agent to do the workstation's packing
and unpacking.
- The agent may run the no-flag form of `pack_transfer.R` and `stage_review.R`
  on the workstation, and `preflight.R` there, which writes nothing.
- When a run is not clean, the agent reports the reasons and stops.
- `--force`, `--discard=` and `--accept-new-placer` each need the operator's
  word in that session.
- `move.sh`, `postrun.R` and `sync_check.R write` run on Bianca and stay the
  operator's. The agent has no access there, and the rule against scripts and
  agents there is unchanged.
- The LLM egress guard still decides what the agent may run in a governed
  project. Unpacking places files into `results/` and prints their names. A
  name released from Bianca was released to the workstation, not to a model
  provider.

**CLAUDE.md, "Two things to leave alone", first bullet, rewritten to:**

> **Do not run the transfer tooling on Bianca from a script or an agent.** The
> operator drives it there. Every writing tool writes in one call when its run
> is clean (D33 lists, per tool, what clean means), and it still prints the plan
> first. A run that is not clean stops before the write with exit 6, and the
> operator reads it and decides; `--force` is that decision. On the workstation
> an agent may run `pack_transfer.R` and `stage_review.R` with no flag, never
> with `--force`, `--discard=` or `--accept-new-placer` unless the operator says
> so in that session.

**Checked by reading the code, not by a run: a withheld file does not keep
`postrun.R` unclean forever.** "Ahead" means "differs from the baseline"
(`classify_out()`). `sync_check.R write` runs after postrun, and it records the
withheld file in the baseline. So the file is ahead again only if it changes.
It stays ahead only on hosts where `write` is skipped.

**What it costs.**
- About ten test files call these tools with no flag and expect a dry run; they
  gain `--dry-run`.
- Every README and tutorial line that says "run it first to see the plan"
  changes.
- T-31's captured console blocks change, so T-31 still goes last.
- Two checks move before the write point, because "clean" must be known before
  anything is written: `stage_review.R`'s DRIFT classification (today it runs
  after archiving) and `sync_check.R write`'s archive comparison.
- `move.sh` takes its lock from the start of any run that is not `--dry-run`.

## D34 · The workstation may mount Bianca's wharf, and then nothing is carried (T-50)

**Proposed 2026-12-01 at the hackathon, as T-50. Not yet decided by the
operator: this entry records the design the branch implements, for the
operator to accept or reverse.**

**The question.** The operator, 2026-09-21: *"I'm not loving having to transfer
files manually."* Every exchange has two hand carries: the inbound bundle up to
Bianca's wharf, and the review bundle back down. UPPMAX documents mounting the
wharf on a computer outside Bianca with `sshfs` (docs.uppmax.uu.se,
cluster_guides/wharf, "Mounting the wharf"). If `wharf_local` is that mount,
`pack_transfer.R` writes straight into Bianca's wharf and `stage_review.R` reads
straight out of it. Both carries disappear, and nothing in `move.sh` or the
bundle format changes.

**Alternatives.** (A) Document it only: set `wharf_local` to the mount point,
no code. (B) A key that declares the mount, and tools that refuse until it is
live. (C) Have the tools run `sshfs` themselves. **Chosen: B.** (A) fails
silently in the one way that matters: when the mount drops, the mount point is
an ordinary empty local directory, every write into it succeeds, preflight's
writability probe passes, and the bundle never reaches Bianca. (C) puts a
password and a 2FA prompt inside a tool that must stay base R, and a mount
lifetime inside a process that ends.

**The rule.**
- `wharf_local_mount = no | yes` in the shared `sync.conf`, default `no`.
  Both parsers know it (an unknown key is an error in both); only the
  workstation tools and `postrun.R`'s closing message read it. `move.sh`
  never does.
- **Live means "a different filesystem from the project root".** POSIX
  `df -P` on Linux and macOS; on Windows, a different volume (drive letter or
  UNC share). An unmounted mount point sits on the project's own disk, so it
  reads as down. `df` is bounded at 20 s, because a dead sshfs connection can
  hang anything that stats it; no answer reads as down (fail closed).
- `pack_transfer.R --pack` and `stage_review.R` (dry run and `--apply`) HALT
  on a mount that is not live. The pack dry run only says so: seeing the
  payload needs no mount. `preflight.R` prints a `wharf local mount` line, FAIL
  when down, and prints nothing at all when the key is `no`, so every existing
  screen and count is unchanged.
- **A bundle is built under `to_bianca/.partial-<id>` and renamed to `<id>`
  last.** A pack that dies midway, which a dropped mount makes ordinary, leaves
  nothing `move.sh` will try to place: it globs `to_bianca/*/`, which skips a
  leading dot. The next pack names the leftover as an unfinished pack. This
  applies with or without a mount; locally it costs one rename.
- With the mount live, the pack says the bundle is already in Bianca's wharf
  and must not be uploaded as well (a second copy would make `move.sh` refuse
  to choose between two bundles).

**What changes in the threat model, stated.** With a hand carry, there is a
moment between `postrun.R --pack` and the download when a person can read
`REVIEW.md` on Bianca and decide not to download. **With a mounted wharf that
moment is gone: the workstation sees the review bundle as soon as it is
written, so `postrun.R --pack` is the release.** The decision moves to the
postrun dry run, where every verdict is already printed. postrun says this on
the screen when the key is `yes`. Two more things follow. Anything else in the
wharf is visible on the workstation while it is mounted. And anything running
on the workstation can read the mount, which includes coding agents, so the
mount point belongs outside every directory an agent is allowed to read.
Unmount when not transferring.

**Rollout.** The key ships commented out in `sync.conf`, and absent means `no`.
A parser older than this change refuses a file that sets it ("unknown
setting"), and `move.sh` sources the *installed* `config.sh` before a bundle
can replace it. So a host must run the new `src/` before its `sync.conf`
sets the key; set the line on Bianca first, and on the workstation last.

**What it does not check.** That the mount is of the *right* wharf: the
source is printed (`user@bianca-sftp.uppmax.uu.se:...`) for a person to read,
and nothing compares it with `uppmax_user` or `naiss_project`. A mount point
on a second *local* disk also reads as live. Neither was tested against the
real bianca-sftp: the suite stands a tmpfs in for the mount.

## D35 · A container image may ride in an inbound bundle as `transfer.sif`

**Decided 2026-12-01 by the operator, with D36, which relies on it.**
`pack_transfer.R --with-sif` copies `log_dir/transfer.sif` into the bundle and
records `sif_hash` in `BUNDLE_META.tsv`. `move.sh` allows it
beside the control files (`is_control`) only with that row: a row without the
file halts, a file without the row is a stray. Phase A checks the hash, A5
counts the size, and `retire_bundle` installs it as `log_dir/transfer.sif`,
replacing the previous one, so images do not pile up. It never enters the
tracked tree or the baseline.

**Why not a payload.** A payload lands in a push dir and joins the manifest.
An image is runtime, not project content, and at half a gigabyte every
`verify` would hash it.

**What it costs.** The image travels only with a change set: an empty change
set packs no bundle. An installed placer older than this entry halts on the
image as a stray; place that bundle with its own `move.sh` and
`--accept-new-placer`.

## D36 · The container is required on both hosts

**Decided 2026-12-01 by the operator.** Every tool runs in the image built from
`environment.yml`, on the workstation and on Bianca. `src/run.sh <tool>` starts
it with the first engine it finds: Apptainer or Singularity with
`log_dir/transfer.sif`, then Docker, then a conda environment named `transfer`.

**The floors go.** Base R 3.6.0 and bash 4.2 bound the code because it ran on
Bianca's own R and bash. It now runs on the container's (R 4.5.3, bash 5.3), so
those are the floor. `src/run.sh` alone runs on the host, before any container:
it stays plain bash and reads no `sync.conf`.

**The first image needs no native run.** It reaches Bianca in a bundle
(`--with-sif`, D35), and the command `pack_transfer.R` prints runs that bundle's
own `move.sh` in the image it carries. From then on `src/run.sh` uses the
installed copy.

**Required, not enforced.** The tools still run outside a container; nothing
checks. The test suite and CI run in the image.

**Not done here.** The iris walkthrough (`scenario/iris/`) still runs the tools
with the host's R.
