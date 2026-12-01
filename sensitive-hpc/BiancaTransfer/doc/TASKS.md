# TASKS — the queue, and the only queue

**Read this file to decide what to do next. Read nothing else for that purpose.**

Created 2026-09-08, because the work had become impossible to order: seven
numbered items across 1533 lines of `HANDOVER.md`, each mixing done, open,
deferred and struck-through sub-items inside narrative prose, plus one open task
living in a file of its own. You could not answer "what is next" without reading
everything, which is how the wrong thing gets done in the wrong order.

**This file was NOT made by merging those documents.** Merging would have
produced one 2400-line file — less trackable, not more. The split is by *purpose*
instead: this file is the queue and holds no rationale; the other documents keep
the rationale and hold no queue.

---

## The rule

Every task's `Done when` line names **a test**. The task is finished when that
test passes *and was watched failing first* — the discipline `CLAUDE.md` states,
and the reason several tests in this suite exist at all.

Three honest exceptions, marked where they occur:

- **`DECISION`** — nothing to test until someone chooses. Done when a numbered
  entry in `DECISIONS.md` records the choice *and its cost*.
- **`GUARD`** — the assertion passes against today's code, so it cannot fail
  first. It must be written *alongside* the change, not before it. Say so rather
  than pretending the rule was satisfied.
- **`OPERATOR`** — only the human can do it (a real Bianca run, a permission
  change). Done when the operator reports the outcome and it is recorded.

---

## Where everything else lives

| file | holds | is it a queue? |
|---|---|---|
| **`TASKS.md`** (this) | the ordered queue, IDs, definitions of done | **yes — the only one** |
| `HANDOVER.md` | why each thing is the way it is; what was tried; history and rehearsal narrative | no — rationale and archive |
| `DECISIONS.md` | D1–D30, the design log. What you read to *change* the protocol | no |
| `TASK_shared_config.md` | the design + **migration order** for T-02. Not a task list; a plan for one task | no — referenced by T-02 |
| `TASK_bianca_cycle2.md` | the **run sheet for T-26**: payloads, preconditions, what to freeze. Not a task list; a plan for one task | no — referenced by T-26 |
| `TASK_move_discovery.md` | **completed 2026-09-04.** History only | no |
| `NOTE_llm_egress_guard.md` | the machine-wide LLM egress hook. Informational | no — but see T-27 |
| `THREAT_MODEL.md` | operator-facing: what the gates defend against | no |
| `../devel/reviews/` | cross-model review packets, responses, and which claims survived testing. Outside the tracked tree | no |
| `IRIS_SCENARIO.md` | the scenario's design | no |

**If you add a task, it goes here.** A `TASK_*.md` file is for a *plan* too long
to sit in a queue entry, and it must be pointed at from an entry here.

---

## Priority, and the constraints that produced it

**Set 2026-09-08 from the operator's answers. Re-derive it if any of these
changes — the order below is a consequence of them, not a property of the code.**

| constraint | answer | consequence |
|---|---|---|
| public release date | **none** | T-25 goes last. Nothing is gated on it |
| is the originating project waiting? | **no** — "it can use the older procedure for a while and we can port over once we have a more mature procedure" | maturity *here* is the goal, not speed. T-02 is the maturity item |
| Bianca allocation / access expiry | end of 2026, **but treat it as unlimited** — the operator can shift to another project when it lapses | **not a constraint.** Access is portable; the allocation is a project, not the capability. See below — the ⊢BIANCA tag survives this, the deadline does not |
| another workshop | **none planned** | **T-01 loses its urgency driver** |
| which secure hosts does this tool serve? | **Bianca only** — operator, 2026-11-26: *"do Bianca transfer for Bianca only and not care anything at all about Arrhenius"*. Bianca stays in use for years; when Arrhenius is used (probably in parallel), the tool is ported then | **T-32 (the port) is deferred until Arrhenius is actually in use**, so it no longer blocks T-01, T-02, T-14, T-18 or T-20 — those are worth building in R now. T-02's Bianca-shaped keys are fine as designed. T-20 stands as specified: the key is the **UPPMAX** username, because every HPC facility has its own login and they need not match SUPR's or NAISS's |
| how many discrete steps may the procedure have? | **as few as possible** — operator, 2026-09-21, driving the T-26 run: *"I'm not loving having to transfer files manually. I want to keep the number of discrete steps in the transfer procedure to a minimum."* | **step-count reduction is now a stated goal, not a nicety.** It promotes **T-13** (kills a manual manifest carry — and had already cost a real run, see its entry) and **T-16** (`sync_check verify` inside `move.sh --apply`, killing a step the placer's own output tells you to run). Both sat in tiers below plumbing work chosen on other grounds |

**THE ORDER FLIPPED ON T-01 vs T-02, and the reason is worth keeping.** With a
workshop imminent, T-01 (`install.sh`) came first: deployment friction was the
acute pain and setup had eaten a 4-hour session. With no workshop, T-02 comes
first — because **`install.sh` has to write `sync.conf`, and T-02 changes
`sync.conf`'s schema.** Building T-01 first means building it twice. The earlier
recommendation was right for the constraint it was given and wrong for this one.

### Which tasks need a real secure host

**There is no calendar deadline** — the allocation nominally ends with 2026, but
the operator can move to another project when it lapses, so treat access as
unlimited. *This paragraph replaces a stronger claim made earlier the same day:
"the one binding constraint in the project", which was wrong. Corrected on the
operator's own answer.*

The tag still matters, for a different reason: these four cannot be finished
without a real host, so each needs **operator time that no agent can substitute**
— a scarce resource even when it is not an expiring one. Tagged **`⊢BIANCA`**:

| task | why it needs the real host |
|---|---|
| ~~**T-26**~~ | ~~*is* the rehearsal. `MUVR2` under `module load` is the one wholly unverified surface~~ — **DONE 2026-09-22.** `MUVR2 0.1.0`, guards silent. That surface is now verified |
| **T-02** | a two-host schema migration. The 2026-09-04 design said it **cannot ship in a single exchange**; the approved 2026-11-27 design (`TASK_T02_shared_config.md`) ships it in one, because the file never travels, with an operator step 0 and a swap on Bianca |
| **T-01** | `install.sh` runs *on Bianca*, from inside a bundle, before the R files exist. Local tests cannot prove that |
| **T-19** | Slurm exists only there. There is no `sbatch` anywhere in this repo to test against |

T-06 and T-16 are verifiable locally but only *confirmable* there.

**The one residual risk, and it is not a calendar risk:** T-02 is a
multi-exchange migration with a documented failure mode that **strands the secure
host** if the order is wrong. So it must be *finished*, not started and set down
— the hazard is an abandoned migration, not a lapsed allocation. Plan it as one
continuous piece of work with the recovery path read first. Everything else on
that list is single-session and can follow in any order.

**With no deadline anywhere, the ordering principle is: settle correctness
questions before ergonomics, and buy information before building on it.** A
decision costs minutes; a rehearsal costs a session of the operator's own time
and tells you whether the rest of the plan survives contact with the real host.

The front of the queue is not in competition with itself: two are decisions or
writing, one is a booking only the operator can make, and one is now closed.

- ~~**T-29 — build it now.**~~ **Done 2026-09-08**, 988 assertions passing. It
  closed the gap and, in the closing, found that its own cost estimate was wrong
  by an order of magnitude — see the D22 addendum. What that produced is the two
  entries below, which are now the front of the queue.
- ~~**T-30 — DECIDED and specified, not yet built.**~~ **Closed 2026-09-09 by
  REVERSAL.** D24 records the narrowing as tried and withdrawn: it could only ever
  fire on a host-edited tool file, a bypass and a marker hijack were reproduced,
  and ONS guidance contradicts the premise. Option A (no exemption; reviewed
  override rows) is what stands. It did **not** unblock T-31 either way — that
  breakage is an M1 hit. It turned up **T-35** and **T-36**.
**Operator's order, 2026-11-27: T-16, then T-02 with T-20, then T-01, then
T-31.** Amended the same day: **T-46** (one call per leg) goes right after T-02,
before T-01. T-16 lands first because it is single-host, ships in one exchange, and
gives every placement of the T-02 migration a full-tree check; the two both edit
`move.sh`, so they must not be interleaved. T-31 goes last because T-16 changes
`move.sh`'s closing block and T-02/T-01 change setup, all of which it captures.
T-36 was closed as overtaken the same day. The T-31 bullet below predates this.
**T-48** (the policy readers and `postrun.R --approve`) was added the same
evening, after a real failure on Bianca. **Operator's order, 2026-11-27: T-02,
T-46, T-48, T-01, T-31.** T-48 goes after T-46 because both edit `postrun.R`'s
command line, and T-46's "clean" dry run already covers "nothing withheld", which
is what `--approve` helps reach. It goes before T-01 because, until it ships, every
policy-file edit on Bianca needs a hand repair. T-46 and T-48 go to Bianca in one
exchange where the timing allows: one carry instead of two. D32 can be decided
before then.
**Operator's order, 2026-11-29, after the T-02 cutover: D32 first, then T-46,
then T-48.** D32 (whether `postrun.R --approve` may write its own override rows,
see T-48) is settled before T-46 is built, not merely before T-48.
**Operator, 2026-11-30: T-49 goes after T-48 and before T-01.** It changes the
exchange cycle, so it lands before T-01 teaches the cycle and before T-31
re-captures it.

- **T-31 — was the front of the queue until 2026-11-27 (see above).** No longer blocked: T-30 is built, and
  the only thing that was waiting on it was the rule list the suggested override
  row names. The tutorial's recommended path is broken by D22 as implemented, so
  this is not cosmetic: a reader following step 7 today will hit a refusal the
  README does not mention. The blocks must be **re-captured from a real run**.

  **But it is not the first thing to do, and the reason lives in three other
  entries rather than here.** Anything that changes captured console output has
  to land *before* the capture or the capture is paid for twice: **T-38** adds a
  line number to every content finding (its own `Sequencing` paragraph says so),
  and **T-37** plus **T-04's open travel half** both change which files are
  unscannable and how step 5 words it. T-38 is done (2026-11-25), T-44 and T-37
  (option c) are built (D28), and T-04's travel half is built (D29, option C + E),
  all 2026-11-26. Nothing in this list stands ahead of T-31 any more.

  **One of them has already landed, and it moves step 3 as well as the later
  blocks.** The provenance column's untracked-directory defect was fixed
  2026-09-21 (`pack_transfer.R`, `--untracked-files=all`): step 3's committed
  block shows `committed` against both cycle-1 scripts, and the correct reading
  is `UNCOMMITTED` — they are untracked, in no history at all. So **step 3 joins
  5, 7 and 8 in the re-capture set**, which it was not in before. Added 2026-09-10
  after the same defect was found twice in this block: an ordering edge stated
  only in the downstream entry is invisible from the list that orders the work.
- ~~**T-33 — the suite vacuity sweep. A PREREQUISITE for T-32.**~~ **DONE
  2026-09-10.** All six classes swept, 1052 → 1147 assertions. Thirty assertion
  sites were found unable to fail; twenty-five are fixed and five are labelled inert
  with the mutation that proved it. **T-32 is now unblocked.**

  Read the detail before starting the port, because one finding changes what the
  port has to be checked against: deleting `move.sh`'s `..` containment guard left
  its whole test file at **202 passed, 0 failed**. The suite asserts that unsafe
  input is *refused* far more often than it asserts *which gate refused it*, so a
  Python reimplementation could omit a safety gate outright and stay green. The
  new lint sections cannot catch that shape — it has no negation and no haystack —
  and closing it properly was the subject of the cross-model review in
  `devel/reviews/2026-09-10_T33_packet_adversarial.md`. **Sent, adjudicated and
  signed off 2026-09-10** — `2026-09-10_T33_adjudication.md`, commit `9754c39`.
  Nothing in it is outstanding: the fix all three reviewers proposed is queued as
  **T-39**, two claims were rejected with a counter-test, and three are recorded
  NOT VERIFIED (one of them — the named-mutation catalogue as a CI gate — is "the
  right next step after T-32 exists"). Until T-39 lands, five safety assertions
  stay pinned to message prose.
- **T-32 — the port itself. DEFERRED 2026-11-26** (Bianca-only scope; see the
  constraints table): it no longer blocks anything, and the rest of this bullet
  describes the pre-deferral position. Largest piece of work in the project, and it blocked
  T-01, T-02, T-14, T-18 and T-20 from being worth building in R. Not urgent:
  Bianca is not going away, so the differential oracle never expires.
  **Take T-39 with it** (operator, 2026-09-10): the port needs a refusal protocol
  regardless, and five of T-33's fixes are currently pinned on message prose that
  a stable code would replace. Designing it once for both languages is cheaper
  than retrofitting R and then porting the retrofit.
- **T-34 — the deferred audit.** Re-scope to under 5 agents before re-running; as
  written it has failed twice and cost 263k tokens for nothing.
- ~~**T-26 ⊢BIANCA — book it. It is upstream of T-32.**~~ **DONE 2026-09-22.**
  Run from scratch on `<naiss-project>` in a `t26` working directory on both
  hosts. **Both cycles, both legs, both hosts converged at epoch 4, 25 files,
  `verify` OK on both.** All four payloads delivered: `MUVR2 0.1.0` with the four
  blocking guards silent, the three diagnostics byte-identical, the PNG looked at
  by a human for the first time, and **the fixture T-32 needs frozen in
  `devel/fixtures/t26_epoch4/`**. Full record: `TASK_bianca_cycle2.md` §5.

  **T-32's fixture precondition is therefore satisfied — the port is unblocked.**

  It produced four findings, which is what a rehearsal is for: **T-40** (found
  preparing it), the `committed`-column defect (**fixed**, `pack_transfer.R:327`),
  a real **A0 STALE BASELINE** near-miss that promoted **T-13**, and **T-42**.
  ~~One question it did NOT settle: whether Bianca's default R is still 3.6.0 —
  preflight showed 4.3.1 and nobody could say whether `module load` had run.~~
  **Settled 2026-11-18 by the operator: the default R is still 3.6.0**, so the
  floor in `CLAUDE.md` stands. The 4.3.1 that preflight showed was most likely
  `R_packages/4.3.1`, the module the operator normally loads. Modules from 3.3.0
  to **4.5.1** are installed, so an operator can be on any of them at run time,
  and nothing in the tool may assume more than 3.6.0.

Then, in order:

1. **T-02 ⊢BIANCA** (with **T-20** folded in) — the maturity item the originating project is
   waiting to inherit. Multi-exchange, with a documented way to strand the secure
   host, so **plan it as one continuous piece of work and read the recovery path
   first** — the hazard is abandoning it half-migrated. Shrinks T-01 before T-01
   is written. ~~**Do T-36 first.**~~ (T-36 closed 2026-11-27 as overtaken:
   `test_config.R`'s second-project fixture already builds a `tools/` install
   with its own `sync.conf` and runs `move.sh` on it — extend that.) `make_fake_tree()` writes no `sync.conf` and
   hardcodes the tracked dirs, so T-02's own `Done when` — both parsers reading
   the new keys off one file — has no harness that can build the tree it needs;
   the F1 red-team pass had to build one by hand in a scratch script. T-36 also
   makes the four copies of `.tool_dir()` testable, and T-02 touches all four.
2. **T-01 ⊢BIANCA** — still the hackathon's real finding, no longer urgent, and
   cheaper once T-02 has settled the schema it must write.
3. **Tier C** — six small defects, each independently shippable and none needing
   Bianca. The right work to interleave while a decision or a rehearsal is
   outstanding.
4. **T-19 ⊢BIANCA**, then everything else by tier. T-25 last.

Everything else keeps its tier.

---

## Model routing

Added 2026-09-30. Each open task is tagged **Sonnet-eligible** or **Opus-only** in
the queue table's `model` column and in a `**Model:**` line under its entry. The
tag is a judgement from the entry's text, not a measured quality difference.

**Sonnet-eligible** means all of: the entry names a test that can be watched failing
first; the change stays out of the four invariants' surface (name/content gates,
manifest and baseline, placer, push dirs, egress hook, refusal paths); and Opus
reviews the diff before it is committed. **Opus-only** is everything else, and
every `DECISION`.

**Escalate mid-task.** A Sonnet session stops and hands the task to Opus if the fix
would touch: a gate; a hash or manifest path; `move.sh`; a refusal message;
`config.R`/`config.sh` or any `sync.conf` key; or the shared test helpers in
`src/tests/helpers.R` (`expect_error`, `make_fake_tree`, `all_bytes`), which every
test uses. Also if the red test cannot be made to fail against the pre-fix code;
if it wants to add a `# GUARD-OK:` or `# NEG-OK:` marker, or edit a test-suite
lint (the cheapest way to satisfy the lint is the escape hatch); or if a captured
tutorial block would be edited by hand. Never weaken an assertion to get green.

**Acceptance for Sonnet work** (all of these; Opus checks them at review):
1. The test is shown failing on the pre-fix code, **and the failure message is
   the targeted one** — not an over-determined failure from something else.
2. After the fix, the mutation the test was written for is re-run and fails it
   (the T-33 practice).
3. `Rscript src/tests/run_tests.R` ends `0 failed`, and the tripwire count in
   `CLAUDE.md` moves by **exactly the number of assertions added**, listed — the
   count is not copied from whatever the run prints.
4. The suite also passes under R 3.6.0 (`CLAUDE.md`), run from a tree that has
   `results/`.

Switch with `/model sonnet` in a fresh session and back for the review.

**Status of these tags:** first drafted by a Sonnet session, then reviewed blind by
an Opus session on 2026-09-30, which changed 7 of the 10 Sonnet tags after the
claims were checked against the repo. Three remain Sonnet-eligible (T-06, T-10,
T-40), each with its own extra escalation conditions on its entry.

**Re-derive the tags** when a task changes shape: T-32's port, or T-02's schema,
moves what counts as the invariants' surface.

---

## The queue

Ordered by tier. **The tiers are not the current priority — see above.** Tier
membership is *kind* of work; priority is the numbered list above, which depends
on constraints that change.

| id | task | kind | status | model |
|---|---|---|---|---|
| **A — the hackathon's actual finding** | | | | |
| T-01 | `install.sh` — first-run setup is where the 4 hours went | test | open | Opus-only |
| T-02 | one shared `sync.conf` at the root, cut over in one exchange (with T-20) | test | **DONE 2026-11-29** — cut over on Bianca (`t26`), both hosts at epoch 7; plan `TASK_T02_plan.md`, design `TASK_T02_shared_config.md` | Opus-only |
| T-46 | one call per leg: every writing tool writes with no flag when its run is clean; `--dry-run`, `--force`, exit 6 (D33) | test | open, **decided 2026-11-30 (D33)**; operator 2026-11-29: after D32, before T-48 | Opus-only |
| T-49 | drop `sync_check.R write` from the routine cycle: the next push records the reviewed `results/` rows | DECISION + test | open, **operator 2026-11-30: after T-48, before T-01**; idea only, not yet checked through | Opus-only |
| T-47 | remove `move.sh`'s pre-T-02 `wharf_dir` fallback | test | open, **unblocked 2026-11-29**: both hosts run the new layout | Sonnet-eligible |
| T-50 | mount Bianca's wharf on the workstation (`wharf_local_mount = yes`): no hand carry in either direction (D34) | DECISION + test | **built on a branch 2026-12-01 (hackathon)**; D34 awaits the operator; not yet run against the real bianca-sftp | Opus-only |
| **B — disclosure-review correctness** | | | | |
| ~~T-28~~ | ~~should the outbound content scan be `results/`-only?~~ | DECISION | **DONE — D22** | — |
| ~~T-29~~ | ~~widen gate 4 to code and docs; exempt the three policy files~~ | test | **DONE 2026-09-08** | — |
| ~~T-30~~ | ~~should M2 apply to CODE bodies at all? `n=0` is a counter~~ | DECISION | **DONE 2026-09-08 — D24** | — |
| T-31 | re-capture the tutorial's step 1/5/7/8 console blocks | test | open, **unblocked by D24**; T-02/T-20 stale the step 1 preflight screen too (entry below) | Opus-only |
| T-40 | step 0's clone route cannot reproduce the epoch-1 count it commits to | test | open, **found 2026-09-10 preparing T-26** | Sonnet-eligible |
| T-48 | the three policy files survive how they are really filled in: forgiving readers (overrides, allowlist, identifiers), and `postrun.R --approve` | DECISION + test | open, **operator 2026-11-27: after T-46, before T-01**; ship with T-46; D32 settled first (2026-11-29) | Opus-only |
| T-32 | **port the tool to Python 3.6.8** — decided by D23 | test | **deferred 2026-11-26** until Arrhenius is in use; blocks nothing now | Opus-only |
| T-33 | sweep the suite for assertions that cannot fail | test | **DONE 2026-09-10** — all six classes swept; 30 found, 25 fixed, 5 labelled inert | — |
| T-34 | the deferred adversarial audit of the 2026-09-08 work | test | open, re-scope before running | Opus-only |
| T-03 | folded into T-29 by D22 | — | closed | — |
| ~~T-04~~ | ~~does an unscannable file still travel?~~ | DECISION | **DONE 2026-11-26** — reporting half D25, travel half D29 (C + E) | — |
| ~~T-45~~ | ~~the external sha256 fallback returns NA for a path with a space, so postrun/sync_check/pack HALT on any R < 4.5~~ | test | **DONE 2026-11-26** — Linux quoting confirmed on Bianca 2026-11-27 | — |
| ~~T-44~~ | ~~the content scan reports "scanned, 0 findings" on a file with one non-UTF-8 byte; a NUL aborts postrun~~ | test | **DONE 2026-11-26 — D28** | — |
| T-37 | `TEXT_EXT` is ten extensions, so the scan declines `.py` `.sql` `.qmd` `.html` `.svg` | DECISION | **built 2026-11-26 — D28, option (c)**; real-tree measurement open (operator) | Opus-only |
| ~~T-38~~ | ~~the console names the matched token but not the line it is on~~ | test | **DONE 2026-11-25** — built in b424277; watched failing 2026-11-25 | — |
| T-39 | stable refusal CODES, so a test can pin the reason without pinning the prose | DECISION | open, **raised by the T-33 cross-model review; do it WITH T-32** | Opus-only |
| T-05 | the suggested remedy names the wrong instrument under `allowlist` | DECISION | open | Opus-only |
| T-06 | Appendix A diverges the two hosts' `doc/allowlist.tsv` | test | open | Sonnet-eligible |
| **C — defects found while triaging something else** | | | | |
| T-07 | `--purge-backups` is unreachable via the installed placer | test | open | Opus-only |
| T-08 | the installed form skips the placer-identity check | DECISION | open | Opus-only |
| T-09 | `gate_mode`'s built-in default is `allowlist`; the shipped file says `review` | test | open | Opus-only |
| T-10 | step 0's tooling upload has no binary-mode instruction | test | open | Sonnet-eligible |
| T-11 | `sync_check write`'s "fail before hashing" comment is false | test | open | Opus-only |
| T-12 | `pack_transfer` hashes `move.sh` twice in one run | test | open | Opus-only |
| ~~T-35~~ | ~~`content_gate()` needs `hash_util.R` and `name_gate.R` does not load it~~ | test | **DONE 2026-09-10** — landed inside 6be1b89 (D25); closed 2026-09-30 | — |
| ~~T-36~~ | ~~`make_fake_tree()` cannot build a non-`src/` install, so F1 has no end-to-end test~~ | test | **CLOSED 2026-11-27 — overtaken** (see entry) | — |
| **D — the 2026-09-07 operator wishlist (6-series)** | | | | |
| T-13 | `stage_review --apply` installs `MANIFEST_BIANCA.tsv` | DECISION | **DONE 2026-11-19 — D26 (return half), D27 (code-only half)** | Opus-only |
| T-14 | move the tool's directories under `.bt/` | test | open | Opus-only |
| T-15 | `pack_transfer --normalize-eol` | test | open | Opus-only |
| ~~T-16~~ | ~~bake `sync_check verify` into `move.sh --apply`~~ | test | **DONE 2026-11-27 — D30** — confirm on Bianca | Opus-only |
| **E — the 2026-09-08 hackathon wishlist (7-series remainder)** | | | | |
| T-17 | say where to do what: a `where` column and a host label in every banner | test | open | Opus-only |
| T-18 | `--root` on every tool, not only `move.sh` | test | open | Opus-only |
| T-19 | batch the scan of big files without moving the decision | DECISION | open | Opus-only |
| T-20 | rename `supr_user` to `uppmax_user` | test | **DONE 2026-11-29** with T-02's cutover on Bianca | Opus-only |
| T-41 | the tutorial never says which SHELL the local host needs, and it is all-POSIX | DECISION | open, **raised 2026-09-10; adjacent to T-17** | Opus-only |
| T-42 | `stage_review` reports DRIFT on a `results/` file nobody edited, and blames a "local edit" | test | **DONE 2026-11-18** — cause now names the missing baseline row; placement unchanged | — |
| T-43 | preflight picks WSL's `System32\bash.exe` over a per-user Git for Windows | test | **DONE 2026-11-25** — same candidate list as the suite; agreement asserted | — |
| **F — review debt** | | | | |
| T-21 | 11 upheld tutorial findings, deferred on workshop day | test | open | Opus-only |
| T-22 | 3 tutorial findings with no verdict — their verifiers died | test | open | Opus-only |
| **G — structural, and blocked** | | | | |
| T-23 | split `dev/` out of `doc/` | OPERATOR | blocked | n/a |
| T-24 | packaging: R package vs scripts, one repo vs two | DECISION | open | Opus-only |
| T-25 | the pre-publication audit for a *public* remote | OPERATOR | open | n/a |
| ~~T-26~~ | ~~cycle 2 on real Bianca; `MUVR2` under `module load`~~ | OPERATOR | **DONE 2026-09-22** — both cycles, both hosts converged at epoch 4 | — |
| T-27 | record the 2026-09-08 egress-guard work | test | open | Opus-only |

---

## Detail

### T-01 · `install.sh`
**Model: Opus-only** — bash-only, runs on Bianca before R exists, writes the `sync.conf` schema T-02 is changing; blocked on T-32 anyway.
Setup consumed most of a 4-hour session: **14 commands, 3 hand-edited files, 2
SFTP legs, 11–12 values typed across 2 hosts.** Specified in full in `HANDOVER`
item 2 and never built.
**Done when** `src/tests/test_install_sh.R` asserts a fresh tree reaches
`preflight … 0 FAIL` with no hand-editing beyond the identity values, and the
assertions failed first against the absent script.
**Floor:** it arrives *inside a bundle* and runs before the R files are in place,
so it is **bash-only under `move.sh`'s floor** — bash 4.2, no R.
**Rationale:** `HANDOVER` items 2, 7g.
**Built 2026-12-01 (hackathon), both halves; run on Bianca the same day by a participant, reported to go well.**
- `src/install_local.sh` (workstation, bash 3.2): tested by `src/tests/test_install_local.R` (52 assertions, failed
  first against the absent script): a fresh root reaches preflight 0 FAIL with only the identity values given; a
  copy, not a clone; policy files installed empty even from a filled source; a non-empty target refused; odd project
  ids and `user-project` logins warned about; `--local-dir=~/x` expanded (the shell does not, after `=`).
- `src/install_bianca.sh` (Bianca, bash 4.2, run from the wharf; dry run, then `--apply`): tested by
  `src/tests/test_install_bianca.R` (37 assertions, failed first) with folders playing the wharf and `/proj`: checks
  `wharf_bianca` resolves to the folder it runs from, installs with verified `cp`, clears the wharf root, runs
  preflight and on 0 FAIL authors epoch 1, and hands `FILE_MANIFEST.tsv` back through the wharf. End to end, the
  workstation then reaches preflight 0 FAIL and verifies against Bianca's epoch 1. Refuses, writing nothing, on a
  stray in the wharf root, a wharf mismatch, a non-empty target, an empty `wd_bianca`.
- On Bianca: the setup was run there on 2026-12-01 and reported to go well (operator's report; no console capture
  in this repo). `--target`, the full-path option, was added afterwards and has run only on a laptop. The
  walkthrough's step 0 is not rewritten yet (that is T-31's re-capture). Departs from the spec's name: two
  scripts, not one `install.sh`.

### T-02 · one shared `sync.conf`
**Model: Opus-only** — two-host migration that strands the secure host if the order is wrong; parser key order is load-bearing.
Removes five of the ten hackathon items and most of T-01's typing.
**Design approved 2026-11-27: `TASK_T02_shared_config.md`** — one file at the
root, never in bundles, cut over in one exchange (approach A), drift warned
about, preflight checks both wharves. **Plan: `TASK_T02_plan.md`** (approved
2026-11-27; six relay tasks, then the operator's step 0). It supersedes `TASK_shared_config.md`
(2026-09-04) where they differ; the paragraph below is the earlier framing.
Follow-ups it creates: **T-46** (operator's, right after) and **T-47**.
**Built 2026-11-27 (relay, with T-20 folded in): suite green; the migration
itself is pending on Bianca — operator step 0, then the one exchange.**
**Final review 2026-11-28** (Opus · xhigh over the branch, Fable · high on the
fallback and the drift check): no path places what should HALT, advances the
baseline on a partial placement, or lets a real `sync.conf` difference pass
unwarned. Fixed on the branch: an exported `CFG_wharf_bianca` could pick the
wharf during the migration exchange (test 3c), and the `sync.conf` header's
promise of a mismatch refusal nothing performs. **Operator notes for the
cutover:** (1) after it, pack only from an updated sender — a bundle packed
before the cutover carries the old `move.sh`, which on a migrated host dies on
an unbound variable with no `HALT` (before the lock, nothing written); re-pack
it. (2) If a placement HALTs on containment naming `wharf_bianca`, run
`ls sync.conf*` first: a missing `sync.conf` (an interrupted swap) reads as the
built-in defaults, and the HALT does not say the file is missing. **Accepted
residuals:** preflight says "not on this host" even for this host's own
unreachable wharf (a missing drive, a mistyped first path component), as the
plan's verdict table chose; the workstation's "bundles in flight (bianca)" line
reads as a real check; a vertical tab or form feed after a retired key gets
different (both refusing) messages from R and bash; D31 calls the guarded swap
lines "two-line mv sequences".
**Cut over 2026-11-29, on the `t26` pair** (Bianca `/proj/<naiss-project>/t26`,
workstation the separate `t26` clone of `TASK_bianca_cycle2.md`; operator's choice, since this repo's
root holds no baseline). Step 0 on Bianca: `config.sh` was the pinned pre-T-02
file, every gate setting equal to the shared file, `wharf_bianca` resolved to the
wharf in use, preflight 25 pass / 0 FAIL at epoch 6. The workstation clone got
`HEAD`'s 13 `src/` files and the shared `sync.conf` with `wd_local = wd_bianca =
t26` (equal names are fine: preflight reports "matches wd_local and wd_bianca").
Exchange `dd1afb0429ea`: dry run and `--apply` with `--accept-new-placer`, both
printed the `wharf_dir` fallback and the expected drift WARN; 10 files placed,
epoch 6 → 7, exit 0, and the **first T-16 TREE CHECK on Bianca: DIFFER 0,
MISSING 0**. Swap done; Bianca preflight 28 pass / 0 FAIL with the step-0 wharf,
config and role lines. Review-back `b244d2fa58cb` (baseline-only, D27): no drift
or missing-hash WARN; the workstation installed epoch 7, `verify` OK. Both hosts
hold epoch 7 `sha256:d4a2220e…cbca8`. The repo's own `sync.conf` keeps
`wd_bianca` empty (operator): no Bianca tree pairs with this repo. Also measured
on Bianca: default R is **3.6.0** with no module loaded; `l10n_info()` UTF-8 TRUE.
Only two keys actually block it: `wharf_dir` (split into `wharf_local` /
`wharf_bianca`) and `wd_name` (recommended: `wd_local` / `wd_bianca`, symmetric,
keeps the wrong-folder tripwire). `sensitive_dir` and `gate_mode` are already
unifiable. **It does not require `sync.conf` to travel** — it is outside
`push_dirs` and step 0 already copies it once.
**Done when** `test_config.R` proves both parsers read the new keys identically
and one file serves both hosts, failing first on the current schema.
**Traps:** an unknown key is a hard error in **both** parsers, so this is an
ordered two-host operation; the parsers' key-list *order* is load-bearing
(reordering only bash's `CFG_SCALARS` makes R and bash compute different values
from the same bytes) — item 5's "logical order" applies to the FILE only; and a
**third parser** lives outside this repo (see T-27).
**Rationale:** `HANDOVER` 7a; `TASK_shared_config.md`.

### T-46 · one call per leg, when the dry run is clean · DECISION + test
**Model: Opus-only** — changes the "a human reads the dry run before the write"
principle in `CLAUDE.md`, and touches `move.sh`, `pack_transfer.R` and
`postrun.R --pack`.
Operator, 2026-11-27: *"the workstation packaging automatically goes ahead with
the full package if the dry run comes out clean. and the same for move and the
same for the post run bundle packaging. so that if everything plays nice, it's
only one function call."* Serves the step-count goal (constraints table,
2026-09-21). Queued right after T-02, not folded in, so the migration exchange
does not carry an untried behaviour change to the secure host.
**Decided 2026-11-30: D33.** It widened the task. All five writing commands are
covered: `pack_transfer.R`, `move.sh`, `postrun.R`, `stage_review.R` and
`sync_check.R write`. With no flag, a tool writes when its run is clean. A run
that is not clean stops with **exit 6**. `--dry-run` only looks, and `--force`
writes anyway. `--apply`, `--pack` and `--dryrun` are refused by name, and
`move.sh --force=<path>` becomes `--discard=<path>`. D33 holds the per-tool
"clean" lists and the agent rule. The CLAUDE.md principle was rewritten the
same day. (Superseded wording: "exit and message unchanged".)
**Done when**, for each of the five commands, each case below is watched
failing first:
- a clean run writes in the same call;
- each listed not-clean condition, alone, stops with exit 6 and writes nothing;
- `--dry-run` writes nothing;
- `--force` writes past a not-clean condition;
- each retired flag is refused by name with the new spelling;
- `--accept-new-placer` is not implied by `--force`.
The suite and its count are updated, and the run under R 3.6.0 is exactly 2
fewer.

### T-47 · remove `move.sh`'s pre-T-02 `wharf_dir` fallback
**Model: Sonnet-eligible.** T-02 (`TASK_T02_shared_config.md` 5.5) makes
`move.sh` read `CFG_wharf_bianca`, falling back to `CFG_wharf_dir` for the one
exchange placed by a pre-T-02 `config.sh`. Once both hosts run the new layout
the fallback is dead code.
The `unset` of both wharf variables before `cfg_load` (2026-11-28, test 3c)
goes with it: once the fallback is gone, the new parser assigns
`CFG_wharf_bianca` itself.
**Done when** the fallback and its migration test are gone, Bianca's
`sha256sum src/config.sh` is confirmed to be the post-T-02 file, and the suite
is green. (2026-11-29: Bianca's `t26` placed `HEAD`'s `config.sh`,
`sha256:629977e3…b300`, and its tree check matched every tracked file; a direct
`sha256sum` on Bianca is still the check this entry asks for.)

### T-49 · drop `sync_check.R write` from the routine cycle · DECISION + test
**Model: Opus-only**: it changes when the baseline may advance (invariant 3, I11).
**Operator, 2026-11-30:** *"keep commands to a minimum to boost usage and
adherence. Whatever can be rationalized away should be."* Prompted by the
operator not recognising `sync_check.R write`, which is today the only command
that puts Bianca-produced `results/` rows into the baseline
(`pack_transfer.R:276` copies the baseline's rows for everything outside the
push dirs). It runs once per review cycle, after the workstation has received
the review bundle, so it is easy to forget. Forgetting it was measured in T-26:
a changed result came back as DRIFT with a false cause. It also matters to D33:
without it a withheld file is "ahead" on every postrun, so postrun is never
clean.
**The idea, unchecked.** After `stage_review.R` the workstation holds the same
bytes for every released `results/` file that Bianca has. The next push's
candidate baseline could take those rows from the workstation, and `move.sh`
would then record them on placement. That is convergence observed by the
placer, which I11 asks for. `write` would remain only for a first baseline
(`--bootstrap`) and for `--repair`.
**Where it is weak.** Withheld files never reach the workstation, so the push
cannot record them. Unless something else does, they are "ahead" on every
postrun again. Check too what happens when no push follows a review
(baseline-only bundles, D27).
**Decide first**, as a decision entry: whether the push may carry `results/`
rows, how withheld files enter the baseline, and whether `write` survives as a
routine command at all.
**Done when** a full cycle — push, place, postrun, stage, push, place — runs
without `sync_check.R write`, and a released result that changes between
cycles is placed as an UPDATE, not reported as DRIFT. Each is watched failing
first against today's code.

### T-50 · mount Bianca's wharf on the workstation · DECISION + test
**Model: Opus-only**: it moves the release point of the outbound leg (D34).
**Spec: `doc/TASK_T50_spec.md`. Plan, as carried out: `doc/TASK_T50_plan.md`.**
**Operator, 2026-09-21:** *"I'm not loving having to transfer files manually."*
UPPMAX documents mounting the wharf outside Bianca with `sshfs`. With
`wharf_local` on that mount, both hand carries go.
**Built on a branch, 2026-12-01:** the `wharf_local_mount` key in both parsers;
a live-mount check (a different filesystem from the project root, `df -P`;
a different volume on Windows) that `pack_transfer.R --pack`,
`stage_review.R` and `preflight.R` refuse on; bundles built under
`.partial-<id>` and renamed last; `postrun.R` saying that under a mount packing
is the release. `src/tests/test_wharf_mount.R` runs a whole exchange through a
tmpfs standing in for the mount, and each refusal was watched failing against
a mutation that removes it.
**Measured with a real sshfs mount, 2026-12-01** (Linux, sshfs 3.7 over ssh to
localhost, the wharf at the UPPMAX layout path): a whole exchange with nothing
carried; unmounting makes preflight FAIL and `--pack` HALT with nothing
written; killing the connection under a live mount (`-o reconnect`) makes `df`
fail in about a second, not hang, and both refuse. Mounting as a different
user from the one that ran postrun makes `stage_review.R --apply` HALT after
placing, because it cannot clear the bundle; the README now says to mount as
the same user.
**Not yet done.**
- The operator decides D34, in particular the release-point change.
- One real exchange through an sshfs mount of bianca-sftp: the remote path to
  mount (the sftp server lists projects at its root), whether `df -P` reports
  the mount the same way under macFUSE and FUSE-T, and how a dropped
  connection shows up there (2FA makes `reconnect` unable to log in again).
- Windows (sshfs-win): the volume check is written but has run only as a
  string test.
**Done when** that real exchange runs with no hand carry, and the README's
mount command is the one that worked.

### T-48 · the three policy files survive how they are really filled in · DECISION + test
**Model: Opus-only**: it changes what may write to a gate's exception file, and
how that file is read.
**Found, 2026-11-27, on Bianca** (with `f4ef30e` installed): a recurring failure.
The operator copied `postrun`'s two suggested rows from the terminal and edited
the name and reason in LibreOffice Writer. Two things broke:
(a) Writer added a UTF-8 BOM. Line 1, a `#` comment, then no longer started with
`#`, so `read_overrides()` (`src/overrides.R:70`) took it as the header and
stopped with `unrecognised schema`. That was all the operator saw.
(b) The terminal copy turned the printed tabs into spaces, which glued path,
hash and rule into one field (4 fields, not 6). The tabs typed around the name,
date and reason survived. There was no CR. The file was repaired by hand, by
structure only.
**Operator's decision, 2026-11-27: build both of these.** CSV was considered and
rejected: a BOM and Calc's reformatting break it the same way, and it is a schema
change on both hosts.
1. **`postrun.R --approve <path> --rule <rule> --by "<name>" --why "<reason>"`**
   appends one well-formed row, with the hash computed at that moment. It checks
   the exact path and pins the hash. It applies `read_overrides()`'s validation
   and refuses placeholders and an empty reason. It is an *alternative*: pasting
   a suggested row and editing it must keep working (item 2).
   **Decided 2026-11-29: D32, option C.** `--approve` writes only a rule key in
   the file's current `needs`, replaces a stale row in place, and the hash-timing
   gap is recorded there, not mitigated. The question as it was put:
   this reverses the principle recorded at
   `src/overrides.R:140-143` ("nothing is appended to the file. A tool that writes
   its own exemptions has no gate"). The case for it: the row still carries a
   named reviewer and a reason, and it is still a reviewable diff of a file that
   crosses hosts. Settle whether `--approve` also re-runs the gate on that file
   and states the finding it clears, so it cannot approve a (path, rule) the gate
   never raised, and whether it refuses a duplicate (path, rule) or reports the
   existing row as STALE.
2. **A reader that is forgiving where that is safe and precise where it is not:**
   - strip a leading UTF-8 BOM, from the file and from any line. CRLF handling
     stays as it is;
   - a data row with fewer than 6 tab fields is repaired only when its leading
     part splits on whitespace into **exactly** a path, a tagged
     `sha256:<64 hex>` hash and a known rule. A path can itself contain a space,
     so anchor on the hash token and refuse anything ambiguous rather than guess.
     The name, date and reason keep tab separation;
   - otherwise fail with the *file* line number (not the index after comment
     filtering), the field count and the likely cause, e.g. `line 43 has 4 fields,
     expected 6: tabs probably turned into spaces by a terminal copy`;
   - nice to have: warn on NBSP and on typographic quotes or dashes in a field
     (Writer's autocorrect).
3. **The other two policy readers, operator 2026-11-27:** `.read_allowlist()`
   (`src/postrun.R:160`) and `.read_identifiers()` (`src/name_gate.R:78`) read
   the same way and break the same way. A BOM in front of a first-line comment
   makes that comment the header, and the run stops on a schema error that
   names neither the BOM nor the line. They get two of item 2's three changes:
   - BOM stripping, as above;
   - the precise error, with the *file* line number and the field count.
     `.read_identifiers()`'s `row i` today counts only lines that survived
     comment filtering, so it does not point at the right line.

   They do **not** get the whitespace repair. Their leading field is a regex,
   and a regex may contain a space, so there is no safe place to split. A
   tab-less row stays an error, now a precise one. Fail-closed behaviour is
   unchanged in both: a bad identifiers row still stops the run, and a bad
   allowlist row is still dropped loudly, which means default-deny.
   Implementation note, not a decision: all three readers repeat the same
   read-bytes, split-on-LF, filter-comments block. One shared line reader that
   strips the BOM and keeps file line numbers is the obvious place for items 2
   and 3. It must stay loadable from `move.sh`'s bundle (base R 3.6.0).
**Done when** planted fixtures, each seen failing against the pre-fix reader,
pass:
- **overrides:** a BOM file; a row with spaces in place of the first two tabs
  (repaired); CRLF (still read); a 4-field row that cannot be repaired (the
  precise error, pinned with its line number); and `--approve` appending a row
  that `read_overrides()` then reads and `override_for()` applies, plus its
  refusals (placeholder, empty reason, a hash that no longer matches);
- **allowlist and identifiers, each:** a BOM file whose first line is a comment
  (read as intended); CRLF (still read); a row whose tabs became spaces (the
  precise error naming the file line, not a repair);
- **the tutorial:** its override step (`scenario/iris/README.md`, about
  :1505-1520) offers `--approve` beside paste-and-edit and warns about word
  processors. Prose only: the console blocks are T-31's.

The whole suite passes under 4.6.1 and 3.6.0 (exactly 2 fewer passes).

### T-29 · ~~widen gate 4 to code and docs, and exempt the three policy files~~ · DONE
**Done 2026-09-08.** `postrun.R`'s early return is split — gate 3 is still skipped
for code and docs, gate 4 no longer is — and `CONTENT_GATE_EXEMPT`
(`name_gate.R`, derived from the three configured paths, not from basenames)
holds the exemption. Suite **988 passed / 0 failed**, up from 971.

**How each assertion was watched failing, since not all of them could fail
against pre-D22 code, and that is worth stating rather than glossing:**

| assertion | watched failing against |
|---|---|
| 1 identifier in a `doc/` body is WITHHELD | pre-D22 code |
| 1b the token does not travel | pre-D22 code — and it **did** travel, which is the disclosure D22 closes |
| 2 small count in an `analysis/` body is WITHHELD | pre-D22 code |
| 4 a `doc/` binary is flagged `unscannable`, 4b in `REVIEW.md` too | pre-D22 code |
| 3 the three policy files are not scanned (×3) | the INTERMEDIATE build — widened, exemption not yet added. It cannot fail pre-D22, when nothing outside `results/` was scanned for an unrelated reason |
| 5, 5b gate 3 is still `results/`-only | a deliberately wrong fix that dropped the early return entirely. It also broke 10 unrelated assertions, which is its own evidence that the scope is load-bearing |

**Two things found while doing it, neither of them in the plan:**

1. **`test_postrun.R`'s `all_bytes()` could not search a bundle containing a byte
   above 0x7F.** It concatenated files into one string; a high byte made that
   string invalid in the session's locale, and `grepl()` then returned `FALSE`
   for every needle with nothing but a warning. So the I5 assertions — *this name
   must appear NOWHERE in the bundle* — passed **without comparing anything**.
   They had survived only because the existing fake binaries used bytes 1–3,
   which are locale-valid; a fixture PNG beginning 0x89 exposed it.
   `test_iris_scenario.R:64` already used a raw `grepRaw()` idiom and its comment
   credits the idea to this very function, so the fix was a back-port that had
   never happened, plus a vacuity guard on the byte count. A vacuous pass on a
   disclosure assertion reads exactly like a gate working, which is the one
   failure mode these assertions cannot afford.
2. **The cost estimate in D22 was wrong by an order of magnitude** — 12 files of
   47, not one — and the tutorial's recommended workflow is broken. Both are
   written up in the D22 addendum and split into T-30 and T-31.

### T-30 · ~~should M2 apply to CODE bodies at all?~~ · DONE
**Tried 2026-09-08, REVERSED 2026-09-09 — read D24, which is now a reversal
entry.** There is **no exemption**: the content scan reads every tracked file for
both families, the tool's own source included, and the gate withholds its own
source as an accepted cost. Two red-team passes and a literature check took the
premise apart; the decisive fact is that gate 4 only ever sees files AHEAD of the
baseline, so the exemption could only fire on a tool file edited ON the secure
host. The reporting the exemption forced is KEPT, plus a tripwire that fails if a
narrowing returns without saying so. `analysis/`, `doc/` and `results/` keep M2;
M1 and the name gate are untouched. `content_gate()` gained an `m2` argument and
a `rules_applied` field on all five return branches, and `REVIEW.md` now prints
*"scanned for M1 only"* where the gate was narrowed — the narrowing cannot be
silent. Two assertions were watched failing against pre-D24 code; the five edge
pins cannot fail against it and were proven by two mutations instead, both
recorded in D24's table. Suite green on R 4.6.1 and R 3.6.0.

**The granularity question below is CLOSED**: `src/` only, because it is the
tool's own source — authored on local, arriving inbound, never a data artefact.
It does not fix T-31, which is an M1 hit. The kept text follows, because the
option set and the measured cost are still the record of why.

The original entry:

**DECIDED 2026-09-08: option B.** The operator chose it. **NOT YET IMPLEMENTED** —
no code has changed, and two things must happen before any does:

1. **The granularity is still open**, and option B does not settle it. `track_dirs`
   is `analysis src doc results`; `results/` keeps M2 and is not in question. Which
   of `src/`, `analysis/` and `doc/` lose M2 on their *contents* is the live
   question. Measured cost of each, on the tracked tree:

   | drop M2 on contents of | still withheld | released |
   |---|---|---|
   | nothing (today) | 10 | — |
   | `src/` | 3 | 7 |
   | `src/` + `analysis/` | 3 | 7 (nothing more; `analysis/` is empty in the template) |
   | `src/` + `analysis/` + `doc/` | 0 | 10 |

   Dropping `doc/` gives up prose counts in documentation, which is the operator's
   own stated reason for widening gate 4: *"i think that I may make errors both in
   both doc and analysis."* Dropping `analysis/` gives up the same thing in the
   scripts he writes. Neither releases anything measurable *here*, because
   `analysis/` ships empty and `doc/`'s three hits are files that describe the gate.

2. **Read the corrected measurement in the D22 addendum first.** The figure that
   motivated this task was overstated (12 of 47 → **10 of 41**), the two classes do
   not line up with the axis option B narrows along, and nine of the ten affected
   files exist only in this template. B is still worth doing; it buys less than the
   first number implied, and it does **not** fix T-31 — that breakage is an M1 hit,
   which B leaves in place.

**Done when** `doc/DECISIONS.md` carries **D24** recording the ruling *as a deliberate
weakening, with its cost*, and `test_postrun.R` asserts, watched failing first: an
M2 count in a code body travels; an M1 identifier in a code body is still WITHHELD;
M2 in `results/` is still WITHHELD; M2 in a code *path* is still WITHHELD (gate 2 is
unchanged); and the report states which rule families were applied to the contents,
so the narrowing cannot be silent.

---

The original framing, kept because the option set is still the right one:

**DECISION. Cheap to make, and T-31 waits on it.** D22 settled the *scope*
question (gate 4 reads code and docs). This is the *detector* question it
uncovered, and they are not the same: `M2_MARKED` is
`(^|[^A-Za-z0-9])n[=_]?([0-9]{1,3})([^0-9]|$)`, written for prose and filenames
where `n=3` means three people. Against code it also matches `n=0` — a loop
counter, twice in `src/move.sh` alone. `n <- 3` and `n = 3` are spared, since the
pattern allows no space, so R style mostly escapes and bash style does not.

Three options, and none of them is obviously right:

- **A — leave it.** M2 fires on code bodies; false positives get override rows.
  Honest and conservative, and the reason to prefer it is that `n=2` in a comment
  *can* be a real small count. Cost: an override row per affected script, pinned
  to bytes the operator just typed.
- **B — M1 only on code bodies; M2 on `results/` and on all names as now.** The
  narrowest change that removes class 2. Cost: a genuine `n=2` in a script
  comment stops being caught, and this is a real weakening — it needs to be
  recorded as one, not presented as a fix.
- **C — keep M2 on code but require the marker to be prose-shaped** (e.g. no
  match when the character before `n` is `;` or the line parses as an
  assignment). Cheapest-looking and the most dangerous: it makes the detector's
  behaviour depend on a guess about syntax, in a regex, per language.

**Do not decide this by which option makes the tutorial cleanest** — that is
T-31's problem and it is the wrong reason. **Done when** `doc/DECISIONS.md`
carries the ruling and, if it changes behaviour, `test_name_gate.R` asserts the
new boundary with a case watched failing first.

### T-31 · re-capture the tutorial's console blocks · UNBLOCKED
**Model: Opus-only** — "suite still passes" cannot be watched failing; step 7 must teach writing an override row, i.e. a gate exception, which is the thing `CLAUDE.md` says to review. Lands after T-38, T-37 and T-04.
**Not cosmetic.** A reader following `scenario/iris/README.md` step 7 today is
told to fix the producer on Bianca and let the corrected script travel home in
the review bundle (Option A, the *recommended* path). Under D22 that script is
WITHHELD — on `content:M1:specimen_code` from `QC_SPECIMEN <- "IRIS-SPC-0042"`
(`01_plsda_mixomics.R:160`) and on `content:M2:small_count` from three comments. **The step-7
edit touches none of those lines**, so fixing the producer does not clear it, and
Option A now needs a reviewed override row for the reader's own analysis script.
That row is pinned to bytes the reader typed, so it **cannot be pre-printed** —
the tutorial has to teach writing it, not pasting it.

Under T-30 option B the file is still withheld (M1, that one line alone), so this task
happens either way; only the rule list in the suggested row changes.

Affected blocks: **step 5** (the `CONTENTS NOT SCANNABLE` wording changed), and
**steps 7 and 8** (a verdict flips, the footer counts change, the bundle listing
and `REVIEW.md` excerpt change, and the local-side `move.sh` block no longer
shows `UPDATE analysis/01_plsda_mixomics.R` unless an override was written).
Plus, from the 2026-11-15 changes: the **step 6** box's two `sync_check.R write`
refusal screens (shown in the old order after the T-11 reorder) and the
**Appendix A** default-deny message block (the absent/empty messages now differ,
task 93) — both in `scenario/iris/README.md`.

Plus, from the T-02/T-20 change (2026-11-27): the **step 1** preflight screen,
where the single `wharf:` line becomes two (`wharf local:`, `wharf bianca:`) and
the `writable work areas` line is split; and the `work directory` line there,
which reads `(matches wd_name)` — that captured line, `scenario/iris/README.md:674`,
is pinned verbatim by the T-20 sweep test in `test_config.R` (its `CAPTURED`
control) until this re-capture removes it.

Plus, from the T-02 final review (2026-11-28, Opus; not checked by hand,
because the egress guard keeps `scenario/` out of Claude sessions): hand-written
prose **outside** the console blocks that the split wharf lines made stale —
the sentence about "`wharf, archive` in one line on the workstation" (about
README:119-121), the "22 pass, 3 warn" counts (about :126 and :734), and :743,
which says `wharf local:` is the one this host uses (false on Bianca). Being
prose, these are corrected by hand with the re-capture, against its new screen.
The harness was moved to the shared layout the same day: `rehearse.sh` now
writes one `sync.conf` and copies it to both fake hosts. It has not been run
since (`bash -n` only).

**Done when** the blocks come from a real end-to-end run and the suite still
passes. **They must be re-captured, never hand-edited** — the README's own step-7
note records what happened the last time a hand-written number sat beside a
computed one. The comment in `01_plsda_mixomics.R` that asserted this line was
safe has already been corrected in place, since a false claim in shipped code
could not wait for a tutorial rewrite.

**The harness for doing this exists, and it is GITIGNORED — so a fresh clone will
not have it.** `devel/rehearsal/` (written 2026-09-09, gitignored 2026-09-10)
drives two synthetic trees on a workstation and lands each screen in
`<run-dir>/captures/`, with `blockdiff.sh` normalising the fields the tutorial
already disclaims — hashes, bundle ids, dates, wharf paths — so that what is left
is the part that means the committed block is *wrong* rather than merely from a
different host. Its own README records what its first run proved, including that
every sha256 in the committed step-5 block reproduced exactly, so a local capture
is byte-faithful to one taken on the secure host — which had been assumed and
never measured. It serves **five** items, not just this one: T-31, T-04/D25,
T-38, T-07 and T-02/T-20 each need an overlapping subset of the same blocks.

Ignored because it is scaffolding for producing what gets committed — the blocks
— rather than evidence like `devel/reviews/`, which stays tracked. **The cost is
that it is invisible to anyone who did not write it**: on 2026-09-10 an agent
rebuilt `one_file.R`'s single-test-file runner from scratch in a scratch
directory, not knowing it was already sitting in this tree. If that happens twice
more, track it instead.

#### T-29's brief as it was written, kept because the plan held and the estimate did not
Nothing below is outstanding. It is here because the *design* half was right
first time and the *cost* half was wrong by 12×, and a queue that only records
finished work loses that distinction. The stale sentence is flagged in place.

Split `postrun.R:297`'s early return so it still skips **gate 3** (the outbound
allowlist, which code and docs remain outside) but no longer skips **gate 4** (the
content scan). Then exempt `doc/identifiers.tsv`, `doc/allowlist.tsv` and
`doc/sensitivity_overrides.tsv` from gate 4 — **definitionally, not as a
convenience**: their content *is* a description of what the scan looks for, and
without the exemption `sensitivity_overrides.tsv` is withheld for containing the
`n=2` it exempts, releasable only by another row in the file that cannot travel.
`NAME_GATE_EXEMPT` (`name_gate.R:147`, extended per-run at `postrun.R:548`) is the
precedent to reuse.

**Done when** `test_postrun.R` asserts, each watched failing first:
1. an M1 identifier in the *body* of a `doc/` text file is WITHHELD;
2. an M2 small count in the body of an `analysis/` file is WITHHELD;
3. the three policy files are **not** scanned even when their contents match —
   the self-reference case, and the assertion that stops a future refactor
   quietly re-arming it;
4. a binary in `doc/` is now flagged `unscannable` and appears in both the console
   section and `REVIEW.md` — under the old scope `FALSE` was honest, under the new
   one it is not;
5. gate 3 still does **not** apply to code and docs.

**Known cost, measured (D22) — WRONG, see the D22 addendum: 12 of 47 files, not
one, and the tutorial's recommended path breaks.** As written it said: exactly
one file changes verdict today —
`scenario/iris/cycle1/01_plsda_mixomics.R`, which legitimately contains
specimen-code examples and a small count because it is the script that generates
them. It needs a reviewed override row, and the tutorial gains a step that teaches
the override mechanism on a real case. **The tutorial's step 7/8 console blocks
must be re-captured from a real run**, not hand-edited.

**Interacts with T-04:** decide T-04 (does an unscannable file travel?) *after*
this, since widening changes which files are unscannable at all.

### T-03 · ~~non-`results/` files are reported as if they had been checked~~ · CLOSED
**Closed 2026-09-08, folded into T-29.** Kept as a record of a re-framing that was
right and then superseded within the hour, because the sequence is instructive.

The triage reported "a binary outside `results/` is never scanned AND never
flagged unscannable", implying the flag should be set. I re-framed that as wrong —
correctly, at the time: the scan was documented `results/`-only, so
`unscannable = FALSE` was honest and the real defect was a report that failed to
say a file was out of scope. Then D22 widened the scope, which makes the gate run
on those files, which makes the flag's absence a genuine defect after all. **The
triage's original instinct was right for a reason it had not established, and the
re-framing was right for a scope that then changed.** Both are now T-29's
assertion 4.
**Re-framed 2026-09-08 after checking, and the first framing was wrong.** The
triage reported this as "a binary outside `results/` is never scanned AND never
flagged unscannable", implying the flag should be set. It should probably not be:
the content scan is **documented as deliberately `results/`-only**
(`postrun.R:44`), so `unscannable = FALSE` on a `doc/` binary is honest —
`unscannable` means *"the content gate ran and could not read this"*, and on
non-`results/` paths the gate is never called (`postrun.R:297`, which `next`s
past it).

So the defect is not a missing flag, it is a **missing statement**. A
non-`results/` file gets `INCLUDE` with `why = "not results/ -- code and
documentation are not subject to the outbound allowlist"` — which names gate 3
and silently omits that gate 4 did not run either. A reviewer reading `REVIEW.md`
cannot tell "scanned and clean" from "outside the scan's scope".
**Done when** the report distinguishes *not scanned because out of scope* from
*scanned and clean* on both surfaces, with a `test_postrun.R` assertion watched
failing first.
**Do not set `unscannable` for these** without settling T-28 first — that would
assert an attempt that was never made.
**Rationale:** `HANDOVER` 7d, corrected here.

### T-28 · ~~should the outbound content scan be `results/`-only?~~ · DONE
**Decided 2026-09-08: no — widen it. See D22, and T-29 for the implementation.**
The operator chose scan-and-WITHHOLD over the recommended scan-and-WARN, on the
grounds that an override row is a dated, hash-pinned, signed artifact where a
warning leaves no record: *"I totally accept the cost of writing a manual override
— that's going to track the choice and keep the audit trail."* The question as
originally posed is kept below.

**Raised 2026-09-08 while checking T-03's ranking**, and in no queue before that.

Gate 4 is deliberately scoped to `results/`, added 2026-09-01 "after a hand review
found a sub-5 cell count inside a file whose path is clean". Its stated reason for
exempting the rest is that "code and documentation are not subject to the outbound
**allowlist**" — a statement about gate 3, carried over to gate 4 without its own
justification.

The question that scope leaves open: **a `doc/` or `analysis/` file authored *on
Bianca* travels outbound with its contents never inspected.** Notes written while
looking at participant data are exactly the kind of file that lands in `doc/`. The
name gate still runs, so an identifier in the *filename* is caught; an identifier
in the *body* of a `doc/` text file is not.

This is an estimand-level scope question about what the gate is for, not a bug —
and it belongs to the operator, not to an agent. It may well be the right
boundary; it is simply not one that has been argued anywhere.
**Done when** a D-number records the intended boundary and its reason. If the
answer is "results/ only, deliberately", T-03 is the whole fix and this closes
with it. If the answer is wider, T-03's fix changes shape and this outranks
everything in tiers C–G.
**Cost if widened:** the scan currently runs on `results/` only, so the cap
(`content_scan_max`) and the unscannable reporting would apply to code and docs
too — and the tutorial's counts move.

### T-04 · ~~does an unscannable file still travel?~~ · DONE — D25, D29
**Travel half DONE 2026-11-26 — D29, option C + E.** An unread file is held when
it is over-cap text or outside `results/`, released by a `content:unread` row.
The reconciliation GUARD below is written (`test_postrun.R`, host `pr_bianca`).


**Model: Opus-only** — the open half is a disclosure-policy DECISION plus a verdict-reconciliation GUARD.
**The reporting half is closed, 2026-09-09, by D25.** `content_gate()` had one
word for three situations and for one of them it was false: `hash_mode()` decides
from the extension alone against a fixed ten-item `TEXT_EXT` and never opens the
file, so a `.svg` — plain text holding a coordinate per point and whatever label
was written on it — was announced as "binary, contents cannot be scanned". There
is now a `reason` on every branch (`binary` / `unlisted-ext` / `too-large`), a
byte sniff that tells the first two apart, and a console section grouped by reason
that `REVIEW.md` shares a table with. **No verdict changed**: what travelled still
travels.

**What is still open is the original question** — should an unread file travel at
all? Three things bear on it, all argued in D25: the population is unmeasured; the
`too-large` remedy has a hard 2 GiB ceiling and `config.sh` will accept a value
`config.R` rejects; and a hold means a hash-pinned row per figure per regeneration,
which the operator's own objection says would become automated copy-paste and stop
being a review. **Done when** a further D-number settles the travel half.

**GUARD required if it is ever settled by a verdict change:** the bundle selects
rows by **verdict equality** in three independent places and nothing reconciles
their sum against `nrow(g)`. A fourth verdict consumed by none of them yields a
file in no `CONTENTS.tsv`, no `WITHHELD.tsv`, no count and no `REVIEW.md`. That
assertion **passes today**, so write it alongside. Note also that the verdict
column is `%-20s`, which does **not** truncate — an over-long name misaligns every
captured console block instead.

#### The original entry, kept because the framing it used was wrong
### T-04 (original) · does an unscannable file still travel? · DECISION
(A) relabel only — the file packs, the verdict says nobody read it. (B) promote to
a hold — it does not travel until a reviewed row releases it; a default-deny
tightening needing a **new override rule key**, since `override_for` matches the
rule literally. `name_gate.R` says the flag exists "so a caller can refuse rather
than assume" — B was designed for and `postrun` chose otherwise, one line away.
**Done when** a D-number records the choice and its cost. No existing D covers it.
**GUARD required either way:** the bundle selects rows by **verdict equality** in
three independent places and nothing reconciles their sum against `nrow(g)`. A
fourth verdict consumed by none of them yields a file in no `CONTENTS.tsv`, no
`WITHHELD.tsv`, no count and no `REVIEW.md`. That reconciliation assertion
**passes today**, so it cannot fail first — write it alongside.
**Cost:** eight tutorial console blocks re-captured; the verdict column is
`%-20s`, capping any new name at 20 characters.

### T-39 · stable refusal CODES, not message prose · DECISION, and it belongs with T-32
**Model: Opus-only** — DECISION that changes every refusal path; the console format is the invariant-4 contract.

**Raised 2026-09-10** by all three reviewers in the T-33 cross-model review, and
by the same evidence that opened T-33's headline finding: deleting `move.sh`'s
`..` containment guard left its test file at **202 passed, 0 failed**, because
the scenario asserted only that the run halted. The fix used everywhere in T-33
was to pin the halt *message*:

```r
expect(grepl("'..' component in destination path", c11b$out, fixed = TRUE), ...)
```

That works and it is what the suite already does elsewhere — but it couples five
safety assertions to wording this project rewords often, and the reviewers are
right that the coupling is the wrong axis. The proposal is a stable token beside
the prose:

```
today:     HALT: '..' component in destination path (I13): analysis/../../escape.R
proposed:  HALT[DEST_PATH_ESCAPE]: '..' component in destination path (I13): ...
```

so the assertion becomes `grepl("DEST_PATH_ESCAPE", out, fixed = TRUE)` and
survives every rewording that does not change what was refused.

**Why it is a DECISION and not a test fix.** It changes production code on
**every refusal path** — `move.sh`'s `halt()`, and `stop()`/`halt()` in five R
tools — and invariant 4 is about what an operator reads on a console, so the
console format is part of the contract, not an implementation detail. `CLAUDE.md`
is explicit that a gate is not touched without a decision entry. Decide at least:

- the code vocabulary, and who may add one;
- whether codes go to stdout, stderr, or both (the suite captures both today, and
  the reviewers flagged that this is currently unstated);
- whether an unknown or missing code is itself a failure, so the scheme cannot
  rot into decoration;
- whether the code, the prose, or both are the contract for a downstream project.

**Do it WITH T-32, not before it** (operator's decision, 2026-09-10). The Python
port needs a refusal protocol regardless; defining it once for both
implementations is cheaper than retrofitting R alone and then porting the
retrofit. It also gives the port something better than message-matching to be
validated against — which is the whole reason the review raised it.

**Done when** a numbered `DECISIONS.md` entry records the vocabulary and the
stream, AND `test_move_sh.R`'s five reason-pinned refusals assert the code rather
than the prose, AND rewording one of those messages leaves the suite green while
changing its code fails it. That last clause is the test: it is the pair of runs
that shows the coupling actually moved.

### T-05 · the remedy names the wrong instrument · DECISION
**Model: Opus-only** — DECISION about what a disclosure tool should suggest.
Under `gate_mode = allowlist` the suggested remedy points at the wrong tool. Not a
bug with an obvious fix — the question is what a disclosure tool *should* suggest,
which deserves review rather than speed.
**Done when** a D-number records it. **Rationale:** `HANDOVER` 1b.

### T-06 · Appendix A diverges the two hosts' `allowlist.tsv`
**Model: Sonnet-eligible** — tutorial reordering. The red test must assert the two hosts' allowlists END UP EQUAL, not where text sits in the README. Escalate if any captured block or `src/` changes; the rows travel as a policy file through `doc/`.
The tool behaves correctly throughout; the *arc* needs reordering. **Read this
before running the tutorial on Bianca.** Simplest remedy: write the allowlist rows
on the workstation and let them travel in with cycle 2.
**Done when** the tutorial's arc no longer produces divergent copies and
`test_iris_scenario.R` covers the ordering. **Rationale:** `HANDOVER` 1b.

### T-07 · `--purge-backups` unreachable via the installed placer
**Model: Opus-only** — installed-form bundle discovery halts (`move.sh` ~505-523) before purge mode is reached; the fix reorders placer control flow, and `--purge-backups` deletes.
**Done when** a `test_move_sh.R` assertion reaches `--purge-backups` through the
installed form, failing first. **Rationale:** `HANDOVER` 7c.

### T-08 · the installed form skips the placer-identity check · DECISION
**Model: Opus-only** — DECISION on whether the placer-identity check moves or the threat model stops claiming it.
`THREAT_MODEL.md` advertises a check the installed invocation does not perform.
Either the check moves, or the threat model stops claiming it. **Done when** a
D-number records which. **Rationale:** `HANDOVER` 7c.

### T-09 · `gate_mode` default disagrees with the shipped file
**Model: Opus-only** — picks the intended default of a disclosure gate; a wrong pick silently changes which mode runs.
Built-in default `allowlist`; shipped `sync.conf` says `review`. A missing key
silently selects the *stricter* mode and a different set of tutorial numbers.
**Done when** `test_config.R` pins the intended default and the two agree,
failing first. **Rationale:** `HANDOVER` 7g.

### T-10 · step 0's tooling upload has no binary-mode instruction
**Model: Sonnet-eligible** — tutorial text. The step-0 upload is PROSE (`scenario/iris/README.md`, "SFTP the tree..."), and a lint over fenced blocks would go green while the defect survives, so it must scan prose. Any lint needs a known-verdict fixture first; Opus reviews.
The first transfer a first-timer makes, and content identity is raw bytes.
**Done when** the tutorial says `binary` there and a lint or test asserts every
SFTP instruction in the document does.
**Rationale:** `HANDOVER` 7g.

### T-11 · a false comment in `sync_check write`
**Model: Opus-only** — which of comment or code is right depends on baseline-writer semantics; the comment-only branch is trivial once Opus decides.
"Fail before hashing" is not what the code does — the denylist runs after.
**Done when** the comment matches the code, or the code matches the comment, with
a test pinning whichever is chosen. **Rationale:** `HANDOVER` 7e.

### T-12 · `pack_transfer` hashes `move.sh` twice
**Model: Opus-only** — the redundant hash sits inside the bundle placer's copy verification (`pack_transfer.R`, the move.sh copy check), so removing it changes what proves the placer arrived intact.
The only genuinely redundant per-byte work found. **Note what is NOT here:**
postrun already hashes each tracked file exactly once, and the repeat *across*
runs is D12's dry-run-first design, not waste. A persistent cache has **no safe
key** — mtime+size is precisely what raw-byte identity rejects.
**Done when** the second hash is gone and a test pins the count.
**Rationale:** `HANDOVER` 7e.

### T-35 · ~~`content_gate()` needs `hash_util.R`, and `name_gate.R` does not load it~~ · DONE
**Closed 2026-09-30 — it was already fixed.** The fix landed inside 6be1b89 (D25) on
2026-09-10 without a queue update: `name_gate.R` now sources `hash_util.R` under an
`exists("hash_mode")` guard, and `test_name_gate.R` carries the fresh-process test
(the `T-35` block). Checked 2026-09-30 with the same probe the test runs — a fresh
`Rscript` sourcing only `name_gate.R` and calling `content_gate()` on a `.txt` file:
**fails at 67aa1de** (`content_gate` dies on the missing `hash_mode`), **passes at
6be1b89 and at HEAD** (`scanned=TRUE`). The full suite was not re-run for this close.
The original entry follows, kept for its reasoning.

**Found 2026-09-08 while writing D24's tests**, which are the first
`content_gate()` calls in `test_name_gate.R`. `name_gate.R` sources `config.R`
for itself (line 41, with a directory-discovery dance) but not `hash_util.R` —
and `content_gate()` calls `hash_mode()`. So a bare `source("src/name_gate.R")`
gives you a content gate that dies on its first call with
`could not find function "hash_mode"`. Nothing caught it because every existing
caller — `postrun.R`, `test_postrun.R`, `test_iris_scenario.R` — happens to load
`hash_util.R` first, for its own reasons.

The test now sources `hash_util.R` itself, which is honest but leaves the module
one call away from breaking for the next reader. **Not fixed inside T-30** because
making the gate self-sufficient changes what every caller loads, and a load-order
change deserves its own red test rather than a ride on someone else's.

**Note the shape, because it is the same one as the `.subtree_of` note in D24's
design:** the gate is documented as usable standalone (`assert_name_gate`'s
comment says so explicitly — "the gate must stay usable alone"), and one of its
two entry points is not.

**Done when** `source("src/name_gate.R")` alone is enough to call
`content_gate()`, with an assertion watched failing first — the natural one is a
fresh `Rscript -e` that sources only `name_gate.R` and calls the content gate.

### T-45 · ~~the external sha256 fallback fails on a path with a space~~ · DONE
**DONE 2026-11-26.** `hash_util.R` passes the path through `shQuote()`, type
`cmd` on Windows and `sh` elsewhere. `test_hash_util.R` forces the external
hasher on every R and hashes a name with spaces; it was watched failing (NA) under
R 4.6.1 and 3.6.0, and passes on both. **Only the Windows branch was run.** The
`sh` branch is what Bianca uses; confirm it there with one `postrun` dry run under
an R below 4.5 on a tree holding a name with a space.

**Confirmed on Bianca 2026-11-27** (the 8307 project, operator's console): a
`postrun` dry run at f4ef30e (placed by `move.sh --apply`, baseline epoch 4) under
R 3.6.0, `.HASH_IMPL$name` reporting the external `sha256sum`, on a tracked tree
holding an unchanged name with a space. Result "Nothing to review", no HALT, no
spurious CHANGED row. The R >= 4.5 workaround is no longer needed for `postrun`.
**Limit:** only `classify_out`'s snapshot hashing ran; nothing was ahead, so the
gate and pack paths hashed nothing under the external hasher in that run.

**Model: Opus-only** — content identity (I8) on the R this project is base-only for.
**Found 2026-11-26** by the 8307 project, on Bianca at 0e9fa4d, with an R below 4.5
loaded: `postrun.R` halted with `content_hash: file exists but could not be read
(sha256sum (external; ...) gave no digest): doc/<a name with spaces>.docx`.
`hash_util.R:79` calls `system2(exe, c(args, pth))`, and `system2()` does not quote
its arguments, so the path is split at each space and `sha256sum` exits non-zero.
**Reproduced locally under R 3.6.0**: the same bytes hash at `nospace.docx` and
give `NA` at `Sampling report v2.docx`. It fails safe (HALT, nothing travels) but
blocks `postrun`, `sync_check` and `pack_transfer` on R < 4.5 whenever a tracked
name has a space. `move.sh` is unaffected (bash quotes). The suite never saw it:
no fixture name has a space, and `test_move_sh.R` requires a space-free root.
Workaround: load an R >= 4.5 (internal `tools::sha256sum`); the suite and
preflight compare the two hashers byte for byte.
**Done when** a test hashes a file whose name has a space through the EXTERNAL
implementation (forced, so it runs under R 4.6.1 too), watched failing first, and
`shQuote()` on the path (and `args`) makes it pass under both R versions.

### T-44 · ~~the content scan silently reads nothing in a non-UTF-8 file~~ · DONE
**DONE 2026-11-26 — D28.** The fix proposed below, with two changes. NULs are
**deleted**, not turned into spaces: a space blinds the scan to UTF-16 text, which
would then pass clean. And a second defect of the same class turned up while
building it: M2's leading capture can hold one non-ASCII byte, and `as.integer()`
on it was an R error (`invalid multibyte string`, on `src/sync_check.R` in the
suite's own tree sweep). `test_name_gate.R`'s T-44 block was watched failing under
R 4.6.1: latin-1 blind, NUL an error, line number absent. The adjacent-byte and
UTF-16 cases were watched failing against the intermediate builds. It passes under
4.6.1 and 3.6.0.

**Model: Opus-only** — a gate that reports "scanned" without having matched anything (invariants 1 and 4).
**Found 2026-11-25** while probing what T-37's option (c) would feed the scan.
Measured with the real `content_gate()` on a `.txt` (a type scanned today): 9000
bytes of `a`, one extra byte, then ` n=3\n`.

| extra byte | R 4.6.1, UTF-8 locale | R 3.6.0, Windows non-UTF-8 locale |
|---|---|---|
| none | scanned, 1 finding | scanned, 1 finding |
| `0xE5` (latin-1 `å`) | **scanned, 0 findings**, 3 warnings ("input string 1 is invalid UTF-8") | scanned, 1 finding |
| `0x00` | R error `embedded nul in string` | same |

The latin-1 row is the defect: the file would be reported clean and travel. It is
realistic (a CSV saved from Excel on Swedish Windows is in a Windows code page,
not UTF-8). Exposure depends on the R locale `postrun` runs in; Bianca's locale is
not yet known (operator: `Rscript -e 'l10n_info()'`). The NUL row is fail-safe —
`postrun.R:367` calls `content_gate()` unwrapped, so the run dies and nothing
travels — but it is a raw R error, not a `HALT`.

**Proposed fix, probed on both R versions:** in `content_gate()`, replace NUL
bytes with `0x20` before `rawToChar()`, and mark the string `Encoding(txt) <-
"bytes"` so every `gregexpr()`, `substring()` and the LF positions work in bytes.
All four probe cases (clean, NUL, latin-1, multi-byte UTF-8 before the hit) then
find `n=3` with the right line and no warnings. The T-38 line-number comment in
`name_gate.R` (`.ng_lines_of`, "CHARACTER UNITS, NOT BYTES") must be rewritten to
match; T-38's tests in `test_postrun.R` pin the lines and must stay green.

**Done when** `test_name_gate.R` asserts, watched failing first, that a scanned
file with a latin-1 byte and `n=3` yields a `content:M2:small_count` finding, and
that a scanned file with a NUL byte yields a finding rather than an error — under
R 4.6.1 (where the latin-1 case fails today) and R 3.6.0.

### T-37 · the content scan reads ten extensions, and nobody widened that with D22 · DECISION
**BUILT 2026-11-26 — D28.** One part of "done when" is still open: the cost
measured over a **real** tracked tree. This repo's own tree has only 4 tracked
files outside `TEXT_EXT`, none withheld (D28). The operator runs that measurement
on a governed project, with its own `identifiers.tsv`.

**DECIDED 2026-11-25: option (c)** — the operator, after examples and edge cases:
scan any file whose bytes look like text (D25's sniff: no NUL, valid UTF-8 in the
first 8 KiB), and leave `TEXT_EXT` alone. `TEXT_EXT` also sets the manifest `mode`
column, which `sync_check.R:545`, `pack_transfer.R:180` and `postrun.R:241`
compare; growing it (options a/b) would report every existing `.svg`/`.py` as
changed and re-send it, and `pack_transfer.R:245` would HALT on any of them with
CR bytes. Option (c) touches neither. Build **after T-44**, which makes the
reading path safe for the bytes the sniff cannot see. Known costs to record in
the D-number: a self-contained HTML report (base64 images) carries ~31 false M2
hits per MB (simulated, 20 draws, range 20–46), so it is withheld below 5 MB and
travels unread above it; an SVG from base R's `svg()` probably draws text as glyph
outlines, so "scanned, clean" is weaker for it (unverified — check one file); the
`unlisted-ext` reason and its console/REVIEW.md group disappear. T-04's travel
half is discussed with the operator only after T-37 lands.
**Model: Opus-only** — DECISION about what the gate reads; the cost must be measured over a real tree.
**Raised by D25, 2026-09-09.** D22 widened the *directories* the content scan
covers — `analysis/ src/ doc/ results/` instead of `results/` alone. Nobody
widened the *file types*. `TEXT_EXT` (`hash_util.R`) is ten entries — `r rmd md
txt tsv csv json sh yml yaml` — is not a config key, and predates D22 by weeks.

So the scan still declines `.py`, `.sql`, `.qmd`, `.html`, `.tex`, `.log`, `.xml`
and `.svg`. Several are ordinary analysis outputs, and **`.svg` is the one that
matters**: it is plain text carrying a coordinate pair per point plus any label
written beside it, so a figure exported with specimen codes as point labels holds
those codes in readable ASCII, clears the name gate on a clean filename, and
travels unread. Since D25 the operator is at least *told* that in as many words.

Not folded into D25, on the reasoning D22 used for T-30: changing what a gate
**reads** is a different decision from changing what it **says**, and this one has
a real cost — files that travel unread today would start being scanned, and some
would then be withheld. The cost is unmeasured; measuring it is the first step.

**Done when** a D-number records whether `TEXT_EXT` grows, whether it becomes a
config key, and what the change withholds that travels today — measured over a
real tracked tree, not estimated. **Read the D22 addendum first**: its estimate of
exactly this kind of cost was wrong by an order of magnitude, twice, both times by
measuring a different set than the gate sees.

### T-38 · ~~the console names the token but not the line it is on~~ · DONE
**DONE 2026-11-25.** Built by a relay run in `b424277` (2026-11-15): `name_gate.R`
records the line of each match, `postrun.R` prints `(line N)` / `(lines N, M)` on
the `[console only]` line, and `test_postrun.R` pins it. The "watched failing
first" claim rested on the relay's word, so it was re-measured 2026-11-25: with
the `postrun.R` console block reverted to its pre-`b424277` form, `test_postrun.R`
alone gave 257 passed / 3 failed — exactly the three console-line assertions
(plural, singular, no-line-break file). Restored: 260 / 0. The I5 absence
assertions do not fail on that revert, by design; their positive control is the
planted host (`pr_linenum_planted`), which shows the same bundle-byte search finds
all three annotation strings when they do travel.

**Model: Opus-only** — disclosure surface: the line number must appear in no bundle file (I5) — an ABSENCE assertion that needs a control.
**Requested by the operator 2026-09-09** ("that will make manual audits a whole
lot easier"), while reading D25. `postrun.R` prints, console-only,
`[console only] results/model_summary.txt: content:M2:small_count=3` — the matched
value, but not where it is. Fine for a 30-line result file; friction in a 450-line
script, which is exactly the surface D22 widened onto.

The offsets already exist: `content_gate()` finds every hit with `gregexpr()`, and
converting an offset to a line number is counting newlines before it. It stays
**console-only** — a line number is a pointer to the disclosure, so writing it to
a bundle or a journal would breach I5 exactly as the token does.

**Sequencing:** this changes captured console output, so it lands **before**
T-31's capture or that capture is paid for twice. Same argument as D25.

**Done when** `test_postrun.R` asserts, watched failing first, that a content
finding names the line, and that the line number appears in no file the bundle
carries.

### T-36 · ~~the fake host cannot be built anywhere but `src/`~~ · CLOSED — overtaken
**Closed 2026-11-27, on the operator's delegation.** Both of its reasons are gone:
the F1 defect it was to pin end to end lived in the M2 narrowing, which the D24
reversal (67aa1de) removed, so no assertion about it can fail against today's
code; and "every layout assumption is untestable" no longer holds —
`test_config.R`'s second-project fixture (`tools/` install, `track_dirs = code
notes output`) runs `sync_check`, `pack_transfer` and `move.sh` end to end on a
non-default layout. What remains, a general `make_fake_tree(track_dirs, tool_dir,
conf)`, is a convenience: take it up inside T-02 if T-02's tests want it. If it is
built, write `sync.conf` only when asked and only with the keys given, or the
fixtures silently leave the built-in `gate_mode`. The original entry:

**Model: Opus-only** — until re-scoped. Its Done-when is stale: `.is_tool_file` went with the D24 reversal (67aa1de), so "src/ KEEPS M2" can no longer fail against today's code, and only 3 `.tool_dir()` copies remain. A `sync.conf` written by default would also silently move fixtures off the built-in `gate_mode`.
**Found 2026-09-09**, while writing the regression test for D24's F1 defect. That
defect was the narrowing keying off the literal `"src/"` while the tool supports
being installed in `tools/` or `.sync/` — in which layout it exempted the
operator's own `src/` and stopped exempting the tool. It is fixed, and pinned at
unit level on `.is_tool_file()` with an injected tool directory.

**What is missing is the end-to-end version**, and the blocker is the harness:
`make_fake_tree()` (`src/tests/helpers.R:120`) hardcodes `c("analysis", "src",
"doc", "results")` and writes no `sync.conf`, so no test can build a host whose
tool lives outside `src/` or whose `track_dirs` differ from the default. The
red-team pass that found F1 had to build such a tree by hand in a scratch script.

This is worth more than F1: **every assumption the tool makes about its own
layout is currently untestable**, and `.tool_dir()` is duplicated in
`postrun.R`, `pack_transfer.R` and `stage_review.R`, with a fourth copy now in
`name_gate.R`. T-02 will touch all of them.

**Done when** `make_fake_tree()` takes the tracked dirs and the tool dir as
arguments, writes a matching `sync.conf`, and a `test_postrun.R` assertion builds
a `tools/` install and shows that the operator's `src/` KEEPS M2 there —
watched failing first against the reverted prefix predicate.

### T-13 · `stage_review --apply` installs `MANIFEST_BIANCA.tsv` · DONE — D26, D27
**Return half done 2026-11-18.** D26 records the install rule: DRIFT does not
block it, placement is decided against Bianca's manifest when it is newer, and it
refuses a self-contradicting bundle or a same-epoch divergence. Red tests in
`test_postrun.R` (stale local, the jump, all three refusals) and
`test_roundtrip.R`, whose new cycle 3 drives a both-sides edit end to end — the
premise D26 point 1 rests on. Five mutations, one per rule, each caught by its own
assertions. `stage_review`'s console output changed: steps 7/8 are in T-31's
re-capture set already.

**Confirmed on real Bianca 2026-11-19** (the `t26` rehearsal tree, R 3.6.0): a push
took Bianca to epoch 5 with no hand carry; the review bundle's dry run announced
`epoch 4 -> 5`, `--apply` printed `BASELINE INSTALLED`, both hosts then held the
same epoch-5 content hash, epoch 4 was archived, and `verify` was OK.

**Code-only half done 2026-11-19 — D27** (point 3 below, on the operator's
proposal): with nothing to send, `postrun --pack` builds a baseline-only bundle,
and `stage_review --apply` installs it. Two pushes with nothing between them no
longer need the hand copy. The step count is the same; the copy is now checked.
`test_roundtrip.R` cycle 4 drives that end to end, and it was red before the
change: the second push was refused. `postrun`'s and `move.sh`'s console output
changed, so tutorial step 4's closing block joins T-31's re-capture set.

**D27 confirmed on real Bianca 2026-11-25** (`t26`, R 3.6.0): a push of the D27
tool took Bianca to epoch 6; with nothing changed there, `postrun` announced
`BASELINE-ONLY` and `--pack` built a bundle with no payload; the local dry run
said `This is a baseline-only bundle` and `epoch 5 -> 6`, `--apply` placed 0 files
and printed `BASELINE INSTALLED`, both hosts then held the same epoch-6 content
hash, epoch 5 was archived, and `verify` was OK.

**Model: Opus-only** — DECISION on baseline install rules (I11).
Postponed 2026-09-07 for a specific unresolved rule, not caution: **when** to
install. DRIFT decides it — if files were skipped because the local copy differs,
the tree does not match the manifest it would install, and advancing a baseline
over a partial placement is what I11 forbids.
**Done when** a D-number states the install condition. **Rationale:** `HANDOVER` 6e.

**PROMOTED 2026-09-21 by the T-26 run, which supplied both the evidence and the
missing data point.** Three things, all measured rather than argued:

1. **It would have prevented a real failure, in the first run that could meet
   it.** The operator staged a review bundle packed against Bianca's epoch 2
   while local sat at epoch 1, then packed cycle 2 against that stale baseline.
   The payload came out at **5 files instead of 3** — `00_make_specimens.R` and
   `doc/identifiers.tsv` swept back in because a stale baseline does not know
   Bianca already holds them — and `move.sh` would have refused the carry
   outright on **A0 STALE BASELINE** (`move.sh:750`), which has no override by
   design. Caught before the upload only because the dry run was read. Had
   `stage_review --apply` installed Bianca's manifest, local would have been at
   epoch 2 and the pack correct first time.
2. **The `drift 0` case is now observed, which is exactly what the postponed
   rule was waiting for.** That staging reported `new 4  update 1  already 0
   drift 0` — a complete placement, tree matching the manifest it would install,
   I11 satisfied. So the install condition has at least one confirmed-safe
   branch: install iff nothing was skipped and `drift == 0`. The DRIFT branch
   still needs deciding; it is no longer the whole question.
3. **THERE ARE TWO MANUAL CARRIES AND THIS TASK ONLY REMOVES ONE.** Worth stating
   because the task's title hides it:

   | after | who advances | how local finds out today |
   |---|---|---|
   | `move.sh --apply` on Bianca | Bianca → epoch N+1 | **hand-carry** — the one that bit the operator |
   | `postrun --pack` on Bianca | nobody (I11) | the review bundle — what T-13 automates |

   T-13 closes the first case **only because an outbound leg happens between the
   two pushes**, as it does in the tutorial. Push code twice with no results
   coming back — ordinary in early project work — and local is stale again at the
   second push, halting on A0 with nothing having gone wrong. So either the
   decision covers the inbound leg too (`move.sh --apply` leaving the new manifest
   where the operator's next download collects it), or T-13 ships knowing it
   halves a problem rather than solving it. **Say which in the D-entry.**

### T-14 · tool directories under `.bt/`
**Model: Opus-only** — relocates `wharf/` and `archive/`; touches `move.sh` and config; blocked on T-32.
Scope to `wharf/` and `archive/` only.
**Done when** `test_config.R` and `test_move_sh.R` pass with the relocated
directories, failing first. **Trap:** `sync.conf` must stay at the project root —
both the tutorial's step 0 and the third parser (T-27) use it as their marker.
**Rationale:** `HANDOVER` 6c.

### T-15 · `pack_transfer --normalize-eol`
**Model: Opus-only** — rewrites bytes in place; content identity is raw bytes.
The *message* half shipped in `ad6a129`; this is the check-and-replace half.
**Done when** a test asserts CR bytes are stripped in place on request and that
the default still HALTs. **Rationale:** `HANDOVER` 6d.

### T-16 · ~~`sync_check verify` inside `move.sh --apply`~~ · DONE
**DONE 2026-11-27 — D30.** `move.sh --apply` runs `tree_verify` after the
baseline is installed, in bash with no R, and exits 5 when the tree does not
match. `test_move_sh.R` T-16c runs it with R shadowed off PATH. **Not yet run on
Bianca**: confirm it with the next real `--apply` there, which is also the first
exchange that ships it, so it is the one that tests the installed-`config.sh`
reasoning in D30.

**Model: Opus-only** — the largest of the 6-series; bash-side placer verification without R.
The largest of the 6-series and the most to get right — bash-side, no R.
**Done when** `test_move_sh.R` asserts the placer verifies without R present.
**Rationale:** `HANDOVER` 6b.
**Plan: `doc/TASK_T16_tree_verify.md`** (2026-11-27). Operator decisions recorded
there: the baseline still installs and a non-clean tree exits a new status 5; no
opt-out flag. Planned on Opus, coded through llm-relay.

### T-17 · say where to do what
**Model: Opus-only** — as scoped ("every tool's banner") it includes `move.sh`, which is itself an escalation trigger. Flips to Sonnet-eligible only if restricted to R tools with static labels; an inferred host role depends on T-02.
**Take the non-colour version.** Colour costs 16 verbatim tutorial blocks plus 2
elsewhere re-captured, and **ANSI inside a fixed-width field destroys column
alignment** (demonstrated). A `where` column already exists in one place; extend
it, and put an explicit host label in every banner — survives redirection and a
piped log, and works for a reader who cannot see colour.
**Done when** every tool's banner names its host role and a test asserts it.
**Rationale:** `HANDOVER` 7f.

### T-18 · `--root` on every tool
**Model: Opus-only** — path handling in every tool; `wd_name` is a leaf-basename tripwire.
Only `move.sh` has it. Probably the real friction behind "not hardcoded to
`/proj`" — the rest of that request is **already satisfied**: every `/proj` is
prose or fixture, and an absolute `wharf_dir` already works end to end.
**Done when** each tool accepts `--root=` and a test exercises one from outside
the tree. **Also:** `wd_name` is compared as a leaf *basename*, so an absolute
path there can never match. **Rationale:** `HANDOVER` 7b.

### T-19 · batch the scan, not the decision · DECISION
**Model: Opus-only** — DECISION; the reporting channel touches I5 and invariant 4.
The operator's clarification: the *checking of the bigger files*, to catch whether
any are dodgy — **"the arbitering is the user's task."** So D12 is not in the way.
Two traps are, and both are about the reporting channel: batching turns postrun's
**console-only** disclosure detail into a durable file, and console-only exists so
unnameable detail does not persist (I5); and under `sbatch` the **exit status
reports submission, not the gate**, which breaks invariant 4.
**Done when** a D-number records how the scan reports back. **No Slurm assumption
exists anywhere in the repo** — this is a new dependency. **Rationale:** `HANDOVER` 7e.

### T-20 · rename `supr_user` to `uppmax_user`
**Model: Opus-only** — fold into T-02 (ordered two-host schema change).
**Re-confirmed by the operator 2026-11-26, and the 2026-09-08 doubt is withdrawn.**
That doubt said a centre-named key would be wrong on Arrhenius; the tool is now
Bianca-only (see the constraints table), so `uppmax_user` is right. The login is
UPPMAX's: every HPC facility issues its own username, and it may or may not match
the SUPR or NAISS one.
Settled by the operator: **UPPMAX owns the identifier** ("this was my
misunderstanding"). The prose was corrected on 2026-09-08; the **key** and the
tutorial's `<supr-user>` placeholder were deliberately left, because half a sweep
leaves the docs and the config disagreeing.
**Done when** `test_config.R` passes on the new key in both parsers and no
`supr_user` remains — ~40 occurrences across 8 files.
**Do it inside T-02**, not separately: both are ordered two-host schema changes
and doing them apart pays the migration cost twice.
**Built 2026-11-27 with T-02:** the live surfaces (`src/`, `sync.conf`, the
tutorial) are renamed, and the Done-when sweep is the `T-20` block in
`test_config.R` (retired key names survive only on `RETIRED-OK`-marked lines,
in pinned fixtures and in records, which keep the old name on purpose).
**Rationale:** `HANDOVER` 7a.

### T-41 · the tutorial never says which SHELL the local host needs · DECISION
**Model: Opus-only** — a DECISION entry; the operator decides, and every DECISION is Opus-only.
**Raised 2026-09-10**, when a `grep -E …` line in `TASK_bianca_cycle2.md`'s local
section failed for the operator with `The term 'grep' is not recognized`. The run
sheet was fixed for that run (PowerShell); **the shipped tutorial has the same gap
and a wider audience** — NBIS colleagues on their own machines and their own OSs.

`scenario/iris/README.md` is POSIX throughout and never states that the *local*
host needs a bash prompt, nor what to do on Windows or macOS. Two facts, both
measured rather than assumed, decide the shape of the answer:

- **bash is already a hard local dependency.** `preflight.R` FAILs without it
  (`not found -- move.sh cannot run on this host`) and *uses* it for the
  `content identity (R == bash)` and `C-locale ordering` checks the protocol
  rests on. So a Windows operator without Git Bash never passes step 1.
- **But the operator need not be standing in bash.** Preflight invokes it; the
  tool surface is `Rscript`, which is shell-agnostic. Only inspection and
  file-copy commands differ by shell. The two were conflated once already, on
  the day this was raised.

So the choice is not "bash or PowerShell" but **where the OS-specific advice
goes**: into *how you get a prompt and what to install*, or into *a second
spelling of every command*. Recommended: the former — one dialect for commands,
a short per-OS block up front (Git Bash on Windows and `/c/` paths; Terminal on
macOS, where bash is **3.2 for ever**, so expect a version WARN that is
legitimate on a local host since `move.sh` is Bianca's placer and `stage_review.R`
is pure R; any terminal on Linux). The alternative doubles every command block
into a dialect nobody runs and nobody tests.

**Decide at least:** whether the tutorial standardises on bash locally or carries
both dialects; whether the macOS bash-3.2 WARN gets named at step 1, since that
step teaches counting warnings and an unexplained one trains the wrong habit; and
whether a PowerShell operator is told that `Get-Content | Set-Content` and `>`
rewrite bytes — the trap that would silently corrupt T-32's frozen fixtures.
**Done when** a D-number records it. **Adjacent to T-17**, which asks for a host
label on every block: the label people need is `local` vs `Bianca`, and the
per-OS note only ever attaches to `local`.

### T-43 · preflight picks WSL's bash over a per-user Git for Windows · DONE
**Reported 2026-11-25** by a downstream project installing the tool on a Windows
workstation with Git for Windows installed per-user (`%LOCALAPPDATA%\Programs\Git`)
and WSL present. R's `Sys.which("bash")` searches System32 before PATH, so it
returns the WSL launcher; preflight's fallback list named only `Program Files\Git`,
so the launcher won by default and preflight FAILed bash, shell utilities, content
identity and C-locale ordering. The suite ran green on the same machine, because
`bash_candidates()` in `tests/helpers.R` already listed the per-user path — two
lookups that had drifted apart.

**Done 2026-11-25.** `preflight.R` carries the same list, in the same order.
`test_preflight.R` +3 assertions: preflight's `bash` line PASSes and names the
bash `find_bash()` chose — watched failing against the old list with exactly the
reported output, and it fails on any future drift between the two lists on a
machine that exposes it. Suite 1305 / 0 under R 4.6.1, 1303 / 0 under R 3.6.0.
The duplicated list is the T-36 defect class (`.tool_dir()` copies); not
refactored here.

### T-42 · DRIFT on a `results/` file nobody edited, blamed on a "local edit" · DONE
**Done 2026-11-18.** `stage_review.R` now splits DRIFT by cause: a path with a
baseline row is still a local edit; a path with **no** baseline row is reported as
exactly that, with the remedy (take the bundle's copy if you did not edit yours).
The skip itself is unchanged. `test_postrun.R` +6 assertions: the two cause
assertions were watched failing against the old message, and a mutation calling
*every* DRIFT "no baseline row" fails the new guard on the real-edit case. The
tutorial's `Rough edges` list carries it.

**`STAGED.tsv` deliberately does NOT inform the cause.** It could prove more — that
the copy here is the one an earlier bundle placed and is untouched since — but a
tool holding that proof should then UPDATE rather than skip, and that changes what
gets placed (invariant 2), which is a decision, not a message fix. It belongs with
T-13's D26, where the same window is being decided.

**Model: Opus-only** — baseline semantics; also decide whether `STAGED.tsv` should inform the cause.
**Raised by the T-26 run, 2026-09-22**, staging cycle 2's review bundle. Not on
the tutorial's "Rough edges you will meet" list — whose own closing line says
anything not on it is worth reporting.

```
   DRIFT    results/tuning_note.txt
DRIFT -- these were NOT placed. Your copy differs from the baseline, so it
carries a local edit, and the tool does not choose between two versions
```

**Nobody had edited it locally.** Local's copy arrived in cycle 1's bundle; the
only writer either side was Bianca.

**Why it happens, traced rather than guessed.** `results/` had **never been in the
baseline**: epoch 4 was the first to carry `results` rows, and epochs 1–3 had none.
That is by design — `pack_transfer.R:276` builds the candidate from local's rows
for *push* dirs plus **the baseline's** rows for everything else, precisely because
local's view of Bianca-owned `results/` is not authoritative. Epoch 1 was authored
with `results 0`, so the emptiness propagated forward through every inbound leg.
Only `sync_check.R write` on Bianca can introduce `results` rows, and that runs
once per *outbound* exchange, after local has reviewed.

So between a first `stage_review --apply` and the next `sync_check.R write`, the
baseline has no row for any `results/` file, and stage_review cannot distinguish
"local edited this" from "the baseline has never heard of this". It resolves to
DRIFT — the fail-safe direction, and the right one — **but reports a cause that
is false**, which is the actual defect. Same family as the `committed` column and
the "did not answer" timeout wording: a diagnostic that names the wrong reason
sends the operator looking in the wrong place.

**It is not an edge case.** Three files in the same bundle escaped only because
their bytes happened to be byte-identical to local's (`ALREADY`); the one file
that genuinely changed between cycles drifted. Every project meets this on its
second exchange, on whichever results file changed.

**Done when** `test_stage_review.R` asserts, watched failing first, that a
`results/` file absent from the baseline and differing from the incoming copy is
reported with a cause naming the missing baseline row rather than a local edit —
and that the placement decision itself is unchanged, because skipping is correct.
**Decide too** whether `STAGED.tsv` should inform it: `pack_transfer.R:121-132`
already solves the mirror-image problem on the packing side for exactly this
window, and the comment there describes this same interval. **Also add it to the
tutorial's `Rough edges` list**, which is where an operator would look first.
**Rationale:** `TASK_bianca_cycle2.md` §5.

### T-21 · 11 deferred tutorial findings
**Model: Opus-only** — "fixed or declined in HANDOVER" is not a test; console-output findings need a re-capture from a real run. Split per finding if any is later handed to Sonnet.
Upheld by the 2026-09-07 review, deferred because each either changes captured
console output — which must be **re-captured from a real run, never hand-edited**
— or is cosmetic. None is a correctness bug in the tooling.
**Done when** each is fixed or explicitly declined in `HANDOVER` 1r.

### T-22 · 3 tutorial findings with no verdict
**Model: Opus-only** — verification of unaccounted findings. Needs an explicit workflow opt-in; keep it under 5 agents.
Their verifiers died on API errors: 22 upheld + 49 refuted = 71, not 74. **They
are unaccounted for, not cleared.**
**Done when** re-run from `resumeFromRunId: wf_6a7ad98c-ff4`, which replays the
cached agents and re-runs only the five that failed or ran unreviewed.

### T-23 · split `dev/` out of `doc/` · OPERATOR, BLOCKED
**Model: n/a** — OPERATOR — blocked on a permission only the operator can change.
Sized at 42 references across 11 files and deferred by decision. **Blocked on a
permission change only the operator can make.** Note the trap: `HANDOVER.md` is
the file an agent reads first, so moving it into an unlisted `dev/` puts it
permanently out of reach unless the `allow_paths` entry follows it.
**Rationale:** `HANDOVER` 4a.

### T-24 · packaging · DECISION
**Model: Opus-only** — DECISION on packaging.
R package vs scripts, one repo vs two. Deliberately open, and **not** the same
question as T-01 — it does not address setup cost. **Rationale:** `HANDOVER` 4.

### T-25 · the pre-publication audit · OPERATOR
**Model: n/a** — OPERATOR — if an agent assists with the history audit, use Opus.
A private remote exists; a **public** one waits on this. Cleared so far: the
2026-09-07 hygiene review found the scenario's identifiers, hashes, paths and
reviewer names verifiably synthetic, and D9 is now enforced by
`.githooks/pre-commit` (item 5a). **Still open:** `sync.conf` names a real UPPMAX
user and allocation, and the hook guards commits, not history.
**Rationale:** `HANDOVER` 5, 5a.

### T-26 · cycle 2 on real Bianca · OPERATOR
Never run. `MUVR2` under `module load` is the one unverified surface. Do not run
the transfer tooling on Bianca from a script or an agent.

**Read `TASK_bianca_cycle2.md` — the run sheet, written 2026-09-10.** It carries
the four payloads (the `compMax` guard and three siblings; the three drift-prone
diagnostics; the unlooked-at `plsda_scores.png`; and **T-32's frozen fixtures**),
the four preconditions that each cost a second session if met on the host instead
of before it, and what the session is explicitly *not* for.

**Why it is now the most pressing block rather than "schedule when convenient":**
T-32's `Sequence` requires fixtures from a real exchange *before* the port starts,
so T-26 sits upstream of the node that gates T-01, T-02, T-14, T-18 and T-20.
Freeze the **manifest's bytes**, not only the verdicts — the verdicts are
perishable under T-37 and the bytes are what every language-entanglement risk
corrupts invisibly.

**Done when** the run sheet's §5 table is filled in and recorded: a cycle-2 item
in `HANDOVER` beside 1z's cycle-1 one, and any reordering moved here.
**Rationale:** `HANDOVER` 1z, 1a.

### T-27 · record the 2026-09-08 egress-guard work
**Model: Opus-only** — no test is named, and the egress hook is on the invariant surface; checking it means reading `~/.claude/llm-egress-guard.js`, outside the repo.
`NOTE_llm_egress_guard.md` predates three changes: R2's hyphen and regex-escape
false positives, `allow_paths` reaching the command-text scan, and the discovery
that the hook contains **a third `sync.conf` parser** — outside this repo and
outside its test suite, reading exactly one key (`push_dirs`) and failing closed
without it. `CLAUDE.md` is corrected; the note is not.
**Done when** the note describes the current guard and states the constraint it
imposes: `sync.conf` stays at the project root.

### T-40 · step 0's clone route cannot reproduce the epoch-1 count it commits to
**Model: Sonnet-eligible** — doc + count test. Take the expected count from a fresh clone, not the working tree (a gitignored `doc/FILE_MANIFEST.tsv` inflates it). Escalate if the fix prunes `src/tests/` or touches `track_dirs`/`push_dirs`, or drifts into `CONTENT_GATE_EXEMPT`.
**Found 2026-09-10 while preparing T-26's from-scratch run** — the first command
in the tutorial that prints a number, and it is unreachable by the route the same
step tells you to take.

Step 0 says *"Clone this repository, or copy `src/`, `sync.conf` and `doc/` into
your project root"*, then commits to:

```
Wrote doc/FILE_MANIFEST.tsv: 17 files (analysis 0, src 13, doc 4, results 0), epoch 1, …
```

`list_tracked()` walks `track_dirs` with `recursive = TRUE`
(`sync_check.R:229`), so **measured, not inferred**:

| | at commit `031a138`, where the line was captured | in a clone today |
|---|---|---|
| `src` | 13 files **+ a 14-file `src/tests/`** = 27 | **31** |
| `doc` | **10** | **11** |

So `src 13  doc 4` was produced by a tree with `src/tests/` removed and `doc/`
pruned to four files. It cannot have come from a clone, and step 0 offers no
other route — `devel/rehearsal/` drives *synthetic* trees, which is where those
numbers live. A reader following step 0 literally gets **42 files**, doubts the
run at its first number, and has nothing in the document to reconcile it against.

**Two things make it more than a wrong number.** `src/` is a **push dir**, so the
clone route puts `src/tests/fixtures/identifiers.tsv` and three test files
carrying literal `IRIS-SPC-####` strings into the tracked, pushable set — verified
present 2026-09-10. They do not travel at epoch 1 because they are baselined, but
`src/tests/fixtures/identifiers.tsv` is **not** in `CONTENT_GATE_EXEMPT` (that list
is derived from the three *configured* paths), so the moment it goes ahead of
baseline it is withheld for containing the shapes it exists to test. And the two
hosts must be pruned **identically before epoch 1**, or every later leg reports
the difference as drift.

**Done when** `test_iris_scenario.R` asserts the epoch-1 count the tutorial
commits to is the count the documented setup route actually produces — failing
first against today's document — and step 0 either names the pruning or stops
committing to a file count. The three *gate* numbers are unaffected: they depend
on `analysis/` and `results/`, which the scenario controls, and they matched on
real Bianca in cycle 1.

**Prepared tree, 2026-09-10:** `../t26/` is a clone pruned to exactly
`analysis 0, src 13, doc 4, results 0` = 17. The four `doc/` files are the three
policy files plus `THREAT_MODEL.md`; **which four the original capture used is not
recoverable**, so that is a construction matching the count, not a reconstruction.
The `content_hash` will still differ — the file bytes have moved on since.
**Rationale:** `TASK_bianca_cycle2.md` §0.

### T-32 · port the tool to Python 3.6.8 · DECIDED, not started · DEFERRED
**DEFERRED 2026-11-26 by the operator: the tool is Bianca-only until Arrhenius is
actually in use, and the port happens then.** So everything below about "blocks
five queued tasks" no longer holds; T-01, T-02, T-14, T-18 and T-20 are built in R.
One risk to keep in view: the "never port during a platform move" argument below
still applies. It is kept intact only because Bianca, and so the R oracle, stays
in use in parallel.

**Model: Opus-only** — security-critical port; the four gates are ported last and with the most scrutiny; byte-level oracle.
**Settled by D23 on 2026-09-08. Read D23 before anything else here** — it carries
the evidence, the rejected alternatives, and the price.

**Why it is not simply "next":** it is the largest single piece of work in the
project, and it **blocks five queued tasks from being worth doing**. T-01, T-02,
T-14, T-18 and T-20 are all plumbing reshapes the port would redo or subsume;
building them in R first is doing them twice. **T-20 is additionally wrong as
specified** — renaming `supr_user` to `uppmax_user` names the centre that runs
*Bianca*, which will be wrong on a second platform. The key wants a role-based
name.

**The condition that makes it affordable:** Bianca is not being decommissioned, so
R 3.6.0 stays available there permanently and **the differential oracle never
expires**. That is why the port happens *before* any project moves to Arrhenius
and never during a move — changing language and platform in the same window
destroys the oracle, because a disagreeing hash cannot then be attributed to
either.

**Done when** the Python implementation reproduces the R implementation byte for
byte — identical manifests, verdicts and content hashes over the same trees — and
the assertion count is at parity or the gap is enumerated and justified entry by
entry. The suite's assertions port as *specifications*, not as code — read the
count off `CLAUDE.md`, which is the maintained tripwire, and never off a number
copied into a prose paragraph. Every `888` in this repository was such a copy,
and was wrong: the count was 988 when D23 was written and is stated in full in
`CLAUDE.md`.

**Sequence, and it is not negotiable at the end:** hashing and manifest first
(mechanical, exactly comparable), then the placer, **then the four gates last and
with the most scrutiny**. Capture frozen fixtures from a real Bianca exchange
(T-26) before starting, so the Python side must reproduce known-good bytes from a
real platform rather than merely agree with a copy of itself.

**Floors:** `/usr/bin/python3` 3.6.8, stdlib only, no third-party packages, no
`module load`. Never invoke `python` — it is 2.7.5 on Bianca and absent on Rocky 9.
Test under 3.6.8 *and* a modern interpreter, the same two-version discipline
already used for R 3.6.0 / R 4.6.1. A ~20-line bash shim survives for the placer's
interpreter check, because that is the one component whose interpreter
availability is a correctness question rather than a convenience.

**Still open, and it does not block the decision:** whether Arrhenius provides R
with no `module load`. It determines only whether the port is *also* forced.
Also unverified: every Rocky 9 version number in D23 — a fact-checking pass died
on a session limit. Re-run the one-liners on the real system when it exists.

**LANGUAGE-ENTANGLEMENT RISKS, named because the adversarial pass that would have
found them was designed on 2026-09-08 and never ran** (it died on a session
limit). D23 claims the protocol is "language-independent and carries over
verbatim". That claim is plausible and **unexamined**. These are the specific
places it could be false. Each is cheap to settle and expensive to discover late:

- **Row order feeds the manifest's own content hash.** `c_sort`/`c_order` decide
  the order of rows in `doc/FILE_MANIFEST.tsv`, and the manifest is itself
  content-hashed. R sorts character vectors in the C locale (radix); Python's
  `sorted()` orders by Unicode code point. For the ASCII paths
  `assert_portable_paths` permits these should agree — *should*. If they diverge
  for any permitted byte sequence, the two implementations produce different
  manifest hashes, and **I8 fails silently on every exchange**.
- **Text-mode newline translation on WRITE.** `write_lf()` exists in R for this
  reason. Python's `open()` in text mode with `newline=None` translates `\n` to
  `os.linesep` on write, i.e. CRLF on Windows. Content identity is the sha256 of
  raw bytes, so this corrupts every hash on the local host. Write binary, or pass
  `newline=''`, everywhere.
- **Path separators.** The manifest stores `/`. `pathlib` yields `\` on Windows.
- **Number formatting.** Size and epoch fields are written as text. R's `format()`
  can emit scientific notation (`1e+05`) where Python's `str()` gives `100000`.
  Different bytes, different hash.
- **File mode preservation.** `move.sh` uses `cp -p`; `shutil.copystat` differs,
  particularly on Windows.
- **Regex engine and encoding** — already covered in D23.

**CONSEQUENCE FOR THE DIFFERENTIAL ORACLE, and it is the important one:** it must
compare **the manifest's bytes**, not merely the verdicts. Every risk above
produces identical verdicts and different bytes, so a verdict-only oracle would
pass while the protocol was broken.

### T-33 · sweep the suite for assertions that cannot fail · PREREQUISITE FOR T-32
**Opened 2026-09-08.** On that day `all_bytes()` in `test_postrun.R` was found to
concatenate a bundle into one string; any byte above 0x7F made the string invalid
in the session's locale, `grepl()` then returned FALSE for every needle with only
a warning, and the I5 assertions — *this withheld name must appear NOWHERE in the
bundle* — had been **passing without comparing anything**. It was found by
accident, while adding an unrelated fixture.

**Why this is now a prerequisite rather than housekeeping.** D23 commits to
porting the tool, with the R implementation as the differential oracle and the
suite as the specification. **An oracle is only as strong as its
assertions.** A vacuous assertion does not merely fail to catch a regression — it
transfers a hole into the Python implementation while reporting success.

**Done when** the whole suite has been swept for the classes below and each hit is
either fixed or recorded as knowingly inert, with the count of assertions that
were found unable to fail:

- negatives (`expect(!grepl(...))`) with no positive control nearby;
- `expect()` inside an `if` guard that can be FALSE, so the block silently does
  not run and the suite still reports `0 failed` — grep `if (length(...) == 1L)`;
- assertions on `run_in()`/`system2()` output where the exit STATUS is unchecked,
  so a tool that died prints nothing and the negative passes;
- `grepl()` on content read from a file that may be absent or empty;
- encoding or locale fragility of the same class as the confirmed bug;
- tautologies, and `expect_equal` on two expressions computed the same way from
  the same source.

**Method:** static reading is the right instrument, but a finding is only proven
by **the mutation experiment** — break the production code the assertion claims
to cover, and show the assertion still passes. Record the mutation beside each
finding.

#### Swept 2026-09-10 — class 2, the `if` guard that can be FALSE · DONE

Occasioned by the question "are the assertions growing out of control?" The
answer was **no** — 735 → 992 static call sites while production went 4,939 →
5,925 lines, a density move of 0.149 → 0.167 per line — and near-zero
redundancy: what looks duplicated is parameterisation (26 halt scenarios sharing
one assertion shape, 16 identifier shapes sharing another). Obsolete assertions
*are* removed, but only reactively, when a changed message or signature would
otherwise fail them. Nothing removes one that quietly stopped mattering. Which is
this task.

**Found, and each proved by mutation:**

| where | defect | mutation that proved it |
|---|---|---|
| `test_move_sh.R` 21b | copied from 21 without 21's `expect(length(k21) == 1L, …)` | reworded the `journal "COMMITTED"` line in `move.sh`: **179 passed both ways**, failures 2 → 1. Scenario 21 named itself; 21b's five assertions vanished silently |
| `test_postrun.R` ×3 | `length(CBID)`, `length(OB)`, `length(OB2)` guards with no precondition; `o1` had no status check either | pointed `WHARF_OUT` at a directory the tests do not read: 38/10 with the fix, 37/**7** without — three regressions went unreported |
| `test_config.R` ×4 | `if (!is.null(BASH))` nested inside the `else` of `if (is.null(BASH))` (lines 202–558) — **can never be FALSE**. Two at the top level, two inside `for` bodies | none needed; the condition is dead by construction. Removed, and the reason recorded at the `else` |
| `test_move_sh.R:145` | `chash()` defined, never called | none needed |

**Now enforced.** `src/tests/test_suite_lint.R`: a guard holding assertions must
carry a matching precondition, announce its skip at run time, or be marked
`# GUARD-OK: <reason>`. Fail-closed, so a new guard has to say which it is. Four
environmental or by-design guards were declared rather than changed
(`test_config.R` BASH4, `test_hash_util.R` and `test_sync_check.R` on Windows,
`test_overrides.R` on an empty policy file — which ships empty by design).

**A total-assertion count was considered and rejected.** It cannot be written
honestly: the legitimate count varies with bash (292 assertions), with whether
this R has both sha256 implementations (2 on Windows, 3 on POSIX) and with the OS
(2 more) — four hand-maintained numbers, each going stale in silence exactly when
an assertion is added inside one of those blocks. The syntactic cause is
checkable; the arithmetic is not. The number in `CLAUDE.md` therefore stays a
human tripwire, and is unchanged in kind.

**The lint found two defects in itself while being written**, both recorded as
controls: a `{` block's srcref list carries an entry for the brace, so every
nested guard's line came out one too low — which silently pointed the
`GUARD-OK` adjacency check at the wrong line; and the scan did not descend into
`for`/`while` bodies, which hid two of the four dead `test_config.R` guards.

~~**Still open: the other five classes**~~ — swept 2026-09-10, second pass. See
below.

#### Swept 2026-09-10 (second pass) — classes 1, 3 and 5, plus a gap in class 2

**Method.** A mechanical census over the parse trees found candidates; every
finding below was then proved by a **mutation** — production code broken, the
suite re-run, the assertion watched still passing. Two adversarial readers ran in
parallel against separate file groups; each of their findings was re-proved here
before being accepted, and one over-broad claim of my own was withdrawn on
reading the code (see *the correction* below).

**The instrument that generalised: kill the tool.** Put `quit(save = "no",
status = 1L)` at line 1 of a tool and ask which assertions still pass. On
`src/postrun.R`, of 143 assertion sites: **13 passed, 35 failed, and 95 never
ran** — the 95 because their guards refused to run and *said so*, which is
section 1 of the guard lint working as designed. Of the 13 survivors, eight were
fixture assertions about other tools and one was a `$status == 1L` check
correctly paired with a positive control. **Four could not tell a working tool
from a dead one.**

**The largest finding is not a vacuous assertion but a missing one.** Deleting
`move.sh`'s `..` containment case — line 813, the guard that stops a bundle
writing outside the project root (I13) — leaves `test_move_sh.R` at **202 passed,
0 failed**. Scenario 11b asserts that the run *halted* but never *why*, and the
candidate-manifest corroboration check halts on the same fixture a few lines
later. A safety gate can be removed with the suite fully green. Scenario 11d has
the same shape, and so does `test_postrun.R`'s I13 scenario, whose containment
assertion checks a path neither write site can reach.

Call the shape **the over-determined refusal**: a test asserts that the tool
refused, or that a file is absent, without pinning the reason — so an unrelated
check firing first satisfies it, and the gate under test can be deleted
unnoticed. It is the same defect as the vacuous negative, one level up, and under
D23 it transfers to the Python port as *a gate the tests do not require*.

**Findings, each with the mutation that proved it.**

| where | class | defect | mutation |
|---|---|---|---|
| `test_move_sh.R` 1e | 1 | the SIGPIPE lint — the one CLAUDE.md calls load-bearing — had **no positive control**, and saw only 7 of 15 spellings of its own hazard. Every GNU long option was invisible (`grep\s+-[A-Za-z]*[qm]` needs a SHORT option; `--quiet` offers a second `-`), as were `read`, `mapfile` and `readarray` — one of which, `\| while read … break`, is the literal shape of the 2026-09-02 bug it was written for | drove 15 hazard spellings through the pattern; 8 unseen (7 after the awk clause) |
| `test_move_sh.R` 11b | 1 | halt asserted, reason not | deleted `move.sh:813`: **202 passed, 0 failed** |
| `test_move_sh.R` 11d | 1 | halt asserted, reason not; the manifest is absent from the candidate too, so corroboration halts anyway | same shape as 11b |
| `test_move_sh.R` 19 | 5 | the "third run finds nothing to do" ran `wharf/to_bianca/<BID>/move.sh` — a path **inside the bundle directory the assertion two lines above has just proved is gone**. bash exits 127; move.sh never runs | any edit at all to `move.sh`; status stays 127 |
| `test_move_sh.R` 33 | 5 | one bundle in the wharf, so the path named by `--inbound` and the path discovery would pick are the same directory | `--inbound=*) : ;;` in the parser: identical run, exit 0 |
| `test_iris_scenario.R` 216 | 2 | `if (U$hash_mode(rel) != "text") next` — a guard holding **no** assertions, standing in front of five. Invisible to the guard lint, which counts assertions *inside* an `if` | reclassify `.tsv`/`.txt` as binary: five assertions vanish, count unmoved |
| `test_postrun.R` 290 | 1 | the containment assertion checks `dirname(L5)/escaped.txt` — a path **neither** write site can reach (the archive copy lands at `<L5>/archive/review_incoming/`, the placement two levels up at `dirname(dirname(L5))`) | deleted the I13 loop from `stage_review.R`: only the status assertion fired |
| `test_postrun.R` 579 | 1+3 | `!grepl(A) \|\| !grepl(B)` on `cp1$out`, with no positive match and no status check — passes whenever *either* string is missing, including when nothing was printed. Its own message says the test below proves nothing without it | killed `postrun.R`: still passed |
| `test_postrun.R` 751 | 1 | over-determined absence: `results/probe_selfref.txt` matches none of the fixture allowlist patterns and this host runs the built-in default `gate_mode = allowlist`, so gate 3 default-denies it whatever the content scan concluded. D22 assertion 3 rests on this precondition | switch M2 off: still passes, and assertion 3 degrades to "the policy files travel because nothing matched" |
| `test_postrun.R` 873–906 | 1 | eight `!(path %in% eidx$src_path)` claims and **no** positive membership assertion on `eidx` — an empty or misparsed CONTENTS.tsv satisfies all eight at once | (structural; the frame is read from a file that can be absent) |
| `test_manifest_io.R` 168 | 1 | the needle was one exact historical spelling, `file(path, open = "wt")`. The realistic reintroduction is positional | replaced temp+rename with `con <- file(path, "wb")` while leaving `tempfile(` and `file.rename(` in the body: **both** assertions stayed green and the §6 truncation window was fully reopened |
| `test_manifest_io.R` 77 | 5 | tautology — `read_manifest()` computes exactly this comparison and `stop()`s unless it holds, so any pair it can observe has already been forced equal | deleted the guard: still passed; only the three `expect_error` cases fired |
| `test_sync_check.R` 348 | 5 | tautology — the right-hand side is character-for-character the expression that produced the left (`sync_check.R:247`), and the fixture is all-text, so both sides were `rep("text", 6)` under any rule | `modes <- rep("text", length(files))`: **173 passed, 0 failed** in-file. The full suite caught it only by collateral damage — a CR-byte check tripping on a PNG suddenly hashed as text, in another file, with a message about line endings |
| `test_config.R` 558 | 5 | the bundle is packed from `SP` and placed back into `SP`, so `code/run.R` already held the asserted bytes; move.sh took the "already placed" branch and wrote nothing | payload loop to zero iterations: passed before the fix, fails after |
| `test_hash_util.R` 114, 123 | 1 | absence claims over a value nothing pinned; a `hash_short()` returning `""` for everything satisfied both | (structural; fixed by pinning the value first) |

**The correction.** A first pass at measuring the over-determined-absence class
reported **13** sites, on the assumption that the outbound allowlist governs the
whole tree. It does not: `gate_out()` says so in as many words — *"Gate 3 is
results/-only, and D22 did not change that"* (`postrun.R:400`) — so a `src/`,
`doc/` or `analysis/` path is INCLUDEd by default and its absence *is* caused by
the gate under test. The honest figure is **one**: `results/probe_selfref.txt`.
Recorded because the wrong number was arrived at confidently and by machine.

**A second correction, about method.** One suite run reported six failures in
scenario 19 that were not real: a mutation had been applied to the worktree's
`move.sh` while that run was still executing against it. Mutation experiments now
run only in a worktree no other run is using. The same lesson as the `Copy-Item
-Recurse` episode — a contaminated run reads exactly like a result.

**Now enforced.** `src/tests/test_suite_lint.R` gains two sections, each with its
own positive controls driven through the same code path as the real files:

- **Section 2 — the skip guard.** `if (cond) next` and `if (cond) break` hold no
  assertions themselves and were invisible to section 1, which counts assertions
  *inside* an `if`. A skip guard standing in front of assertions must assert the
  NEGATION of its condition first, announce the skip, or carry `# GUARD-OK:`.
  Eight controls, including one for `break` and one proving that a guard in front
  of no assertions is *not* reported. It found exactly one offender in the suite,
  the site above. It also caught a defect in itself within a minute: R parses a
  bare `next` as a **call**, not a symbol, so the obvious `is.name()` test is
  FALSE for every `next` there is and the first version returned NULL for its own
  control.
- **Section 3 — the absence claim.** An assertion that something is ABSENT must
  be accompanied, in the same file, by (a) a positive match on the same haystack,
  (b) a `$status` assertion on the same captured run, (c) a non-emptiness
  assertion, or (d) an `expect_equal`/`setequal` pinning the haystack — or carry
  `# NEG-OK: <reason>`. Search-function **wrappers are discovered, not listed**:
  any function whose body calls `grepl`/`grepRaw`/… on one of its own formals is
  itself a search function, which is how `has_str()` is recognised without a
  hand-maintained list going stale. Two false positives were fixed in the lint
  rather than in the tests: a `!startsWith(...)` inside a `[` subscript is a
  *filter*, not a claim, and `startsWith()`'s haystack is its first argument.

**Knowingly inert, and now labelled rather than silently green.** Three sites
carry a marker naming what cannot fail and why: `test_move_sh.R`'s W28
containment check (its haystack comes from `normalizePath(mustWork = TRUE)`,
which errors rather than returning empty), and the two tautologies above, whose
messages were rewritten so they no longer claim to test what they cannot.

- **Section 3b — the 2026-09-08 bug, made unrepeatable.** An absence claim may
  not search a `rawToChar()` result at all. The section-3 controls do not close
  this one: a non-emptiness guard passes happily on a string that cannot be
  searched, because the emptiness is not the problem — the locale is. It is a
  flat prohibition with the remedy already in the suite (keep the bytes raw,
  search with `grepRaw`). Note the asymmetry it encodes: a *positive* match on a
  `rawToChar()` value is not flagged, because a locale failure there fails the
  test loudly, and loud is the safe direction.

**Class 4 (locale and encoding) produced no findings.** All fourteen files were
read for it. Every raw-search block guards its own non-emptiness; `rawToChar()`
survives only at `all_text()`, whose call sites all point at a single
tool-authored control file; and no negative is built on a `rawToChar()` haystack.
Section 3b now keeps it that way rather than leaving the class swept-but-open.

**The counts.** 1052 → **1147 assertions**, 0 failed, on R 4.6.1 with bash 4
available; **1124 passed, 0 failed on R 3.6.0**, which is the documented
two-assertion gap, unchanged. Eighteen assertion sites were found unable to fail:
fifteen are fixed, three are labelled inert with the reason and the mutation that
proved it. The count is of SITES, not of assertions -- one of them, the `next`
guard in the iris scenario, stood in front of five.

**Each fix was then run against the mutation it was written for, and watched to
fail.** This is the half of the discipline that is easy to skip once the defect
has been demonstrated, and skipping it is how a plausible-looking fix that changes
nothing gets committed:

| fix | mutation | before | after |
|---|---|---|---|
| `move.sh` 11b reason assertion | delete the `..` containment case | 202 passed, **0 failed** | 209 passed, 1 failed — the new assertion |
| `move.sh` 11d reason assertion | delete the baseline-as-payload check | green | 209 passed, 1 failed |
| scenario 19's third run | make an empty wharf `exit 0` in silence | green (bash exited 127 regardless) | 206 passed, 4 failed |
| scenario 33's `--inbound` discriminator | `--inbound=*) : ;;` in the parser | green | 208 passed, 2 failed |
| `manifest_io` direct-write detector | temp+rename replaced by `file(path, "wb")`, `tempfile(`/`file.rename(` left in the body | green | 79 passed, 1 failed |
| `config` placement assertion | payload loop to zero iterations | green | 98 passed, 2 failed |
| `postrun` M2 precondition | M2 removed from the content scan | green | the precondition fires, among ten |
| section 2's fixtures | `lint_is_skip()` stubbed to FALSE | — | the six fixtures fail; the section's own verdict does not, which is why the fixtures ARE its guard |


#### Round 2, same night — the lint was handed to an adversary, and it leaked

The rule above is enforcement: everyone who writes an assertion in this suite now
has to satisfy it. So it was given to a fresh reader with the brief *"you believe
most test suites are theatre; break this"*, and told to demonstrate rather than
assert. It did, with runnable fixtures. Nine defects, all now fixed and each
paired with a control that fails if the fix is reverted.

| defect | why it mattered |
|---|---|
| **`!=` parity was inverted.** `X == FALSE` and `X != FALSE` were both treated as negation | `grepl(secret, out) != TRUE` — an absence claim — was recorded as a POSITIVE CONTROL, and a false control is worse than none: it licensed every other absence claim on the same haystack in the file |
| **`isFALSE(grepl(...))`** unseen, and likewise counted as a positive | ordinary base R; two lines to write |
| **`expect_equal(grep(x, out), integer(0))`** counted as a positive | the idiomatic "no matches" |
| **`length(hay[grepl(...)]) == 0L`** invisible entirely | the `[` exclusion was right for a filter whose *result* is compared and blind to a filter whose *count* is the claim. This is the shape `test_suite_lint.R`'s own three verdicts are written in |
| **the search wrapper that CONVERTS before searching was undiscoverable** | discovery required the formal to BE the haystack, so `has_str <- function(b, s) grepRaw(s, rawToChar(b))` produced **no row at all**. That is the 2026-09-08 bug pushed one level down into the helper — the most natural place to put it |
| **section 3b was defeated by one variable binding, and the defeated shape was live** | it matched the text `rawToChar(` in the haystack. `all_text <- function(p) rawToChar(all_bytes(p))`, then `rev2 <- all_text(...)`, then an absence claim on `rev2` — reported nothing, twice, in `test_postrun.R` |
| **control (b) accepted `V$status != 0L`** | verbatim the crash case the rule exists for: a non-zero status cannot be told apart from a crash, and a crashed tool prints nothing. Narrowed to `== 0`; measured first — both live (b)-only sites already used `== 0`, so it cost no churn |
| **unreachable and unfailable controls counted**: `TRUE \|\| grepl(...)`, `grepl("", out)`, `expect_equal(x, x)` | the cheapest possible gesture satisfied the rule |
| **the walkers entered only a fixed list of heads** | `local({...})`, `suppressWarnings({...})` and `lapply(x, function(y) {...})` were invisible to sections 1–3, and `local()` is already used in this suite. Four assertions were unexamined |

Two of the fixes broke the lint outright before they worked — a subscript out of
bounds on a two-argument `startsWith`, and the missing-argument idiom that every
other walker in the file already had. Both aborted the whole file, which is at
least loud.

**One reported defect was not fixed, because the report was right about the shape
and wrong about the remedy.** Section 3b was written as a flat prohibition: no
absence claim may search a `rawToChar()` result. Made to work properly it flagged
two live sites — and both already carry a positive match on the same haystack. On
an unsearchable string that positive returns FALSE too and **fails loudly**, which
is the entire difference between the 2026-09-08 bug and a safe use. So the rule
now bars a raw-derived absence claim *unless a positive match sits beside it*, and
only a positive match: non-emptiness does not redeem it (the string is there, it
simply cannot be searched), nor does a status check, nor an equality pin. A rule
that demands churn where there is no defect is a rule that gets switched off.

**What the adversary could not break, which is worth as much.** The
negation-parity walk itself is sound: `all(!grepl(...))`, `!any(...)`,
`sum(grepl(...)) == 0L`, `!isTRUE(...)`, `!(x %in% y)` and a conjunction of two
negatives are all correctly flagged. `if (grepl(secret, out)) expect(FALSE, ...)`
escapes section 3 but section 1 catches it as a swallowing guard. And no section
is satisfied by a lint that returns a constant — that was the first thing tried.

**The limit that cannot be fixed, and is now the review question.** Any syntactic
control can be satisfied by a syntactically-conforming, semantically-empty
assertion, because the lint never sees a value. The obvious tautologies are now
rejected, which raises the price; it does not close the hole. A positive control
also proves only that the haystack is *searchable*, never that its **scope** is
right — `all_bytes()` reading one file instead of the whole bundle keeps the
banner and loses the secret. And a control inside a bash-availability block
licenses a claim that runs everywhere, including on Bianca. Section 3 certifies
that *a control exists*, never that *a control is meaningful*. For a suite that is
about to become the port's specification, that distinction is the whole question,
and it is question 5 of the review packet.


#### Round 3 — the eight files nobody had read, and two holes in invariant 1

The first pass covered six of the fourteen test files. The other eight had been
seen only by a mechanical census, which finds the shapes someone thought to look
for and nothing else. Reading them found seven more sites, and **two of them are
invariant-1 holes rather than tidiness**.

| where | defect | mutation | before | after |
|---|---|---|---|---|
| `test_name_gate.R` | **`CONTENT_GATE_EXEMPT` was pinned by nothing.** `NAME_GATE_EXEMPT`'s length is asserted four lines away; the content-scan list's was not. The D24 tripwire cannot see it either: that loop records a file only when `cg$scanned` is TRUE, and an exempted file is never scanned, so it never enters the set the tripwire reads. Its comment claims to be "the assertion that would have to be deleted to reintroduce an exemption" — it is not | append `"src/config.R"` to the list | **63 passed, 0 failed** | 65 / 1 |
| `test_name_gate.R` | **the exemption's MATCHING RULE was pinned by nothing.** `name_gate()` has the negative test (an exemption for a different path does not suppress); `content_gate()` had none, because every fixture puts policy files at their configured paths, where path-matching and basename-matching are observationally identical | `path %in% exempt` → `basename(path) %in% basename(exempt)` | **63 passed, 0 failed** | 65 / 1 |
| `test_policy_hook.R` | **`doc/allowlist.tsv` appeared only in the PASS direction.** `status == 0` is produced just as readily by "the hook does not judge this path" as by "comments are not rows" | delete `doc/allowlist.tsv` from `POLICY_PATHS` | **12 passed, 0 failed** | 12 / 2 |
| `test_overrides.R` | **an over-determined `expect_error`.** The malformed file errors a second time downstream (`undefined columns selected`), and `expect_error` accepts any error | delete the schema check from `read_overrides()` | **34 passed, 0 failed** | 33 / 2 |
| `test_overrides.R` | the live-file assertion is **vacuous by construction** — the template ships one non-comment line, so `read_overrides()` returns `empty_overrides()` before the header is read, and the assertion compares the constructor with itself | replace the live file's header with nonsense | 34 / 0 | labelled, message corrected |
| `test_roundtrip.R` | a **tautology on copied bytes**: `mhash(L) == mhash(B)` two lines after `file.copy(B→L)` | any | — | labelled; the real convergence check is the independently-derived I8 pair |
| `test_roundtrip.R` | an **observable produced by the fixture**: the sender's wharf is empty because `cross()` unlinked it | any | — | labelled; the receiver's retirement is the one that tests the tool |

**Why the first two matter more than the rest.** The exemption list is the one
place where a file is allowed past the outbound content scan unread, and
`CLAUDE.md` states that nothing may join it without a `DECISIONS.md` entry. Both
mutations would have shipped green: growing the list is the D24 narrowing
reintroduced through the other door, and matching by basename would let any file
called `identifiers.tsv`, anywhere in a tracked tree, out past the scan —
including the tutorial's own answer key, which `name_gate.R:170` says in as many
words must still be judged. The `.githooks/pre-commit` hook already tests that
exact distinction; the gate did not.

**And one more class, found by asking what `expect_error()` actually asserts.**
All 58 sites name the refusal they expect — "a mode outside {text,binary}",
"duplicate paths in the manifest" — but the helper asserted only that *something*
threw. A typo in a setup line throws too, and passed, wearing the label of a
refusal it never reached: the over-determined refusal at the R level. `helpers.R`
now rejects the four error shapes that are unambiguously R saying the TEST is
broken (`object not found`, `could not find function`, `unused argument`, a
missing argument), with five controls driving real errors of each kind through
the real helper. **None of the 58 existing sites was relying on one**, which is
the good news; the guard is for the next one.

Per-site expected messages were considered and rejected for the same reason the
total-assertion count was: 58 hand-maintained patterns, coupled to wording this
project rewords often, and a wrong-but-plausible pattern would be a *new* way to
pass for the wrong reason.


#### Round 4 — the over-determined refusal, hunted deliberately

Rounds 1–3 found that class by accident. This one went looking: a census of every
assertion of the form "the tool exited non-zero" (47 of them), split by whether
any assertion also matches a string in the same run's captured output. Thirty-six
were pinned; the eleven that were not were handed out with the instruction to
prove each by deleting the gate it claims to cover.

**Six came back properly pinned, and that is worth as much as the hits** — a gate
that IS covered is what the port needs to know: the consumer-host baseline
refusal; all fifteen `config.sh` validation fixtures (each refuses with its own
message, no cross-firing); the tombstone-CONFLICT `--force` path; the loose-file
stray; `--purge-backups` without `--apply`; and `stage_review`'s I13 containment.

**Two were over-determined, and both are now fixed and verified.**

| where | the gate | what else halts on the same fixture | mutation | before | after |
|---|---|---|---|---|---|
| `test_postrun.R` c2 | `stage_review.R`'s PRE-WRITE payload-hash verification, whose own comment promises it fires "before anything is written anywhere" | the archive-copy re-hash further down, which halts with *"could not archive a verified copy of …"* — **after** writing into `archive/review_incoming/` | `bad <- integer(0)` | the status assertion PASSED; only the neighbouring "stages nothing" fired | 148 / 2 — the new assertion names the tampering |
| `test_move_sh.R` d19 | *(a fixture precondition)* that the injected SIGKILL actually fired | the placer-identity halt at `move.sh:584`, exit 1, reached before the injected line | disable `--accept-new-placer` | the precondition PASSED; the failure surfaced two lines later as *"fixture: the baseline WAS installed before the kill"* — a lie about what happened | 199 / 11, the new assertion firing first and naming the cause |

The c2 one is the worse of the two: deleting the check leaves the tool **writing
before it refuses**, and the refusal it then issues reads like a disk problem
rather than a tampered payload. Invariant 4 asks for more than a non-zero exit.

The d19 one is not a gate but a *precondition*, and its failure mode is
diagnostic rather than unsafe — which is exactly why it is worth fixing: a
scenario that reports "the baseline WAS installed before the kill" when no kill
occurred sends the next reader somewhere there is nothing to find. Scenario 21
already had the right idiom (`killed_by()`, which accepts both platform encodings
of a signal death); it has been hoisted so scenario 19 can use it too.

**Two findings from that pass were already fixed earlier the same night** — the
`c11d` baseline-as-payload refusal and `c5`'s absence assertion aimed one
directory too shallow — because the pass worked from the pre-sweep commit. Both
independently confirmed what rounds 1–3 had found, which is the closest thing to
a replication this exercise has.


#### Round 5 — the cross-model review, adjudicated

Three independent reviewers answered the packet; all three declined to approve
the rule. The full claim-by-claim adjudication, including what was rejected and
why, is `devel/reviews/2026-09-10_T33_adjudication.md`. **Every claim was run
before it was accepted or rejected.** Two were rejected with a counter-test, one
was accepted only in a sharper form than any reviewer stated, and one fix written
to satisfy an accepted claim was itself proved inert and had to be redone.

**Accepted, implemented, verified.**

| claim | mutation | before | after |
|---|---|---|---|
| **SCOPE**: a positive control proves the haystack is searchable, never that it covers the domain. Their own mutation — truncate `all_bytes()` to the first file — was **refuted**: 17 and 249 bytes against a 500-byte floor, and the positive control fires too. The mechanism holds under a sharper one: **skip exactly one member**, and the remainder stays over the floor | `all_bytes()` drops one member | 149 / 1, and that one failure was an unrelated direct read — **no I5 assertion noticed** | 149 / 4, all three coverage assertions |
| **`all(logical(0))` is TRUE**, so a positive control written with `all()` passes over a haystack with NO ELEMENTS — and the rule was accepting exactly that as control (a). Two live sites, in a block where *every* assertion is a quantifier over the same vector, including `length(unique(fl)) == length(fl)`, which is `0 == 0` | the lint now refuses a positive under `all()` | — | it immediately flagged a third site, now pinned with `length(fl) == 2L` |

`all_bytes()` now returns the member list it actually used, as an attribute, and
each byte-floor guard is paired with a coverage assertion against it.

**A false start, recorded because it is the finding.** The first coverage fix
asserted `length(all_members(dir)) == n_on_disk(dir)` — comparing a *sibling
function* with the disk, which says nothing about what `all_bytes()`
concatenated. The same mutation left it green. That is the **wrong-oracle** class
— a control observing a different object from the one the claim is about —
committed while fixing scope, and caught only because the fix was re-run against
the mutation instead of reasoned about. It is now class 7 of the enumeration, and
it is the class the reviewers named in prose and none of them tested.

**Rejected, with the counter-test — these need the operator's sign-off.**

- **"Remove control (b) entirely."** Rejected as stated. It had already been
  narrowed to `== 0` — a *completed* run — after a measurement the reviewers did
  not have: both live (b)-only sites use `== 0`. Their replacement is control
  (a), which is already available and preferred. And the packet's own evidence
  cuts the other way: killing a tool at line 1 left four absence claims passing,
  **all of which lacked both (a) and (b)**.
- **"Replace textual haystack identity with dataflow analysis."** The finding is
  accepted and was already fixed before the review arrived. The remedy is
  rejected: in base R on a 3.6.0 floor with no packages, an unsound analysis that
  *looks* like dataflow tracking is worse than a rule that states its limit.

**Deferred, and out of a test sweep's authority: machine-readable refusal codes**
(`ERROR[DEST_PATH_ESCAPE]` rather than message substrings). All three reviewers
recommend it and it is the right shape, but it changes production code across
`move.sh` and five R tools, on every refusal path, in a repo whose rule is that a
gate is not touched without a decision entry. **It is the one recommendation from
the review worth taking further, and it belongs with T-32** — the port needs a
refusal protocol anyway, and defining it once for both implementations is cheaper
than retrofitting it to R alone.

### T-34 · the deferred adversarial audit of the 2026-09-08 work
**Model: Opus-only** — adversarial audit. The entry itself allows a cheaper model for the mechanical reading pass only; verification stays Opus.
**Designed 2026-09-08, launched twice, completed zero times** — killed once by the
operator and once by a session limit, at a cost of 263k subagent tokens for no
result. The script survives and does not need rewriting:

```
<session>/workflows/scripts/biancatransfer-session-audit-wf_2cd76f0f-dc4.js
```

Ten dimensions: `gate-bypass`, `exemption-holes`, `test-vacuity`,
`report-honesty`, `i5-leak`, `egress-guard`, `githook-d9`, `docs-coherence`,
`r360-portability`, `tdd-discipline` — plus a design panel for T-30 that is now
obsolete, since option B and the `src/` granularity are settled.

**Re-scope before re-running; do not run it as written.** It was built under
`ultracode`, whose contract is "token cost is not a constraint", and it is the
direct cause of two failed runs. The workflow size guideline is now **small
(under 5 agents)**. Run the dimensions in small batches, on a cheaper model at
lower effort for the mechanical reading, reserving the expensive tier for
adversarial verification only. `test-vacuity` has been promoted out of this task
into **T-33** because it gates T-32; the rest is genuine but lower-priority
review debt.
