# =============================================================================
# src/tests/test_pack_transfer.R — the local packer (spec sec 11).
#
# The packer cannot destroy anything, so the tests are weighted differently from
# the router's: what matters here is that it sends the RIGHT SET and writes down
# the right things about it. The expensive failures are silent ones --
#   * a Bianca-owned results/ row quietly replaced by the local copy
#   * a local results/ edit silently dropped, so it looks pushed when it is not
#   * the baseline advanced at pack time, which turns a receiver HALT into a
#     permanently split baseline (I11)
# -- none of which announce themselves at the time.
# =============================================================================

PROJ <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)

load_packer <- function() {
  setwd(PROJ)
  e <- new.env(parent = globalenv())
  sys.source(file.path(PROJ, "src", "pack_transfer.R"), envir = e)
  e$halt <- function(...) stop(paste0(...), call. = FALSE)
  e
}
quiet <- function(expr) invisible(capture.output(suppressWarnings(expr)))
grab  <- function(expr) capture.output(suppressWarnings(expr))

# expect_halt() lives in helpers.R (shared with test_postrun.R, 2026-11-28 review).

# A fake tree with a baseline already written, cwd inside it.
# src/move.sh is present because the packer refuses to build a bundle without a
# placer to place it -- a stub is enough here, since nothing in this file runs it.
# It is seeded BEFORE sc_write(), so it lands in the baseline and never appears as
# payload; the exact payload sets asserted below are unaffected.
BASE <- list("analysis/a.R" = "aaa", "src/tool.R" = "ttt", "doc/r.md" = "ddd",
             "src/move.sh" = "#!/usr/bin/env bash\nexit 0\n",
             "results/summary.txt" = "sss", "results/export/d.tsv" = "xxx")
stage <- function(nm) {
  e <- load_packer()
  root <- make_fake_tree(file.path(tempdir(), paste0("pk_", nm)), BASE)
  # Without this M1 is UNCONFIGURED, the packer warns instead of halting, and the
  # name-gate assertions below would pass or fail for a reason unrelated to the
  # gate. The fixture's shapes, not the project's -- see fixtures/identifiers.tsv.
  file.copy(file.path(PROJ, "src", "tests", "fixtures", "identifiers.tsv"),
            file.path(root, "doc", "identifiers.tsv"), overwrite = TRUE)
  setwd(root)
  # ...and load them. load_packer() sourced name_gate.R while the cwd was still
  # PROJ, so M1_SHAPES already holds whatever the HOST project configured -- which
  # in a fresh project is nothing. Copying the file into the fake tree afterwards
  # changes no shape that has already been read.
  # pack_transfer.R reaches name_gate.R through source(), whose default local =
  # FALSE means those definitions land in the GLOBAL environment, not in e. So the
  # shapes are replaced there, which is also where .gate_component() looks them up.
  .fx <- .read_identifiers(file.path(root, "doc", "identifiers.tsv"))
  stopifnot(!is.null(.fx), length(.fx) > 0L)
  assign("M1_SHAPES", .fx, envir = globalenv())
  assign(".M1_RAW",   .fx, envir = globalenv())
  invisible(capture.output(sc_write(MANIFEST)))
  list(e = e, root = root)
}
wr <- function(p, s) {
  dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
  writeBin(charToRaw(s), p)
}
on.exit(setwd(PROJ), add = TRUE)

## --- 1. a tree that matches the baseline has nothing to say ------------------
s <- stage("noop")
out <- grab(s$e$pack_transfer())
expect(any(grepl("Nothing to push", out)), "an unchanged tree reports nothing to push")
expect(!dir.exists("wharf"), "and creates no wharf directory")

## --- 2. new / changed / deleted are classified separately --------------------
s <- stage("classify")
wr("analysis/b.R", "brand new")          # NEW
wr("src/tool.R", "edited")               # CHANGED
unlink("doc/r.md")                       # DELETED -> tombstone
cl <- s$e$classify_push()
expect_equal(c_sort(cl$payload$path), c("analysis/b.R", "src/tool.R"),
             "new and changed files become payload")
expect_equal(cl$tombstones$path, "doc/r.md", "a deletion becomes a tombstone")
# The deleted file's hash survives only in the baseline -- that is the whole point
# of a tombstone, and it is what lets the receiver tell "delete this known file"
# from "delete whatever is there now".
want_tomb <- read_manifest(MANIFEST)$rows
want_tomb <- want_tomb$hash[want_tomb$path == "doc/r.md"]
expect_equal(cl$tombstones$hash, want_tomb,
             "the tombstone carries the BASELINE hash of the deleted file")
expect_equal(cl$tombstones$mode, "text", "and its hash mode")

## --- 3. results/ is Bianca-owned: never payload, always reported -------------
s <- stage("results_owned")
wr("results/summary.txt", "locally meddled with")
wr("analysis/a.R", "also edited")
cl <- s$e$classify_push()
expect_equal(cl$payload$path, "analysis/a.R", "a results/ edit is NOT packed")
expect("results/summary.txt" %in% cl$results_drift,
       "but it IS reported -- a dropped local edit must not look pushed")
out <- grab(s$e$pack_transfer())
expect(any(grepl("Bianca-owned and is NOT pushed", out)),
       "and the report says why it is being withheld")

## --- 4. the merged candidate manifest ----------------------------------------
# The single most damaging silent bug available to this component: overwriting
# Bianca's results/ rows with the local mirror, which would hand Bianca a baseline
# asserting local's view of files local does not own.
s <- stage("merged")
wr("analysis/a.R", "changed")
wr("results/summary.txt", "local drift that must NOT reach the candidate")
base_before <- read_manifest(MANIFEST)
base_rows   <- base_before$rows
r <- NULL; quiet(r <- s$e$pack_transfer(pack = TRUE))
cand <- read_manifest(file.path(r$dir, "MANIFEST_CANDIDATE.tsv"))

expect_equal(cand$epoch, base_before$epoch + 1L, "the candidate manifest is epoch+1")
expect_equal(nrow(cand$rows), nrow(base_rows), "row count is unchanged by a pure edit")
got  <- cand$rows$hash[cand$rows$path == "results/summary.txt"]
want <- base_rows$hash[base_rows$path == "results/summary.txt"]
expect_equal(got, want, "Bianca-owned results/ rows are PRESERVED from the baseline")
expect(got != content_hash("results/summary.txt", "text"),
       "and specifically are NOT the locally-drifted content")
expect_equal(cand$rows$hash[cand$rows$path == "analysis/a.R"],
             unname(content_hash("analysis/a.R", "text")),
             "while locally-authored rows ARE updated")

## --- 5. packing does not advance the local baseline (I11) --------------------
base_after <- read_manifest(MANIFEST)
expect_equal(base_after$epoch, base_before$epoch,
             "the LOCAL baseline epoch is unchanged by packing")
expect_equal(base_after$content_hash, base_before$content_hash,
             "packing is not agreement -- the baseline advances only on observed convergence")
expect(cand$epoch > base_after$epoch,
       "so the bundle's candidate is AHEAD of the sender's own baseline, by design")

## --- 6. bundle contents and identity -----------------------------------------
expect(file.exists(file.path(r$dir, "PLACEMENT.tsv")),   "PLACEMENT.tsv is written")
expect(file.exists(file.path(r$dir, "TOMBSTONES.tsv")),  "TOMBSTONES.tsv is written (even when empty)")
expect(file.exists(file.path(r$dir, "BUNDLE_META.tsv")), "BUNDLE_META.tsv is written")
pl <- read.delim(file.path(r$dir, "PLACEMENT.tsv"), sep = "\t", colClasses = "character")
expect_equal(names(pl), c("flat_name", "dest_path", "hash", "mode"), "PLACEMENT has the spec's columns")
expect_equal(pl$dest_path, "analysis/a.R", "PLACEMENT names the real destination")
expect(file.exists(file.path(r$dir, pl$flat_name)), "the flat payload copy exists")
expect_equal(content_hash(file.path(r$dir, pl$flat_name), pl$mode), pl$hash,
             "and its content matches the hash PLACEMENT records")

meta <- read.delim(file.path(r$dir, "BUNDLE_META.tsv"), sep = "\t", colClasses = "character")
mv <- setNames(meta$value, meta$key)
expect_equal(mv[["base_epoch"]], as.character(base_before$epoch),
             "BUNDLE_META carries the sender's baseline epoch (A0's input)")
expect_equal(mv[["base_content_hash"]], base_before$content_hash,
             "and the sender's baseline content_hash -- what A0 compares against")
expect_equal(mv[["candidate_epoch"]], as.character(cand$epoch), "and the candidate epoch")

## --- 7. bundle_id is the hash of PLACEMENT.tsv, and is stable ----------------
# Clock-free and content-derived, so a resume after a crash finds the same id.
body <- readBin(file.path(r$dir, "PLACEMENT.tsv"), "raw",
                file.info(file.path(r$dir, "PLACEMENT.tsv"))$size)
expect_equal(basename(r$dir), substr(hash_hex(hash_of_raw(body)), 1L, 12L),
             "bundle_id IS the hash of PLACEMENT.tsv, not a timestamp")

s2 <- stage("stable")
wr("analysis/a.R", "changed")
wr("results/summary.txt", "local drift that must NOT reach the candidate")
r2 <- NULL; quiet(r2 <- s2$e$pack_transfer(pack = FALSE))
expect_equal(r2$bundle_id, basename(r$dir),
             "the same change set yields the same bundle_id in a fresh tree")

## --- 8. dry run writes nothing ------------------------------------------------
s <- stage("dryrun")
wr("analysis/a.R", "changed")
quiet(s$e$pack_transfer(pack = FALSE))
expect(!dir.exists("wharf"), "a dry run creates no wharf directory at all")

## --- 9. one bundle in flight at a time (spec sec 4) --------------------------
s <- stage("oneflight")
wr("analysis/a.R", "first change")
quiet(s$e$pack_transfer(pack = TRUE))
wr("analysis/a.R", "second, different change")
expect_halt(s$e$pack_transfer(pack = TRUE), "unprocessed bundle",
            "a second bundle is refused while one is still in the wharf")

## --- 10. re-packing an identical change set is refused, not duplicated -------
s <- stage("samebundle")
wr("analysis/a.R", "changed")
quiet(s$e$pack_transfer(pack = TRUE))
expect_halt(s$e$pack_transfer(pack = TRUE), "already exists",
            "re-packing the same change set is refused by bundle_id")

## --- 11. the denylist stops a model artefact being shipped as source ---------
s <- stage("deny")
wr("src/fit.rds", "a model, mislaid")
expect_halt(s$e$pack_transfer(pack = TRUE), "denylisted",
            "a .rds in the push scope halts the packer")
expect(!dir.exists("wharf"), "and nothing is written")

## --- 12. the name gate covers payload AND tombstone AND manifest rows --------
s <- stage("namegate_payload")
wr("doc/PCA_outlier_SUBJ0423.png", "fig")
expect_halt(s$e$pack_transfer(pack = TRUE), "name gate",
            "an identifier-bearing PAYLOAD name halts the packer")

s <- stage("namegate_tomb")
# A tombstone needs the path to be IN the baseline and absent on disk. It used to
# be seeded by writing the file, baselining it, then deleting it -- but sc_write
# now REFUSES to record a name-gate-failing path (the write-side gate, added
# 2026-09-04), so that route is closed on purpose.
#
# The row therefore goes in by hand, which is not a workaround but the case this
# test is actually about: a LEGACY baseline, authored before that gate existed,
# whose disclosive name the packer must still refuse to ship. That is the one
# situation the write-side gate cannot retroactively clean up, and the packer is
# the last thing standing between it and a bundle. Same technique
# test_sync_check.R uses for a denylisted row recorded in a manifest.
m   <- read_manifest(MANIFEST)
rws <- rbind(m$rows, data.frame(path = "doc/within_DR_V2_n3_lm.txt", mode = "text",
                                hash = fake_hash("d"), size = 1L,
                                stringsAsFactors = FALSE))
write_manifest(MANIFEST, rws[c_order(rws$path), , drop = FALSE], prev_epoch = m$epoch)
expect_halt(s$e$pack_transfer(pack = TRUE), "name gate",
            "a disclosive TOMBSTONE path halts too -- a deletion still lists the name")

## --- 12b. ...but an override-released name in the baseline does NOT halt -----
# `merged` carries the baseline's rows for every NON-PUSH subtree -- results/
# above all -- and this assertion used to pass no exempt at all. So a name that
# sync_check.R's write gate had accepted under a reviewed override, and that the
# outbound leg had released, still stopped the INBOUND leg dead: on the
# workstation, naming a path whose file is not even present there. One file, and
# both directions refused.
s <- stage("namegate_base_ovr")
wr("results/SUBJ0423_qc.png", "fig")
ovh <- content_hash("results/SUBJ0423_qc.png", "binary")
wr("doc/sensitivity_overrides.tsv",
   paste0("path\thash\trule\treviewed_by\treviewed_on\trationale\n",
          "results/SUBJ0423_qc.png\t", ovh, "\tM1:subject_code\tA Reviewer\t2026-09-05\t",
          "probe: an assay code that happens to match the subject shape\n"))
invisible(capture.output(sc_write(MANIFEST)))
wr("analysis/b.R", "a local edit to push")
r12 <- try(quiet(s$e$pack_transfer(pack = TRUE)), silent = TRUE)
expect(!inherits(r12, "try-error"),
       paste("an override-released baseline name does not halt the packer -",
             if (inherits(r12, "try-error")) conditionMessage(attr(r12, "condition")) else ""))

## --- 13. flat names are unique even when path encoding collides --------------
s <- stage("collide")
wr("doc/a__b.md", "one")
wr("doc/a/b.md",  "two")
cl <- s$e$classify_push()
fl <- flat_names(cl$payload$path, cl$payload$hash)   # src/bundle_util.R, shared with postrun
# The COUNT first. Every assertion in this block is a quantifier over `fl`, and
# R makes `all(logical(0))` TRUE and `!any(logical(0))` TRUE -- so a
# flat_names() that returned nothing at all would satisfy the lot of them,
# including `length(unique(fl)) == length(fl)`, which is 0 == 0. Raised by the
# 2026-09-10 cross-model review; this is the assertion that makes the rest mean
# something.
expect_equal(length(fl), 2L,
             "fixture: the two colliding paths produce two flat names -- every assertion below is a quantifier over this vector, and all of them hold vacuously if it is empty")
expect_equal(length(unique(fl)), length(fl),
             "a__b.md and a/b.md get distinct flat names (both encode to doc__a__b.md)")
expect(all(grepl("^doc__a__b", fl)), "and both still carry the readable encoded stem")

# The disambiguating suffix is EIGHT HEX DIGITS of the content hash. It used to be
# substr(<tagged hash>, 1, 8), which is the seven characters "sha256:" plus ONE hex
# digit -- so it disambiguated on 1/16 rather than 1/16^8, and put a COLON into a
# filename, which is illegal on Windows and on the wharf listing that shows it.
# Both hosts write these names; a participant on Windows meets the colon first.
expect(all(grepl("__h[0-9a-f]{8}$", fl)),
       "the collision suffix is 8 HEX digits of the hash, not a truncated tag")
expect(!any(grepl(":", fl, fixed = TRUE)),
       "and carries no ':' -- illegal in a Windows filename, and these names are written to disk")
expect_equal(length(unique(substr(fl, nchar(fl) - 7L, nchar(fl)))), 2L,
             "the two suffixes actually differ, which is what makes the name unique")

## --- no text payload may carry a CR ----------------------------------------
# Until 2026-09-02 a CR in a text payload was harmless: identity was md5 of the
# CR-stripped bytes, so the file arrived "the same" whatever the transport did to
# its line endings. Identity is raw bytes now, so a CR means the file that arrives
# is not the file that was hashed -- the receiver refuses the bundle as a corrupt
# payload, AFTER the carry has been spent. The sender is the only cheap place to
# catch it, and a gate with no test is a gate that can stop firing unnoticed.
s <- stage("crlf_payload")
wr("analysis/b.R", "line one\r\nline two\r\n")
expect_halt(s$e$pack_transfer(pack = TRUE), "contain CR bytes",
            "the packer refuses to ship a text payload with CRLF endings")
expect(!dir.exists("wharf/to_bianca"), "and writes no bundle when it does")

# ...and the refusal has to be ACTIONABLE WITHOUT GIT. Until 2026-09-07 both CR
# messages named only `git add --renormalize`, which is useless in a
# copy-installed tree -- and install.sh will make those the normal case, so the
# advice would have been wrong for most operators rather than a corner. Rehearsal
# finding 3. The remedy is asserted by a distinctive fragment of the command
# itself, because a message that merely mentions the problem is what was already
# there.
expect_halt(s$e$pack_transfer(pack = TRUE), "readBin",
            "and names a remedy that needs no git, for a tree installed by copy")

# The same bytes with LF endings pack normally -- the guard is about the CR, not
# about the file.
s <- stage("lf_payload")
wr("analysis/b.R", "line one\nline two\n")
r_lf <- s$e$pack_transfer(pack = TRUE)
expect(dir.exists(file.path("wharf/to_bianca", basename(r_lf$dir))),
       "and the LF version of the same file packs without complaint")

# A binary payload containing 0x0D is untouched by the rule: those bytes are
# content, and a .png full of them is not a line-ending problem.
s <- stage("cr_binary")
wr2 <- function(p, raw) { dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
                          writeBin(raw, p) }
wr2("doc/img.png", as.raw(c(0x89, 0x50, 0x0d, 0x0a, 0x0d, 0xff)))
r_bin <- s$e$pack_transfer(pack = TRUE)
expect(dir.exists(file.path("wharf/to_bianca", basename(r_bin$dir))),
       "a binary payload full of 0x0D packs fine -- the rule is about text files")

## --- the placer must be shippable, not merely present ----------------------
# A CRLF move.sh is inert on Linux: bash takes the trailing 0x0D as part of every
# token. It is caught by the payload rule above only if it is a payload; the placer
# travels as a control file, so it needs its own byte check and its own test.
s <- stage("crlf_placer")
wr("src/move.sh", "#!/usr/bin/env bash\r\nexit 0\r\n")
wr("analysis/b.R", "something to send")
expect_halt(s$e$pack_transfer(pack = TRUE), "CR bytes",
            "the packer refuses to ship a CRLF placer")
expect(!dir.exists("wharf/to_bianca"), "and writes no bundle when it does")
expect_halt(s$e$pack_transfer(pack = TRUE), "readBin",
            "and the placer's own message is git-free too, not just the payload one")

s <- stage("no_placer")
unlink("src/move.sh")
wr("analysis/b.R", "something to send")
expect_halt(s$e$pack_transfer(pack = TRUE), "placer .* is missing",
            "and refuses to build a bundle with no placer at all")

## --- 14. payload copies are verified in the wharf ----------------------------
# A bundle corrupt on arrival is indistinguishable from tampering, and move.sh
# would only find out after the operator has spent the transfer.
s <- stage("verify")
wr("analysis/a.R", "changed")
s$e$file.copy <- function(from, to, ...) { writeBin(charToRaw("CORRUPT"), to); TRUE }
expect_halt(s$e$pack_transfer(pack = TRUE), "copy/verify failed",
            "a payload that does not match its recorded hash halts the pack")
expect_equal(length(list.dirs("wharf/to_bianca", recursive = FALSE)), 0L,
             "and the half-built bundle is removed, not left to be sent")

## --- 15. a tree with NO GIT AT ALL reads "unknown", not "committed" ----------
# The provenance column's own comment says it exists to warn that "git has
# stopped being the safety net for exactly the bytes being moved". A root with
# no repository is the strongest possible case of that -- and it was the one
# input that read clean.
#
# Measured, not reasoned about: outside a repository `git status --porcelain`
# exits 128 with EMPTY stdout, so system2(stdout = TRUE) returns character(0)
# carrying attr(, "status") == 128 -- which is not NULL. The old guard
# `git_ok <- !is.null(gst)` read that as success, `dirty` came back empty, and
# every row printed "committed", byte-identical to a clean checkout. The
# "unknown" branch existed but was reachable only when system2 *errored* (git
# absent from PATH), never when git *failed*.
#
# This is not an edge case for long: install.sh (HANDOVER item 2) makes
# copy-installed, non-git project roots the normal way to get this tool, so
# "committed" would become the default lie rather than a rare one.
s <- stage("nogit")
wr("analysis/b.R", "brand new")

# PRECONDITION, ASSERTED RATHER THAN ASSUMED. Every assertion below measures
# nothing if the fixture happens to sit inside a repository -- git would answer
# normally and the rows would read "committed" for a legitimate reason. tempdir()
# is not under a checkout here, but a test that starts passing vacuously when
# that changes is worse than no test at all.
.gs <- tryCatch(suppressWarnings(system2("git", c("status", "--porcelain", "--"),
                                         stdout = TRUE, stderr = FALSE, timeout = 10)),
                error = function(e) NULL, warning = function(w) NULL)
.gs_st <- attr(.gs, "status")
expect(!is.null(.gs) && !is.null(.gs_st) && .gs_st != 0L,
       "PRECONDITION: the fixture tree is outside any git repository, and git said so")

out <- grab(s$e$pack_transfer())
.row <- grep("analysis/b\\.R", out, value = TRUE)
expect_equal(length(.row), 1L, "the new file appears once in the payload listing")
expect(grepl("unknown", .row, fixed = TRUE),
       "a payload row in a tree with no git reads \"unknown\"")
expect(!grepl("committed", .row, fixed = TRUE),
       "and does NOT read \"committed\" -- the defect this pins")
# The NOTE has to say what actually happened. "git did not answer within 10s" is
# the timeout wording, and it is a false account of a git that answered at once
# with a clear refusal; an operator who reads it goes looking for a stalled
# process instead of a missing .git.
expect(any(grepl("exit 128", out, fixed = TRUE)),
       "the NOTE names git's actual exit status")
expect(!any(grepl("did not answer", out, fixed = TRUE)),
       "and does not claim a timeout when git answered immediately")

setwd(PROJ)

## --- 16. a payload file in a WHOLLY-UNTRACKED directory reads UNCOMMITTED ----
# The sibling of scenario 15, found the same way it was: by running the arc on a
# real host rather than by reading the code. 15 pinned the no-repository case;
# this one fires INSIDE a healthy repository, where git answers normally and
# exits 0, so every guard 15 added is satisfied and the column still lies.
#
# git COLLAPSES a wholly-untracked directory to one entry. A project's first
# push has analysis/ absent from HEAD -- git stores no empty directory -- so
# `git status --porcelain` prints one `?? analysis/` and never names the files
# inside it. `pay$path %in% dirty` missed all of them and they read "committed".
#
# Measured on 2026-09-21 in the t26 rehearsal tree, both spellings side by side:
#   default: `?? analysis/`
#   -uall:   `?? analysis/00_make_specimens.R`, `?? analysis/01_plsda_mixomics.R`
#
# It is the exact inversion of the column's purpose -- its own comment says the
# flag exists because after a push the bytes "exist on two hosts and in no
# history", and an untracked file is the MOST in-no-history a payload can be.
# It is also not rare: it is step 3 of the tutorial and the first push of every
# new project, so it was the reading a first-time operator was most likely to
# meet. The tutorial's own committed block carries the wrong word because of it.
s <- stage("gitcollapse")
wr("analysis/b.R", "brand new")

# `git init` with NO commit: every directory in the fixture is untracked, which
# is precisely the state that makes git collapse them. No commit is made on
# purpose -- `git commit` needs user.name/user.email, and a test that fails on an
# unconfigured git identity would be testing the environment, not the packer.
.gi <- tryCatch(suppressWarnings(system2("git", c("init", "--quiet"),
                                         stdout = TRUE, stderr = FALSE, timeout = 10)),
                error = function(e) NULL, warning = function(w) NULL)
.gi_st <- attr(.gi, "status")
.repo_ok <- !is.null(.gi) && (is.null(.gi_st) || .gi_st == 0L)

if (!.repo_ok) {
  # GUARD-OK: environmental -- git is absent or would not initialise a repository
  # here, and this scenario needs a WORKING one (15 covers the absent case).
  cat("  !! SKIPPED -- scenario 16 (untracked-directory collapse) needs a working\n",
      "     `git init`; 4 assertions did not run.\n", sep = "")
} else {
  # PRECONDITION 1, ASSERTED: the fixture really is a repository now. Without
  # this the rows below could read "unknown" -- scenario 15's answer -- and the
  # UNCOMMITTED assertion would be measuring the wrong branch entirely.
  .gs <- tryCatch(suppressWarnings(system2("git", c("status", "--porcelain", "--"),
                                           stdout = TRUE, stderr = FALSE, timeout = 10)),
                  error = function(e) NULL, warning = function(w) NULL)
  .gs_st <- attr(.gs, "status")
  expect(!is.null(.gs) && (is.null(.gs_st) || .gs_st == 0L),
         "PRECONDITION: the fixture IS a git repository and git exits 0 -- so this pins the in-repository branch, not scenario 15's no-repository one")

  # PRECONDITION 2, ASSERTED: the collapse this scenario exists for is actually
  # happening in THIS git. It is the mechanism, not a detail -- a git that stopped
  # collapsing would leave the assertions below correct but no longer load-bearing,
  # and the fixture would quietly stop reproducing the defect it was built for.
  # The positive control is deliberately grepl on .gs, the same haystack and the
  # same instrument as the absence claim below it -- an `==` control would satisfy
  # a reader and not the section-3 lint, which is right to want them matched.
  expect(any(grepl("^\\?\\? analysis/$", .gs)),
         "PRECONDITION: git collapses the untracked directory to `?? analysis/`")
  expect(!any(grepl("^\\?\\? analysis/b\\.R$", .gs)),
         "PRECONDITION: and so does NOT name analysis/b.R -- the collapse is real")

  out <- grab(s$e$pack_transfer())
  .row <- grep("analysis/b\\.R", out, value = TRUE)
  expect_equal(length(.row), 1L, "the new file appears once in the payload listing")
  expect(grepl("UNCOMMITTED", .row, fixed = TRUE),
         "a payload file inside a wholly-untracked directory reads UNCOMMITTED")
  expect(!grepl("committed ", .row, fixed = TRUE),
         "and does NOT read \"committed\" -- the defect this pins")
}

## --- 17. the placer is hashed once for the placer, per run (T-12) -----------
# BUNDLE_META's move_sh_hash and the copy check used to each hash the placer
# again, on top of the tracked-set snapshot hash. The copy check keeps its own
# hash -- that is what proves the placer arrived intact -- and the source hash
# is computed once and shared. Under this harness s$e$MOVE_SH is the fixture's
# tracked stub, so the snapshot hashes it too: the pinned count of 2 is
# (1 snapshot + 1 shared), not 1.
s <- stage("hashonce")
wr("analysis/a.R", "changed")
orig_ch <- get("content_hash", envir = globalenv())
clog <- new.env(parent = emptyenv()); clog$paths <- character(0)
assign("content_hash", function(path, ...) {
  clog$paths <- c(clog$paths, path)
  orig_ch(path, ...)
}, envir = globalenv())
r <- NULL
rr <- try(quiet(r <- s$e$pack_transfer(pack = TRUE)), silent = TRUE)
assign("content_hash", orig_ch, envir = globalenv())   # restored before asserting
expect(!inherits(rr, "try-error"),
       paste("fixture: the pack succeeds under the counting wrapper -",
             if (inherits(rr, "try-error")) conditionMessage(attr(rr, "condition")) else ""))
if (!inherits(rr, "try-error")) {
  expect_equal(sum(clog$paths == s$e$MOVE_SH), 2L,
               "the placer path is hashed exactly twice in one --pack run: once by the tracked-set snapshot (every tracked file is hashed once; T-12 does not touch that) and once for the placer, a value shared between BUNDLE_META's move_sh_hash and the copy check (T-12 removed the second of those)")
  # T-50: the bundle is built under a hidden .partial- name and renamed last, so
  # the copy check hashes the copy at its pre-rename path. Either spelling counts;
  # the claim is still "once".
  .copy_paths <- c(file.path(r$dir, "move.sh"),
                   file.path(dirname(r$dir), paste0(s$e$PARTIAL_PREFIX, basename(r$dir)), "move.sh"))
  expect_equal(sum(clog$paths %in% .copy_paths), 1L,
               "the bundle's copy of move.sh is hashed once -- the check that the placer arrived intact")
}
# ...and the copy check is still a check: corrupt only the placer's copy.
s <- stage("verify_placer")
wr("analysis/a.R", "changed")
fc0 <- base::file.copy
s$e$file.copy <- function(from, to, ...) {
  if (identical(basename(from), "move.sh")) { writeBin(charToRaw("CORRUPT"), to); TRUE }
  else fc0(from, to, ...)
}
expect_halt(s$e$pack_transfer(pack = TRUE), "could not copy a verified",
            "a corrupted placer copy halts the pack -- the bundle's move.sh is still verified")
expect_equal(length(list.dirs("wharf/to_bianca", recursive = FALSE)), 0L,
             "and the half-built bundle is removed, not left to be sent")

## --- 18. T-02: a broken sync.conf hash read fails the pack, with no half-built bundle
# The hash is recorded before the bundle dir exists (spec 5.6): a hashing failure
# must leave nothing behind that would block the next pack. The injection lands in
# e, the env pack_transfer() closes over -- the same pattern as the file.copy
# corruption above.
s <- stage("rf3")
wr("analysis/a.R", "changed")
s$e$config_file_hash <- function(...) stop("injected: the config hash read broke")
expect_halt(s$e$pack_transfer(pack = TRUE), "injected",
            "a broken config hash read fails the pack")
expect(!dir.exists(file.path(s$root, "wharf", "to_bianca")),
       "and it leaves no bundle directory behind to block the next pack")

## --- 19. T-02: a sender without sync.conf records absent (subprocess) --------
# This case cannot run in-process: load_packer() does setwd(PROJ) when it sources
# the packer (test_pack_transfer.R:17), and the repo's own sync.conf exists, so
# an in-process run of the repo's packer would record the repo's hash. The
# subprocess runs the packer's real CLI from a fake tree that has no sync.conf
# at all -- the state being asserted.
RSCRIPT <- file.path(R.home("bin"),
                     if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
.rcli <- function(root, script, ...) {
  owd <- getwd(); on.exit(setwd(owd))
  setwd(root)
  out <- suppressWarnings(system2(RSCRIPT,
                                  shQuote(c(file.path(PROJ, "src", script), ...)),
                                  stdout = TRUE, stderr = TRUE))
  st <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}
# make_fake_tree (not a hand loop): it also plants the fixture's sensitive tree,
# and sc_write refuses to run on a host that does not hold one.
nt <- make_fake_tree(file.path(tempdir(), "pk_nocfg"), BASE)
file.copy(file.path(PROJ, "src", "tests", "fixtures", "identifiers.tsv"),
          file.path(nt, "doc", "identifiers.tsv"), overwrite = TRUE)
expect(!file.exists(file.path(nt, "sync.conf")), "fixture: the fake tree has no sync.conf")
nb0 <- .rcli(nt, "sync_check.R", "write")
expect(nb0$status == 0L, paste("fixture: the tree writes its baseline -", nb0$out))
# writeBin, not writeLines: on Windows a text connection writes CRLF, and the
# packer refuses a CR-bearing payload (this file's CRLF sections exist for it).
writeBin(charToRaw("the drift case\n"), file.path(nt, "analysis/b.R"))   # a change to pack
pk <- .rcli(nt, "pack_transfer.R", "--pack")
expect(pk$status == 0L, paste("the pack runs in the sync.conf-less tree -", pk$out))
nb <- list.dirs(file.path(nt, "wharf/to_bianca"), recursive = FALSE, full.names = TRUE)
expect(length(nb) == 1L, "one bundle was written")
nb <- nb[1]
expect(any(grepl("sync_conf_hash\tabsent",
                 readLines(file.path(nb, "BUNDLE_META.tsv"), warn = FALSE), fixed = TRUE)),
       "and the META records the sender's absent sync.conf")
expect(file.exists(file.path(nb, "move.sh")), "the bundle still carries its placer")

## --- 20. T-02: the pack prints the receiving commands with wharf_bianca --------
# Subprocess, like 19: load_packer() does setwd(PROJ), and the repo's own
# sync.conf would make the assertion pass for the wrong reason. Two states: the
# key still at its built-in default, and set to the UPPMAX template that {name}
# expansion exists for.
pk1 <- make_fake_tree(file.path(tempdir(), "pk_wharf_def"), BASE)
file.copy(file.path(PROJ, "src", "tests", "fixtures", "identifiers.tsv"),
          file.path(pk1, "doc", "identifiers.tsv"), overwrite = TRUE)
pb1 <- .rcli(pk1, "sync_check.R", "write")
expect(pb1$status == 0L, paste("fixture: the tree writes its baseline -", pb1$out))
writeBin(charToRaw("the wharf case\n"), file.path(pk1, "analysis/c.R"))   # a change to pack
pd <- .rcli(pk1, "pack_transfer.R", "--pack")
expect(pd$status == 0L, paste("the pack runs in the default-wharf tree -", pd$out))
expect(any(grepl("bash <its wharf>/to_bianca/", pd$out, fixed = TRUE)),
       "an unconfigured wharf_bianca keeps the placeholder in the receiving commands")
expect(any(grepl("still the default", pd$out, fixed = TRUE)),
       "...and says it is still the default, so the operator sets it before carrying")
expect(!any(grepl("per host", pd$out, fixed = TRUE)),
       "and the per-host sync.conf line is gone")

pk2 <- make_fake_tree(file.path(tempdir(), "pk_wharf_set"), BASE)
file.copy(file.path(PROJ, "src", "tests", "fixtures", "identifiers.tsv"),
          file.path(pk2, "doc", "identifiers.tsv"), overwrite = TRUE)
writeBin(charToRaw(paste0("uppmax_user   = u\nnaiss_project = p\n",
                          "wharf_bianca  = /proj/nobackup/{naiss_project}/wharf/{uppmax_user}/{uppmax_user}-{naiss_project}\n")),
         file.path(pk2, "sync.conf"))
pb2 <- .rcli(pk2, "sync_check.R", "write")
expect(pb2$status == 0L, paste("fixture: the tree writes its baseline -", pb2$out))
writeBin(charToRaw("the wharf case\n"), file.path(pk2, "analysis/c.R"))   # a change to pack
ps <- .rcli(pk2, "pack_transfer.R", "--pack")
expect(ps$status == 0L, paste("the pack runs in the configured-wharf tree -", ps$out))
nb2 <- list.dirs(file.path(pk2, "wharf/to_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(nb2) == 1L, "one bundle was written")
expect(any(grepl(paste0("bash /proj/nobackup/p/wharf/u/u-p/to_bianca/", nb2,
                        "/move.sh --apply"), ps$out, fixed = TRUE)),
       "a configured wharf_bianca is expanded and printed in the receiving commands")
expect(any(grepl("the same file on both hosts", ps$out, fixed = TRUE)),
       "...and it says this is wharf_bianca from the shared sync.conf")
expect(!any(grepl("<its wharf>", ps$out, fixed = TRUE)),
       "...and the placeholder is not printed for a real wharf")
expect(!any(grepl("per host", ps$out, fixed = TRUE)),
       "and the per-host sync.conf line is gone")

## --- 21. T-50: a pack that dies midway leaves nothing that looks like a bundle -
# The bundle is built under .partial-<id> and renamed to <id> as the last step.
# Kill the pack after the payload is in and before the candidate manifest is
# written -- what a dropped wharf mount does -- and the wharf must hold no
# directory that move.sh would try to place (it globs to_bianca/*/, which skips a
# leading dot). The injection lands in e, as in 18.
s <- stage("partial")
wr("analysis/a.R", "changed")
s$e$write_manifest <- function(...) stop("injected: the wharf mount dropped mid-pack")
rr <- try(quiet(s$e$pack_transfer(pack = TRUE)), silent = TRUE)
expect(inherits(rr, "try-error") &&
       grepl("injected: the wharf mount dropped", conditionMessage(attr(rr, "condition")), fixed = TRUE),
       "fixture: the pack died at the injected failure, after the payload was copied")
left <- list.files("wharf/to_bianca", all.files = TRUE, no.. = TRUE)
expect_equal(length(left), 1L, "exactly one thing is left in to_bianca/")
expect(length(left) == 1L && startsWith(left, s$e$PARTIAL_PREFIX),
       paste("...and it is the hidden .partial- directory, not a bundle under its id -",
             paste(left, collapse = ", ")))
rm(list = "write_manifest", envir = s$e)
expect_halt(s$e$pack_transfer(pack = TRUE), "an unfinished pack left",
            "the next pack refuses, naming the leftover as an unfinished pack")

setwd(PROJ)
