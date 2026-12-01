# What this tool assumes, and what it does not protect you from

Read this before using the transfer protocol, and before recommending it to anyone
else. It is short on purpose.

Written 2026-09-02, after four independent cross-model reviews of the design
(the review packets are kept in the originating project, not in this repository). Everything here is a
deliberate decision, not an oversight — but a decision you inherit if you use the
tool, so you should know what you are inheriting.

---

## 1. The sender is trusted but fallible

**The assumption.** Everybody who can write into the wharf is a colleague acting in
good faith. Wharfs are personal: only their owner can write to them. The enemy is a
mistake — a wrong folder at 17:45, a bad merge, a half-finished edit, a script that
wrote more than its author intended.

**What follows from it.** The protocol has no cryptographic authentication. A bundle
is not signed. The receiver verifies that a bundle is *internally consistent* — every
payload file matches the hash its own `PLACEMENT.tsv` claims — but not *who made it*.
Anyone who could write a coherent bundle into your wharf could have it placed.

**What this does NOT protect against.** A compromised sending machine. Malware that
can write into the wharf. A colleague who wants the data out. Someone who deliberately
constructs two files with the same hash. If any of those is in your threat model, this
tool is not sufficient and you need signed bundles, a separately-installed placer, and
an independent release authority. Say so rather than adapting the tool quietly.

**How you would know it stopped being true.** Your wharf becomes project-shared
instead of personal. Someone else gets an account that can write to it. You start using
it for data whose exposure would be a reportable incident rather than an embarrassment.

## 2. The outbound gate SCREENS. It does not prove anything

This is the most important sentence in this document.

The four gates — extension denylist, name gate, content scan, and (only when
`gate_mode = allowlist`) the allowlist — match
**filenames and raw bytes** against configured identifier shapes and small counts.
That catches the mistakes it was built to catch, and it caught several real ones.

It cannot, and never will:

- read the point labels in a `ggplot2` PDF or PNG — there is no text for a byte
  scanner to match
- decode base64, decompress an archive, or canonicalise a PDF's text layer
- notice that a table of quasi-identifiers — clinic, month, rare diagnosis, age —
  singles out one person, when no single column is an identifier
- notice that a reported standard deviation and standard error give away `n = 2`
- OCR an image

None of those requires a bad actor. All of them are what "label the outliers so I can
debug them" looks like on the way out.

**So: a file that travels has been screened, not cleared.** The human who reads
`REVIEW.md` is the release decision. The tool's job is to make that decision better
informed and to stop the obvious cases; it is not the boundary.

If you present this tool to anyone, present it that way. An overstated claim is worse
than no claim, because people stop looking.

## 3. Deletion is deferred, not destructive

When the protocol deletes a file, it copies the bytes into
`archive/transfer_log/<bundle_id>/backup/` first, so a mistaken delete is recoverable.
The path and its hash also persist in the journal and in every archived baseline.

**So a deleted file survives, on the receiving host, for up to
`backup_retention_days` (default 90).** Expired backups are purged automatically at the
start of every `--apply` run, so the promise is kept by ordinary use rather than by
anyone remembering.

**If a file was deleted precisely because it should never have existed** — a spill, an
identifier that reached a tracked directory — 90 days is the wrong answer. Run:

```bash
bash <wharf_bianca>/to_bianca/<bundle_id>/move.sh --root=<project> --purge-backups=now --apply
```

That removes every deletion backup immediately and irreversibly. It does not place
anything; it only purges. **Known gap (T-07):** it needs a bundle in the wharf to point
at, and a completed placement retires its bundle. With no bundle in flight, the
installed `src/move.sh` halts with "no bundle to place" before it reaches the purge.
Until T-07 is fixed, purge while the next bundle is waiting in the wharf.

**What this does NOT reach.** Filesystem snapshots, the site's backups, and any copy
made outside the protocol. Those are the storage provider's, not the tool's. If someone
asks "has this been erased?", the honest answer is "removed from the live tree and from
the protocol's own copies; ask the HPC centre about snapshots and backups."

The design chose this over a versioned object store (git, git-annex, DataLad) because
those retain deleted content in a distributed object graph that is hard to enumerate
and harder to purge from every clone and bundle. That advantage is **enumerability**,
not destruction. The reviewers were right to press on this and the earlier claim was
too strong.

## 4. Inbound content is not gated

Placement into the secure host does not re-run the name gate. The reason is sound: the
receiver is the secure side, so a name arriving there is not a disclosure, and a second
implementation of the same rules in another language could silently drift from the first.

But there is one thing the inbound leg does now check. The bundle **carries its own
`move.sh`**, and that is the program that writes your tracked tree. So whatever
`move.sh` was on the sending host at pack time is what runs on the receiver. Before
running, the placer compares itself against the installed `src/move.sh` and refuses if
they differ, unless you pass `--accept-new-placer`.

That will fire legitimately — it is how a newer tool reaches an older receiver. The
point is that adopting a different placer is a decision somebody makes, not a default.

## 5. Known limits, stated plainly

| | Limit |
|---|---|
| Hashing | **SHA-256 since 2026-09-02**, tagged `sha256:<hex>` so a baseline is self-describing and a foreign algorithm fails closed. MD5 previously pinned the override that authorises a release, which is why this mattered more than "checksum hygiene". |
| Content identity | **Raw bytes since 2026-09-02** — no filter, so `sha256sum -c` and `cmp` agree with the manifest. The two hosts must therefore hold the same bytes, which `* text=auto eol=lf` enforces; `pack_transfer` refuses to ship a text payload containing a CR. Consequence: a line-ending change now IS a content change, and a converting transport is caught rather than forgiven. |
| Bundle identity | `bundle_id` is derived from `PLACEMENT.tsv` alone. Payload bytes are bound through it; `TOMBSTONES.tsv`, `MANIFEST_CANDIDATE.tsv`, `BUNDLE_META.tsv` and `move.sh` are not. |
| Metadata egress | The baseline manifest travels and lists every tracked path. Paths are name-gated, so they clear M1/M2 — but a path like `results/rare_cohort/…` clears every gate and still discloses. **Name your directories as if they will be read by someone outside.** |
| Withheld records | `WITHHELD.tsv` and `REVIEW.md` travel and name the path of every file withheld for a reason other than its name (denylist, content, allowlist). The matched token is deliberately not quoted; the path is. A file whose *path* fails the identifier gate is counted, not named ("Withheld and not named" in `REVIEW.md`); its name is printed only on the Bianca console. |
| Concurrency | One placer per tree, enforced by an atomic `mkdir` lock. A second one is refused, not queued. |
| Permissions | File modes, ownership and extended attributes are not tracked. An executable bit does not survive transport. |
| Mounted wharf | With `wharf_local_mount = yes` (D34) the workstation sees a review bundle the moment `postrun.R --pack` writes it, so **packing is the release**: there is no later moment to read `REVIEW.md` and decide not to download. Read the verdicts in postrun's dry run instead. While mounted, everything else in the wharf is visible on the workstation too, to anything running there, coding agents included. The tools check that the mount is live, not that it is the right wharf. |
