# =============================================================================
# src/tests/test_roundtrip.R — the fake-Bianca harness (spec §18, Plan 2 Task E).
#
# Every other test file exercises ONE component or ONE leg. This one runs the
# whole protocol as an operator would, twice around:
#
#   local packs -> Bianca places -> Bianca verifies -> Bianca postruns
#     -> local stages -> local packs again against the NEW baseline
#
# It exists for the failures that only appear between components, which the
# leg-specific tests are structurally unable to see:
#
#   * I8 -- the two hosts disagreeing about the content_hash of the same tree.
#     Each host's own tests pass in that world; only comparing them fails.
#   * the manifest the receiver INSTALLS not being the candidate the sender BUILT.
#   * I11 -- the sender advancing its baseline before convergence was observed,
#     which looks fine until the exchange after next.
#   * "works once": a protocol that completes one cycle and cannot start a second
#     because something was consumed, left behind, or not reset.
#
# No Bianca and no sensitive data: two fake project roots in tempdir(), the wharf
# crossed by file.copy(), exactly as a human crosses it with sftp.
# =============================================================================

PROJ    <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
RSCRIPT <- file.path(R.home("bin"),
                     if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
TOOLS   <- c("config.R", "config.sh", "hash_util.R", "manifest_io.R", "sync_check.R",
             "name_gate.R", "bundle_util.R", "overrides.R", "pack_transfer.R",
             "postrun.R", "stage_review.R", "move.sh")

U <- new.env(parent = globalenv())
sys.source(file.path(PROJ, "src", "hash_util.R"),   envir = U)
sys.source(file.path(PROJ, "src", "manifest_io.R"), envir = U)

BASH <- find_bash()     # the round trip drives move.sh, which needs bash 4

if (is.null(BASH)) {
  bash_skip_note("the two-host round trip")
} else {

sh <- function(...) {
  a   <- c(...)
  out <- suppressWarnings(system2(a[1], shQuote(a[-1]), stdout = TRUE, stderr = TRUE))
  st  <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}
inR <- function(root, ...) { owd <- getwd(); on.exit(setwd(owd)); setwd(root); sh(RSCRIPT, ...) }
wr  <- function(p, v) { dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
                        writeBin(if (is.raw(v)) v else charToRaw(v), p) }
rd  <- function(p) if (file.exists(p)) readBin(p, "raw", file.info(p)$size) else NULL
host <- function(nm, files) {
  r <- make_fake_tree(file.path(tempdir(), nm), files)
  for (f in TOOLS) file.copy(file.path(PROJ, "src", f), file.path(r, "src", f), overwrite = TRUE)
  # The FIXTURE's shapes, not this project's -- see src/tests/fixtures/identifiers.tsv.
  file.copy(file.path(PROJ, "src", "tests", "fixtures", "identifiers.tsv"),
            file.path(r, "doc", "identifiers.tsv"), overwrite = TRUE)
  file.copy(file.path(PROJ, "src", "tests", "fixtures", "allowlist.tsv"),
            file.path(r, "doc", "allowlist.tsv"), overwrite = TRUE)
  r
}
only <- function(d) { x <- list.dirs(d, recursive = FALSE, full.names = FALSE)
                      if (length(x) == 1L) x else NA_character_ }
# The wharf crossing. A human does this with sftp; the test does it with copy, and
# then DELETES the source, because a real transfer moves a bundle rather than
# leaving a second copy behind to mask a bug about clearing the wharf.
cross <- function(from_bundle, to_wharf) {
  dir.create(to_wharf, recursive = TRUE, showWarnings = FALSE)
  file.copy(from_bundle, to_wharf, recursive = TRUE)
  unlink(from_bundle, recursive = TRUE)
  file.path(to_wharf, basename(from_bundle))
}
epoch <- function(root) U$read_manifest_header(file.path(root, "doc/FILE_MANIFEST.tsv"))$epoch
mhash <- function(root) U$read_manifest_header(file.path(root, "doc/FILE_MANIFEST.tsv"))$content_hash

SEED <- list("analysis/pipeline.R" = "step one\nstep two\n",
             "analysis/helpers.R"  = "helper\n",
             "src/util.R"          = "util\n",
             "doc/readme.md"       = "docs\n",
             "doc/obsolete.md"     = "to be retired\n",
             "results/summary_v1.txt" = "bianca made this\n")

## === setup: Bianca authors the first baseline, local receives it =============
B <- host("rt_bianca", SEED)
L <- host("rt_local",  SEED)
demote_to_consumer(L)                                        # local never owns it
unlink(file.path(L, "results"), recursive = TRUE)            # nor has Bianca's results yet

r <- inR(B, "src/sync_check.R", "write")
expect(r$status == 0L, paste("Bianca bootstraps the baseline -", r$out))
file.copy(file.path(B, "doc/FILE_MANIFEST.tsv"), file.path(L, "doc/FILE_MANIFEST.tsv"))
expect_equal(epoch(L), 1L, "local starts from Bianca's epoch 1")

## === cycle 1, leg 1: local -> Bianca ==========================================
wr(file.path(L, "analysis/pipeline.R"), "step one\nstep two\nstep three\n")   # CHANGED
wr(file.path(L, "analysis/new/model.R"), "brand new\n")                        # NEW, new dir
unlink(file.path(L, "doc/obsolete.md"))                                        # DELETED

p <- inR(L, "src/pack_transfer.R", "--pack")
expect(p$status == 0L, paste("local packs -", p$out))
BID <- only(file.path(L, "wharf/to_bianca"))
expect(!is.na(BID), "exactly one inbound bundle")
expect_equal(epoch(L), 1L,
             "packing does NOT advance the sender's baseline (I11) -- nothing is agreed yet")

# What the sender BUILT, recorded before it leaves, so the receiver's install can
# be compared against it rather than against a re-derivation.
cand <- U$read_manifest(file.path(L, "wharf/to_bianca", BID, "MANIFEST_CANDIDATE.tsv"))

cross(file.path(L, "wharf/to_bianca", BID), file.path(B, "wharf/to_bianca"))
# NEG-OK / knowingly inert. T-33, 2026-09-10: cross() does the unlink itself, and
# the one-directory precondition was asserted before it, so this observes R's
# own file operations rather than anything the tool does. (list.dirs() also
# returns length 0 for an ABSENT directory as well as an empty one -- measured.)
# The counterpart at the end of the inbound leg, where the RECEIVER's wharf is
# asserted empty, is real: move.sh retires the bundle there.
expect(length(list.dirs(file.path(L, "wharf/to_bianca"), recursive = FALSE)) == 0L,
       "the hand-carry moved the bundle rather than copying it -- the receiver's wharf retirement is the assertion that tests the tool")

m <- sh(BASH, file.path(B, "wharf/to_bianca", BID, "move.sh"), paste0("--root=", B), "--apply")
expect(m$status == 0L, paste("Bianca places the bundle -", m$out))

## --- the joins between components ---------------------------------------------
expect_equal(epoch(B), 2L, "Bianca is at epoch 2")
expect_equal(mhash(B), cand$content_hash,
             "the manifest Bianca INSTALLED is the candidate local BUILT, hash for hash")
expect(identical(rd(file.path(B, "analysis/pipeline.R")), charToRaw("step one\nstep two\nstep three\n")),
       "the edit arrived")
expect(identical(rd(file.path(B, "analysis/new/model.R")), charToRaw("brand new\n")),
       "the new file arrived, in its new directory")
expect(!file.exists(file.path(B, "doc/obsolete.md")), "the deletion propagated")
expect(identical(rd(file.path(B, "results/summary_v1.txt")), charToRaw("bianca made this\n")),
       "and Bianca's own results/ was not touched by an inbound push")

v <- inR(B, "src/sync_check.R", "verify")
expect(v$status == 0L, paste("Bianca verifies clean against the baseline it just installed -", v$out))

## --- I8: the two hosts agree about the identity of the same content ----------
# The sharpest cross-host assertion available without a second machine: rebuild
# the manifest body hash from Bianca's tree and from local's, over the subtree
# they are both supposed to hold, and require the same answer. A drift in hashing,
# in mode classification or in sort order all fail here and nowhere else.
push_hash <- function(root) {
  owd <- getwd(); on.exit(setwd(owd)); setwd(root)
  e <- new.env(parent = globalenv())
  sys.source(file.path(PROJ, "src", "hash_util.R"),   envir = e)
  sys.source(file.path(PROJ, "src", "manifest_io.R"), envir = e)
  sys.source(file.path(PROJ, "src", "sync_check.R"),  envir = e)
  rows <- e$snapshot_rows()
  rows <- rows[e$.subtree_of(rows$path) %in% c("analysis", "src", "doc"), , drop = FALSE]
  # doc/ differs legitimately: only Bianca has a manifest_archive, and only after
  # an exchange. It is excluded from the tracked set already; belt and braces.
  e$manifest_body_hash(rows[!startsWith(rows$path, "doc/manifest_archive/"), , drop = FALSE])
}
expect_equal(push_hash(B), push_hash(L),
             "I8: both hosts compute the SAME content_hash for the tree they now share")

## === cycle 1, leg 2: Bianca -> local (review-back) ============================
wr(file.path(B, "results/summary_v2.txt"), "new result from the placed pipeline\n")
wr(file.path(B, "results/notes_private.txt"), "should not leave\n")

# postrun BEFORE write: the diff is against the baseline, so advancing it first
# would absorb the very changes the review bundle is for.
q <- inR(B, "src/postrun.R", "--pack")
expect(q$status == 0L, paste("Bianca packs a review bundle -", q$out))
RID <- only(file.path(B, "wharf/from_bianca"))
expect(!is.na(RID), "exactly one review bundle")
expect_equal(epoch(B), 2L, "postrun does NOT advance the baseline either (I11)")

ridx <- read.table(file.path(B, "wharf/from_bianca", RID, "CONTENTS.tsv"), sep = "\t",
                   header = TRUE, quote = "", comment.char = "", colClasses = "character")
expect("results/summary_v2.txt" %in% ridx$src_path, "the allowlisted result travels back")
expect(!("results/notes_private.txt" %in% ridx$src_path),
       "the one nothing admits does not -- default-deny holds across the full cycle too")

cross(file.path(B, "wharf/from_bianca", RID), file.path(L, "wharf/from_bianca"))
s <- inR(L, "src/stage_review.R", "--apply")
expect(s$status == 0L, paste("local applies the review bundle -", s$out))
expect(identical(rd(file.path(L, "archive/review_incoming", RID, "files/results/summary_v2.txt")),
                 charToRaw("new result from the placed pipeline\n")),
       "the result is archived, so the received bundle stays auditable after placement")
expect(identical(rd(file.path(L, "results/summary_v2.txt")),
                 charToRaw("new result from the placed pipeline\n")),
       "AND placed in the tracked tree -- since D21 the round trip closes without a hand copy")
## === the manifest-exchange leg, closing the cycle =============================
# Until D26 (2026-11-18) this leg was a hand copy of doc/FILE_MANIFEST.tsv, and
# this file asserted that local was still at epoch 1 here. The review bundle
# carries Bianca's baseline, and --apply now installs it -- so these two
# assertions test the TOOL. (The second used to be labelled knowingly inert: it
# compared a file with its own copy.)
expect_equal(epoch(L), 2L, "--apply installed Bianca's baseline: both hosts now at epoch 2 (D26)")
expect_equal(mhash(L), mhash(B),
             "...the same baseline, hash for hash, with no hand copy")

v2 <- inR(L, "src/sync_check.R", "verify")
expect(v2$status == 0L,
       paste("local verifies clean against it. Since D21 results/ here is present but PARTIAL --",
             "it holds what the gate passed, not what it withheld -- so a missing row in a",
             "subtree local does not push is INFO on a consumer, not drift -", v2$out))

## === cycle 2: the protocol has to work more than once =========================
wr(file.path(L, "analysis/pipeline.R"), "step one\nstep two\nstep three\nstep four\n")
p2 <- inR(L, "src/pack_transfer.R", "--pack")
expect(p2$status == 0L, paste("local packs a SECOND bundle against the new baseline -", p2$out))
BID2 <- only(file.path(L, "wharf/to_bianca"))
expect(!is.na(BID2) && BID2 != BID, "with a different bundle_id, since the change set differs")

cross(file.path(L, "wharf/to_bianca", BID2), file.path(B, "wharf/to_bianca"))
m2 <- sh(BASH, file.path(B, "wharf/to_bianca", BID2, "move.sh"), paste0("--root=", B), "--apply")
expect(m2$status == 0L, paste("and Bianca places it -", m2$out))
expect_equal(epoch(B), 3L, "epoch 3: the counter advances once per accepted exchange")
expect(identical(rd(file.path(B, "analysis/pipeline.R")),
                 charToRaw("step one\nstep two\nstep three\nstep four\n")),
       "the second round of edits arrived")
expect(dir.exists(file.path(B, "archive/transfer_log", BID)) &&
       dir.exists(file.path(B, "archive/transfer_log", BID2)),
       "and BOTH transfers are retained in the log, so the history is reconstructible")

v3 <- inR(B, "src/sync_check.R", "verify")
expect(v3$status == 0L, paste("Bianca still verifies clean after two cycles -", v3$out))
expect(length(list.dirs(file.path(B, "wharf/to_bianca"), recursive = FALSE)) == 0L,
       "and the wharf is empty again -- nothing accumulates across cycles")

## --- the archive is the only record that a retired file ever existed ---------
a1 <- file.path(B, "doc/manifest_archive/FILE_MANIFEST_epoch1.tsv")
expect(file.exists(a1), "epoch 1's baseline is archived")
expect("doc/obsolete.md" %in% U$read_manifest(a1)$rows$path,
       "and still lists the file that was later tombstoned -- nothing else on either host does")

## === cycle 3: a file edited on BOTH hosts while a review bundle is in flight ===
# The premise D26 point 1 rests on, driven end to end rather than argued. After
# cycle 2 local is one epoch behind (no review bundle came back, and nobody
# carried the manifest). Bianca now edits two analysis files and makes a result;
# local, meanwhile, edits one of the same two. --apply must install Bianca's
# baseline although one file is DRIFT, and the next push must then NOT clobber
# Bianca's edit: move.sh has to meet it as DRIFT on its side.
expect_equal(epoch(L), 2L, "fixture: local is one epoch behind Bianca after cycle 2")
wr(file.path(B, "analysis/helpers.R"), "helper, edited on bianca\n")
wr(file.path(B, "analysis/pipeline.R"), "step one\nstep two\nstep three\nstep four\nstep five, on bianca\n")
wr(file.path(B, "results/summary_v3.txt"), "third result\n")
wr(file.path(L, "analysis/helpers.R"), "helper, edited locally\n")

q3 <- inR(B, "src/postrun.R", "--pack")
expect(q3$status == 0L, paste("Bianca packs the cycle-3 review bundle -", q3$out))
RID3 <- only(file.path(B, "wharf/from_bianca"))
expect(!is.na(RID3), "exactly one cycle-3 review bundle")
ridx3 <- read.table(file.path(B, "wharf/from_bianca", RID3, "CONTENTS.tsv"), sep = "\t",
                    header = TRUE, quote = "", comment.char = "", colClasses = "character")
expect(all(c("analysis/helpers.R", "analysis/pipeline.R") %in% ridx3$src_path),
       "fixture: both of Bianca's analysis edits travel in the bundle")

cross(file.path(B, "wharf/from_bianca", RID3), file.path(L, "wharf/from_bianca"))
s3 <- inR(L, "src/stage_review.R", "--apply")
expect(s3$status == 0L, paste("local applies it -", s3$out))
expect(identical(rd(file.path(L, "analysis/helpers.R")), charToRaw("helper, edited locally\n")),
       "the file edited on both sides is DRIFT here: local's edit is kept")
expect(grepl("DRIFT +analysis/helpers.R", s3$out), "...and reported as DRIFT")
expect(identical(rd(file.path(L, "analysis/pipeline.R")),
                 charToRaw("step one\nstep two\nstep three\nstep four\nstep five, on bianca\n")),
       paste("D26 point 2: pipeline.R, pushed by local in cycle 2 and changed by Bianca since,",
             "is an UPDATE against Bianca's epoch 3 -- against local's stale epoch 2 it was DRIFT"))
expect_equal(epoch(L), 3L, "D26 point 1: Bianca's baseline is installed although one file is DRIFT")
expect_equal(mhash(L), mhash(B), "...hash for hash")

p4 <- inR(L, "src/pack_transfer.R", "--pack")
expect(p4$status == 0L, paste("local's next push packs against the installed baseline, no A0 refusal -", p4$out))
BID4 <- only(file.path(L, "wharf/to_bianca"))
expect(!is.na(BID4), "exactly one cycle-3 inbound bundle")
cross(file.path(L, "wharf/to_bianca", BID4), file.path(B, "wharf/to_bianca"))
m4 <- sh(BASH, file.path(B, "wharf/to_bianca", BID4, "move.sh"), paste0("--root=", B), "--apply")
expect(grepl("DRIFT", m4$out, fixed = TRUE),
       paste("THE PREMISE: Bianca meets the both-sides edit as DRIFT on its own side -", m4$out))
expect(identical(rd(file.path(B, "analysis/helpers.R")), charToRaw("helper, edited on bianca\n")),
       "...and Bianca's edit is NOT clobbered by local's: neither host lost work")
expect_equal(epoch(B), 3L, "and a placement with DRIFT does not advance Bianca's baseline (invariant 3)")

## === cycle 4: two pushes with nothing coming back between them (D27) =========
# Ordinary in early project work: push code, push again, no results yet. Before
# D27 local was stale at the second push and move.sh refused it on A0 unless the
# manifest had been carried home by hand. Now Bianca packs a baseline-only bundle
# and local installs it. Fresh hosts: cycle 3 deliberately ends with a bundle
# left unplaced on DRIFT.
B4 <- host("rt_bianca4", SEED)
L4 <- host("rt_local4",  SEED)
demote_to_consumer(L4)
unlink(file.path(L4, "results"), recursive = TRUE)
expect(inR(B4, "src/sync_check.R", "write")$status == 0L, "fixture: Bianca's epoch 1")
file.copy(file.path(B4, "doc/FILE_MANIFEST.tsv"), file.path(L4, "doc/FILE_MANIFEST.tsv"))

wr(file.path(L4, "analysis/pipeline.R"), "first push\n")
expect(inR(L4, "src/pack_transfer.R", "--pack")$status == 0L, "fixture: the first push packs")
P41 <- only(file.path(L4, "wharf/to_bianca"))
expect(!is.na(P41), "fixture: one inbound bundle")
cross(file.path(L4, "wharf/to_bianca", P41), file.path(B4, "wharf/to_bianca"))
m41 <- sh(BASH, file.path(B4, "wharf/to_bianca", P41, "move.sh"), paste0("--root=", B4), "--apply")
expect(m41$status == 0L, paste("Bianca places the first push -", m41$out))
expect_equal(epoch(L4), 1L, "fixture: local is one epoch behind, and there are no results to bring it home")

q41 <- inR(B4, "src/postrun.R", "--pack")
expect(q41$status == 0L, paste("with nothing to review, Bianca still packs (D27) -", q41$out))
R41 <- only(file.path(B4, "wharf/from_bianca"))
expect(!is.na(R41), "exactly one baseline-only bundle")
cross(file.path(B4, "wharf/from_bianca", R41), file.path(L4, "wharf/from_bianca"))
s41 <- inR(L4, "src/stage_review.R", "--apply")
expect(s41$status == 0L, paste("local applies it -", s41$out))
expect_equal(epoch(L4), 2L, "local installs Bianca's baseline from it: nothing carried by hand")
expect_equal(mhash(L4), mhash(B4), "...hash for hash")

wr(file.path(L4, "analysis/pipeline.R"), "second push\n")
expect(inR(L4, "src/pack_transfer.R", "--pack")$status == 0L, "the second push packs")
P42 <- only(file.path(L4, "wharf/to_bianca"))
expect(!is.na(P42), "fixture: one inbound bundle")
cross(file.path(L4, "wharf/to_bianca", P42), file.path(B4, "wharf/to_bianca"))
m42 <- sh(BASH, file.path(B4, "wharf/to_bianca", P42, "move.sh"), paste0("--root=", B4), "--apply")
expect(m42$status == 0L,
       paste("THE POINT: the second push is placed, with no A0 STALE BASELINE refusal -", m42$out))
expect_equal(epoch(B4), 3L, "...and Bianca advances to epoch 3")

}  # end: bash available
