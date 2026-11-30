# =============================================================================
# src/tests/test_iris_scenario.R — the IRIS SCENARIO's gate map (doc/IRIS_SCENARIO.md).
#
# THIS FILE IS THE TUTORIAL'S CONTRACT.
#
# doc/IRIS_SCENARIO.md teaches the outbound leg by PREDICTING, artifact by
# artifact, what the gates will say about eight files: two withheld and not even
# named, four withheld and named, two travelling. A participant is asked to do
# that arithmetic before running anything and then check their own console
# against it. So a change to M1, to M2, to gate_out()'s verdict assignment, or to
# the reference policy files under scenario/iris/reference/ does not merely alter
# behaviour here -- it silently makes the tutorial WRONG, and nothing else in
# this suite would notice, because every other test file deliberately uses the
# invented shapes in src/tests/fixtures/ and those have nothing to do with the
# scenario.
#
# It needs no mixOmics, no MUVR2 and no Bianca. The eight cycle-1 artifacts are
# written here as MINIMAL BYTE SHAPES, not as real model output: what is under
# test is the gate map, and a gate reads bytes. The real analysis scripts live in
# scenario/iris/cycle1/ and are not run.
#
# TWO OF THE ASSERTIONS BELOW DOCUMENT A HOLE rather than a catch. See "THE TWO
# LIMITS" and read the comment there BEFORE touching them.
# =============================================================================

PROJ    <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
RSCRIPT <- file.path(R.home("bin"),
                     if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
TOOLS   <- c("config.R", "config.sh", "hash_util.R", "manifest_io.R", "sync_check.R",
             "name_gate.R", "bundle_util.R", "overrides.R", "pack_transfer.R",
             "postrun.R", "stage_review.R", "move.sh")
REF     <- file.path(PROJ, "scenario", "iris", "reference")

# The scenario's POLICY is two files under scenario/iris/reference/. If they are
# gone, every assertion below would fail for a reason that has nothing to do with
# the gates, so say so once and abort rather than emitting forty confusing rows.
expect(file.exists(file.path(REF, "identifiers.tsv")) &&
       file.exists(file.path(REF, "allowlist.tsv")),
       "the reference policy files the tutorial is checked against are present")
stopifnot(file.exists(file.path(REF, "identifiers.tsv")),
          file.exists(file.path(REF, "allowlist.tsv")))

run_in <- function(root, ...) {
  owd <- getwd(); on.exit(setwd(owd)); setwd(root)
  out <- suppressWarnings(system2(RSCRIPT, shQuote(c(...)), stdout = TRUE, stderr = TRUE))
  st  <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}
# EXACT bytes, always. writeLines() would turn every "\n" into CRLF on Windows,
# which changes the sha256 an override row is pinned to and quietly makes the
# content gate read different text than the one written here.
wr <- function(p, v) {
  dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
  writeBin(if (is.raw(v)) v else charToRaw(v), p)
}
# Every byte of every file under a directory -- the same idea as test_postrun.R's
# all_bytes(), because checking only the file a name is EXPECTED in would pass
# while the name sat in REVIEW.md or BUNDLE_META.tsv.
#
# RAW, not a string: this bundle carries a PNG, and rawToChar() refuses a NUL
# byte. Searching the raw vector with grepRaw() is also locale-free and encoding-
# free, which for an assertion about what did or did not leave a secure host is
# the only honest way to ask.
all_bytes <- function(path) {
  fs <- if (dir.exists(path))
    list.files(path, recursive = TRUE, all.files = TRUE, no.. = TRUE, full.names = TRUE)
  else path
  fs <- fs[file.exists(fs) & !dir.exists(fs)]
  if (!length(fs)) return(raw(0))
  unlist(lapply(fs, function(f)
    c(readBin(f, "raw", file.info(f)$size), charToRaw("\n"))))
}
has_str <- function(bytes, s) length(grepRaw(s, bytes, fixed = TRUE)) > 0L
quiet <- function(expr) invisible(capture.output(suppressWarnings(expr)))

# hash_mode()/content_hash() are needed to describe the fixture BEFORE any tool is
# loaded, and the copies postrun.R pulls into the global environment later would
# be bound to the fixture host's config. One explicit copy, from this project.
U <- new.env(parent = globalenv())
sys.source(file.path(PROJ, "src", "hash_util.R"), envir = U)

## =============================================================================
## THE EIGHT CYCLE-1 ARTIFACTS, AS BYTES
##
## Each shape is the minimum that makes its row of the gate map true, and no
## more. The comment on each says WHICH detector it is there to trip, because a
## later reader tidying "n=3" out of a summary or dropping a column of specimen
## codes would silently retire a row of the tutorial.
## =============================================================================

# A gzip stream header, which is what saveRDS() actually emits. Never opened: the
# denylist matches the EXTENSION, so the bytes only have to be honest.
RDS_FIT <- as.raw(c(0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00,
                    0x00, 0x03, 0x0b, 0x0b, 0x62, 0x60, 0x60, 0x60))

# A valid 2x2 8-bit grayscale PNG. Its CONTENTS are never read -- the name gate
# stops at the name -- but it is a real PNG so that "open it and look" is not a
# lie. Deliberately different bytes from PNG_SCORES so the two figures cannot
# share a content hash.
PNG_QC <- as.raw(c(
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x02,
  0x08, 0x00, 0x00, 0x00, 0x00, 0x57, 0xdd, 0x52, 0xf8, 0x00, 0x00, 0x00,
  0x11, 0x49, 0x44, 0x41, 0x54, 0x78, 0x01, 0x01, 0x06, 0x00, 0xf9, 0xff,
  0x00, 0x20, 0x60, 0x00, 0xa0, 0xe0, 0x04, 0x46, 0x02, 0x01, 0x02, 0xc8,
  0xd9, 0xc6, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42,
  0x60, 0x82))

# A valid 1x1 RGBA PNG. This is the file that TRAVELS, and it travels unread:
# hash_mode() calls it binary because of the ".png", never because of these bytes.
PNG_SCORES <- as.raw(c(
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
  0x0a, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82))

# content:M1. The specimen column is the whole point; the file NAME is clean,
# which is exactly why the name gate cannot be the only gate. It must NOT also
# trip M2, or the gate map's single-rule claim stops holding: no column called
# "n" followed by a digit, and none of case/subject/sample/control/patient used
# as a noun after a number.
TSV_PER_SPECIMEN <- paste0(
  "specimen\tsite\tspecies\tcomp1\tcomp2\n",
  "IRIS-SPC-0001\tA\tsetosa\t-2.31\t0.44\n",
  "IRIS-SPC-0002\tB\tversicolor\t1.07\t-0.62\n",
  "IRIS-SPC-0003\tC\tvirginica\t1.88\t0.21\n",
  "IRIS-SPC-0004\tA\tsetosa\t-2.44\t0.19\n",
  "IRIS-SPC-0005\tD\tversicolor\t0.93\t-0.51\n")

# The per-site table. Its NAME carries the disclosure ("_n3_"); its CONTENTS do
# not, because a bare 3 in a column is just a number. Those two facts together
# are the rename trap tested under THE TWO LIMITS. 62+55+3+30 = 150.
TSV_SITE <- paste0(
  "site\tn\tn_correct\taccuracy\n",
  "A\t62\t58\t0.935\n",
  "B\t55\t49\t0.891\n",
  "C\t3\t2\t0.667\n",
  "D\t30\t28\t0.933\n")

# content:M2 on the literal token "n=3". "150 specimens" is safe (specimen is not
# an M2 keyword) and "(in-sample)" is safe (M2_TRAILING needs a DIGIT before the
# keyword, and "n-sample" has a letter).
TXT_MODEL <- paste0(
  "PLS-DA on 150 specimens, 4 predictors, 2 components.\n",
  "Resubstitution (in-sample) accuracy: 0.913 -- OPTIMISTIC, not a performance\n",
  "estimate: every row was used to fit the model that scores it.\n",
  "Smallest site stratum: site C, n=3.\n")

# content:M2 on "n=2" -- and the 2 is a model dimension, not a group size, which
# is what makes this the scenario's GENUINE reviewed-override case. "not a group
# size" is safe: M2_MARKED needs a digit immediately after the n.
TXT_TUNING <- paste0(
  "Component tuning: the overall error rate was flat beyond the second\n",
  "component, so the fitted model retains n=2 components.\n",
  "That is a model dimension, not a group size.\n")

# Trips nothing. One row per PREDICTOR, so it has no specimen dimension at all.
TSV_VIP <- paste0(
  "variable\tvip_comp1\tvip_comp2\trank\n",
  "Petal.Length\t1.42\t1.31\t1\n",
  "Petal.Width\t1.38\t1.29\t2\n",
  "Sepal.Length\t0.71\t0.84\t3\n",
  "Sepal.Width\t0.44\t0.52\t4\n")

IRIS8 <- list(
  "results/plsda_fit.rds"                 = RDS_FIT,
  "results/qc_outlier_IRIS-SPC-0042.png"  = PNG_QC,
  "results/plsda_scores_per_specimen.tsv" = TSV_PER_SPECIMEN,
  "results/site_C_n3_summary.tsv"         = TSV_SITE,
  "results/model_summary.txt"             = TXT_MODEL,
  "results/tuning_note.txt"               = TXT_TUNING,
  "results/plsda_scores.png"              = PNG_SCORES,
  "results/vip_table.tsv"                 = TSV_VIP)

## --- the fixture host --------------------------------------------------------
# A Bianca-like root: the real tools, the SCENARIO's policy files, and a sync.conf
# that sets gate_mode = review because that is what cycle 1 runs under. The
# built-in default is "allowlist", so a fixture without a sync.conf would
# classify differently and every INCLUDE assertion would fail for the wrong reason.
SEED <- list("analysis/a.R" = "code", "src/tool.R" = "tool", "doc/r.md" = "docs")

iris_host <- function(nm) {
  root <- make_fake_tree(file.path(tempdir(), nm), SEED)
  for (f in TOOLS)
    file.copy(file.path(PROJ, "src", f), file.path(root, "src", f), overwrite = TRUE)
  # The policy comes from scenario/iris/reference/ and NOT from this project's
  # own doc/. Those ship empty and stay empty (D9), so a suite that read them
  # could not run on the template this repository is; and the reference pair is
  # itself part of what the tutorial hands out, so testing the gate map against
  # anything else would test a policy nobody will ever install.
  file.copy(file.path(REF, "identifiers.tsv"),
            file.path(root, "doc", "identifiers.tsv"), overwrite = TRUE)
  file.copy(file.path(REF, "allowlist.tsv"),
            file.path(root, "doc", "allowlist.tsv"), overwrite = TRUE)
  wr(file.path(root, "sync.conf"),
     paste0("project    = irisscenario\n", "gate_mode  = review\n", "small_cell = 5\n"))
  root
}

B <- iris_host("iris_bianca")

# The baseline is authored BEFORE the artifacts exist, which is the only order
# that works: sync_check.R write refuses while results/ holds a name-gate
# failure, and it refuses a first baseline over an empty tracked dir unless told
# once that the emptiness is real.
bw <- run_in(B, "src/sync_check.R", "write", "--allow-empty=results")
expect(bw$status == 0L, paste("fixture: the scenario host authors a baseline -", bw$out))

for (rel in names(IRIS8)) wr(file.path(B, rel), IRIS8[[rel]])

# A CRLF here would change every hash and every content scan below without
# changing a single visible character, so it is checked rather than assumed.
#
# T-33, 2026-09-10: this loop used to open `if (U$hash_mode(rel) != "text") next`.
# That guard holds no assertions itself, so the guard lint could not see it, and
# it stood in front of five. Reclassifying .tsv or .txt as binary -- one edit in
# hash_util.R -- would have taken all five away with the run still reporting
# `0 failed`. The partition is now COMPUTED and its size PINNED, so the same
# change fails loudly on a number instead of vanishing.
.iris_text <- Filter(function(rel) U$hash_mode(rel) == "text", names(IRIS8))
expect_equal(length(.iris_text), 5L,
             paste("fixture: five of the eight artifacts are text (the .rds and the two .png",
                   "are not), and it is those the CRLF check below covers"))
for (rel in .iris_text) {
  .b <- readBin(file.path(B, rel), "raw", file.info(file.path(B, rel))$size)
  # The absence claim below is satisfied by an EMPTY file, so non-emptiness is
  # asserted rather than assumed -- the same reason the I5 block guards
  # all_bytes() with a length check.
  expect(length(.b) > 0L,
         paste0("fixture: ", basename(rel), " is non-empty, or the CR check below is vacuous"))
  expect(!any(.b == as.raw(13L)),
         paste0("fixture: ", basename(rel), " is written LF-only, as raw bytes"))
}

## =============================================================================
## THE GATE MAP: the real gate_out(), one verdict and one rule per artifact.
## =============================================================================
setwd(B)
P <- new.env(parent = globalenv())
.aw <- character(0)
quiet(withCallingHandlers(
  sys.source(file.path(B, "src", "postrun.R"), envir = P),
  warning = function(w) { .aw <<- c(.aw, conditionMessage(w)); invokeRestart("muffleWarning") }))
# An unusable allowlist or override row is DROPPED, so a warning here means a
# rule the tutorial depends on is silently not in force.
expect_equal(length(.aw), 0L,
             paste("the reference policy files load without a single complaint:",
                   paste(.aw, collapse = " | ")))
expect(name_gate_configured(),
       "and M1 is CONFIGURED on the fixture host -- postrun refuses to run otherwise")

one <- function(p) data.frame(path = p, hash = U$content_hash(p), mode = U$hash_mode(p),
                              stringsAsFactors = FALSE)
frame_of <- function(ps) do.call(rbind, lapply(ps, one))

quiet(G <- P$gate_out(frame_of(names(IRIS8)), rep("RESULT-NEW", length(IRIS8))))

vr <- function(p) {
  k <- which(G$path == p)
  if (length(k) != 1L) return("<not classified>")
  paste0(G$verdict[k], " / ", G$rule[k])
}

expect_equal(vr("results/plsda_fit.rds"), "WITHHELD / denylist",
             "a model fit is stopped by file TYPE, before any name or content is read")
expect_equal(vr("results/qc_outlier_IRIS-SPC-0042.png"), "WITHHELD-UNNAMEABLE / name gate",
             "a specimen code in a FILE NAME is unnameable -- the name itself is the disclosure")
expect_equal(vr("results/plsda_scores_per_specimen.tsv"),
             "WITHHELD / content:M1:specimen_code",
             "a clean name over specimen codes is caught by the CONTENT gate, and can be named")
expect_equal(vr("results/site_C_n3_summary.tsv"), "WITHHELD-UNNAMEABLE / name gate",
             "a sub-small_cell count in a FILE NAME is unnameable too -- M2 as well as M1")
expect_equal(vr("results/model_summary.txt"), "WITHHELD / content:M2:small_count",
             "'n=3' inside a summary is caught by the content gate")
expect_equal(vr("results/tuning_note.txt"), "WITHHELD / content:M2:small_count",
             "and so is 'n=2', even though it counts components rather than people")
expect_equal(vr("results/plsda_scores.png"), "INCLUDE / not flagged",
             "the score plot travels: gate_mode=review admits what no detector flagged")
expect_equal(vr("results/vip_table.tsv"), "INCLUDE / not flagged",
             "and so does the per-PREDICTOR table, which has no specimen dimension")

# The arithmetic the tutorial asks a participant to predict before running anything.
expect_equal(sum(G$verdict == "WITHHELD-UNNAMEABLE"), 2L,
             "2 withheld and NOT NAMED -- doc/IRIS_SCENARIO.md's first number")
expect_equal(sum(G$verdict == "WITHHELD"), 4L,
             "4 withheld and named")
expect_equal(sum(G$verdict == "INCLUDE"), 2L,
             "2 travel")

# unscannable is decided by the EXTENSION (hash_mode), never by sniffing bytes.
# Worth pinning because doc/IRIS_SCENARIO.md describes it as "binary, so
# unscannable", and a reader who believes the tool detects binary CONTENT will
# also believe a .txt full of image data would be caught.
expect(G$unscannable[G$path == "results/plsda_scores.png"],
       "the figure that travels is reported as never having been read")
expect(!G$unscannable[G$path == "results/vip_table.tsv"],
       "while the table that travels beside it WAS scanned")

# `needs` is the override KEY the operator would have to paste, and it cannot be
# reconstructed from `rule` afterwards -- "name gate" is a report label, while
# override_for() matches "M1:specimen_code" exactly. It is also the one place the
# two unnameable files are distinguishable from each other in the returned frame.
expect_equal(G$needs[G$path == "results/qc_outlier_IRIS-SPC-0042.png"], "M1:specimen_code",
             "the figure records the exact M1 key a reviewed row would have to name")
expect_equal(G$needs[G$path == "results/site_C_n3_summary.tsv"], "M2:small_count",
             "and the per-site table records the M2 key -- two unnameable files, two different reasons")

## =============================================================================
## I5: A WITHHELD NAME MUST NOT TRAVEL IN THE EXPLANATION OF WHY IT WAS WITHHELD.
##
## This is the single most important assertion in the file. A path discloses
## through a manifest, a journal or a wharf listing even when the file it names
## never moves, and the listing that explains a hold is the obvious place for it
## to happen -- which is why the count travels and the name does not.
## =============================================================================
pk <- run_in(B, "src/postrun.R", "--pack")
expect(pk$status == 0L, paste("the scenario host packs a review bundle -", pk$out))
BID <- list.dirs(file.path(B, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect_equal(length(BID), 1L, "exactly one review bundle is produced")

if (length(BID) == 1L) {
  bdir  <- file.path(B, "wharf/from_bianca", BID)
  bytes <- all_bytes(bdir)

  # A vacuity guard first: an empty bundle would satisfy every negative below.
  expect(length(bytes) > 500L,
         paste("the bundle was actually read (", length(bytes), "bytes across its files )"))

  expect(!has_str(bytes, "IRIS-SPC-0042"),
         "the M1-failing NAME appears NOWHERE in the bundle -- not in WITHHELD.tsv, REVIEW.md, CONTENTS.tsv or BUNDLE_META.tsv")
  expect(!has_str(bytes, "IRIS-SPC"),
         "not even the identifier's prefix survives anywhere in what travels")
  expect(!has_str(bytes, "qc_outlier"),
         "nor the rest of that file's name, which would say which figure to go and ask about")
  expect(!has_str(bytes, "site_C_n3"),
         "and the M2-failing name is redacted on the same rule -- a count discloses like an id")

  # The counterpart, and it is what keeps the redaction from being a blanket
  # silence: a file withheld for its CONTENTS is NAMED, because its name is safe
  # and the reviewer cannot act on a file they cannot identify.
  expect(has_str(bytes, "plsda_scores_per_specimen"),
         "a file withheld for its CONTENTS is named in the bundle, because that name is safe")
  expect(has_str(bytes, "model_summary"),
         "and so is the summary held for 'n=3'")

  # ...and the operator IS told, on the console, which is the one surface that
  # does not travel. Redaction that told nobody would just be data loss.
  #
  # Checked against the DEDICATED section rather than against the whole run,
  # because those names also appear in the ahead-of-baseline listing and in the
  # suggested override rows. Asserting "somewhere in the output" would stay green
  # if the one block whose heading promises to name them stopped doing so.
  cl   <- strsplit(pk$out, "\n", fixed = TRUE)[[1]]
  hdr  <- grep("deliberately nowhere else", cl, fixed = TRUE)
  csec <- if (length(hdr))
    paste(cl[seq(hdr[1] + 1L, min(hdr[1] + 2L, length(cl)))], collapse = "\n") else ""
  expect(length(hdr) == 1L,
         "the console carries the block that promises to name them here and nowhere else")
  expect(grepl("qc_outlier_IRIS-SPC-0042.png", csec, fixed = TRUE),
         "and that block names the M1-failing figure, on the one surface that does not travel")
  expect(grepl("site_C_n3_summary.tsv", csec, fixed = TRUE),
         "and the M2-failing table -- both of them, so the operator can act on either")

  meta <- read.table(file.path(bdir, "BUNDLE_META.tsv"), sep = "\t", header = TRUE,
                     quote = "", comment.char = "", colClasses = "character")
  mv <- function(k) meta$value[meta$key == k]
  expect_equal(mv("n_withheld_unnameable"), "2",
               "the unnameable files are COUNTED, so the bundle cannot under-report what it held")
  expect_equal(mv("n_withheld"), "4", "and the named holds are counted too")
  expect_equal(mv("n_included"), "2", "and exactly two artifacts travel")

  idx <- read.table(file.path(bdir, "CONTENTS.tsv"), sep = "\t", header = TRUE,
                    quote = "", comment.char = "", colClasses = "character")
  expect(setequal(idx$src_path, c("results/plsda_scores.png", "results/vip_table.tsv")),
         paste("and they are the two the gate map names; got",
               paste(sort(idx$src_path), collapse = ", ")))
}

## =============================================================================
## THE TWO LIMITS -- assertions that document a HOLE, not a catch.
##
## READ THIS BEFORE "FIXING" EITHER OF THEM.
##
## The two assertions in this section assert that the gate stays SILENT. They are
## not oversights, and they are not the gate working. They are two recall gaps
## that doc/IRIS_SCENARIO.md teaches ON PURPOSE, because a participant who only
## ever watches a gate catch things learns that the gate is the boundary. It is
## not; the human who reads REVIEW.md is (doc/THREAT_MODEL.md).
##
##   1. results/site_summary.tsv is the per-site table RENAMED, contents
##      byte-identical. As site_C_n3_summary.tsv its NAME fails M2. Renamed, it
##      clears BOTH gates with the disclosure -- site C, n = 3 -- still sitting
##      in row 3 of the file. The count is a bare number in a column, and no
##      regex over text can tell that 3 from any other 3.
##
##   2. "site C had 3 specimens in total" does not trip content:M2, while
##      "site C had 3 samples in total" does. One noun apart: M2_TRAILING carries
##      a fixed keyword list (case|subject|sample|control|patient) and
##      "specimen" is not on it.
##
## SO IF ONE OF THESE FAILS, DO NOT EDIT THE ASSERTION. A failure means somebody
## widened M2 and the gate now catches what it used to miss. That is good news
## for the tool and BAD NEWS FOR THE TUTORIAL: the "per-site summary" and "what
## M2 is actually asking" sections of doc/IRIS_SCENARIO.md would then be teaching
## a hole that no longer exists, and they have to be rewritten. Either way
## somebody needs to know, and this file is the only thing that will tell them.
## Deleting the assertion deletes the lesson.
##
## Each hole is paired with a POSITIVE CONTROL immediately beside it. Without the
## controls these assertions would also pass if M2 were deleted outright, which
## is the one way a "the gate is silent" test can go green for the worst possible
## reason.
## =============================================================================

# --- limit 1: the rename gets the disclosure past both gates -----------------
wr(file.path(B, "results/site_summary.tsv"), TSV_SITE)
expect(identical(readBin(file.path(B, "results/site_C_n3_summary.tsv"), "raw",
                         file.info(file.path(B, "results/site_C_n3_summary.tsv"))$size),
                 readBin(file.path(B, "results/site_summary.tsv"), "raw",
                         file.info(file.path(B, "results/site_summary.tsv"))$size)),
       "fixture: the renamed table is BYTE-IDENTICAL -- only the name changed")

# The positive control. The same bytes under the original name DO fail the name
# gate, which is what makes the silence below a statement about the rename.
expect(name_gate("results/site_C_n3_summary.tsv")$halt,
       "control: under its original name the per-site table fails the name gate")
expect_equal(unique(name_gate("results/site_C_n3_summary.tsv")$findings$rule), "M2:small_count",
             "control: on M2, the count in the name")

expect(!name_gate("results/site_summary.tsv")$halt,
       "LIMIT: renamed, the per-site table passes the NAME gate (see the comment above)")
expect(!content_gate(file.path(B, "results/site_summary.tsv"))$halt,
       "LIMIT: and passes the CONTENT gate too, with site C's n = 3 still in the file")
expect(content_gate(file.path(B, "results/site_summary.tsv"))$scanned,
       "and it really was scanned -- a .tsv is text, so this is a MISS and not a skip")
quiet(GR <- P$gate_out(one("results/site_summary.tsv"), "RESULT-NEW"))
expect_equal(paste0(GR$verdict, " / ", GR$rule), "INCLUDE / not flagged",
             "LIMIT: so under gate_mode = review the renamed file TRAVELS, disclosure and all")

# --- limit 2: one noun decides whether M2 sees the count ---------------------
wr(file.path(B, "results/note_specimens.txt"), "site C had 3 specimens in total\n")
wr(file.path(B, "results/note_samples.txt"),   "site C had 3 samples in total\n")

# The positive control first, so the silence below cannot be M2 being absent.
expect(content_gate(file.path(B, "results/note_samples.txt"))$halt,
       "control: 'site C had 3 samples in total' DOES trip the content gate")
expect_equal(unique(content_gate(file.path(B, "results/note_samples.txt"))$findings$rule),
             "content:M2:small_count",
             "control: on content:M2, which is the rule the limit below is about")

expect(!content_gate(file.path(B, "results/note_specimens.txt"))$halt,
       "LIMIT: 'site C had 3 specimens in total' does NOT trip content:M2 (see the comment above)")
expect_equal(nrow(content_gate(file.path(B, "results/note_specimens.txt"))$findings), 0L,
             "LIMIT: no rule at all fires on it -- 'specimen' is not an M2 keyword")

# The remedy the tutorial promises, checked: writing the count as a bound clears
# the gate rather than merely hiding from it.
wr(file.path(B, "results/note_remedied.txt"), "Smallest site stratum: site C, n<5.\n")
expect(!content_gate(file.path(B, "results/note_remedied.txt"))$halt,
       "the prescribed remedy works: 'n<5' clears the content gate that 'n=3' failed")

## =============================================================================
## THE OVERRIDE LIFECYCLE, on results/tuning_note.txt.
##
## The scenario's genuine false positive: the 2 counts PLS components, not
## people. All four steps of the tutorial's step 6, in order.
## =============================================================================
TN <- "results/tuning_note.txt"
wr(file.path(B, TN), TXT_TUNING)                     # certain of the bytes we start from
write_ov <- function(rows)
  wr(file.path(B, "doc", "sensitivity_overrides.tsv"),
     paste0(paste(c(paste(OVERRIDE_COLS, collapse = "\t"), rows), collapse = "\n"), "\n"))

# 1. no override: withheld, and the report says which rule to write a row for.
quiet(G1 <- P$gate_out(one(TN), "RESULT-NEW"))
expect_equal(paste0(G1$verdict, " / ", G1$rule), "WITHHELD / content:M2:small_count",
             "override step 1: with no reviewed row the tuning note is withheld")
expect_equal(G1$needs, "content:M2:small_count",
             "and it records the exact KEY a row must name -- not the report's label")

# 2. the suggested row, pasted UNEDITED, is refused LOUDLY rather than applied.
sug <- suggest_override_row(TN, "content:M2:small_count")
expect(grepl("<<", sug, fixed = TRUE),
       "override step 2: the suggested row still carries the judgement fields as <<...>>")
write_ov(sug)
.w <- NULL
ovU <- read_overrides(warn = function(...) .w <<- paste0(...))
expect_equal(nrow(ovU), 0L, "override step 3: an unedited row is not a decision, so it is dropped")
expect(!is.null(.w) && grepl("IGNORED", .w, fixed = TRUE),
       "and the operator is TOLD -- a row believed to be in force and is not is the worst state")
expect(!is.null(.w) && grepl("<<...>>", .w, fixed = TRUE),
       "and the warning names the placeholders, so the fix is obvious")
quiet(G2 <- P$gate_out(one(TN), "RESULT-NEW", ov = ovU))
expect_equal(paste0(G2$verdict, " / ", G2$rule), "WITHHELD / content:M2:small_count",
             "and the file stays withheld: a suggestion that was never edited clears nothing")

# 3. a filled row releases exactly this file, on exactly this rule.
H_TN <- U$content_hash(file.path(B, TN))
FILLED <- paste(TN, H_TN, "content:M2:small_count", "A Reviewer", "2026-09-05",
                "the 2 is the number of PLS components retained, not a count of people",
                sep = "\t")
write_ov(FILLED)
ovF <- read_overrides(warn = function(...) expect(FALSE, paste0("filled row: ", ...)))
expect_equal(nrow(ovF), 1L, "override step 4: a completed row loads without complaint")
quiet(G3 <- P$gate_out(one(TN), "RESULT-NEW", ov = ovF))
expect_equal(paste0(G3$verdict, " / ", G3$rule), "INCLUDE / not flagged + OVERRIDDEN",
             "and releases the file -- labelled OVERRIDDEN, never as though a gate had cleared it")
expect(G3$overridden, "with the override flag set, so the bundle can report it separately")
expect(grepl("not a count of people", G3$why, fixed = TRUE),
       "carrying the RATIONALE into the report, because the reason is the decision")

# 4. THE PIN. Regenerate the file and the decision does not follow the bytes.
wr(file.path(B, TN), sub("n=2 components", "n=3 components", TXT_TUNING, fixed = TRUE))
expect(content_gate(file.path(B, TN))$halt,
       "override step 5: the regenerated note still trips content:M2, so the row is still consulted")
expect(U$content_hash(file.path(B, TN)) != H_TN, "and it really does hash differently now")
quiet(G4 <- P$gate_out(one(TN), "RESULT-NEW", ov = ovF))
expect_equal(paste0(G4$verdict, " / ", G4$rule), "WITHHELD / content:M2:small_count",
             "so the file is withheld again -- an override is pinned to bytes, not to a filename")
expect(!G4$overridden, "and is not reported as having travelled under an override")
expect(grepl("different bytes", G4$why, fixed = TRUE),
       "and says the decision went STALE, which is a different thing from nobody having looked")
wr(file.path(B, TN), TXT_TUNING)                                     # restore

## =============================================================================
## STEP 9: gate_mode = allowlist, with the reference allowlist installed.
##
## The tutorial flips the mode at the end, and the two rows in
## scenario/iris/reference/allowlist.tsv are the answer a participant checks
## themselves against. What matters here is not only that the two artifacts are
## admitted, but that the RENAMED table is not: "no detector objected" and "a
## rule admits it" are different statements, and only the second is a decision.
## =============================================================================
CFG9 <- P$CFG
CFG9$gate_mode <- "allowlist"
# The overrides file left behind by the section above still holds the reviewed
# tuning-note row, exactly as it would at this point in the tutorial. It names
# none of the three paths below, so it changes nothing here -- said out loud
# because gate_out()'s default `ov` reads that file from disk.
quiet(G9 <- P$gate_out(frame_of(c("results/vip_table.tsv", "results/plsda_scores.png",
                                  "results/site_summary.tsv")),
                       rep("RESULT-NEW", 3L), cfg = CFG9))
v9 <- function(p) {
  k <- which(G9$path == p)
  if (length(k) != 1L) return("<not classified>")
  paste0(G9$verdict[k], " / ", G9$rule[k])
}
expect_equal(v9("results/vip_table.tsv"), "INCLUDE / (^|/)vip_table[.]tsv$",
             "step 9: the VIP table is admitted by the rule that names it, not by silence")
expect_equal(v9("results/plsda_scores.png"), "INCLUDE / (^|/)plsda_scores[.]png$",
             "and the score plot by the rule that names IT -- not by '[.]png$', which would admit every future figure")
expect_equal(v9("results/site_summary.tsv"), "WITHHELD / default-deny",
             paste("and the RENAMED per-site table is withheld under default-deny --",
                   "the limit above is a gate_mode = review result, and",
                   "doc/IRIS_SCENARIO.md's 'the file travels' needs that qualifier"))

## =============================================================================
## THE M1 SHAPE ITSELF, and its false-positive record on a real tree.
## =============================================================================
setwd(PROJ)
.ref <- .read_identifiers(file.path(REF, "identifiers.tsv"))
expect_equal(length(.ref), 1L,
             "the reference identifiers.tsv configures exactly ONE shape -- a second one was measured and adds no catch")
expect_equal(names(.ref), "specimen_code",
             "named specimen_code, because doc/IRIS_SCENARIO.md quotes the finding string 'M1:specimen_code'")
expect_equal(unname(unlist(.ref)), "(^|[^A-Za-z0-9])IRIS-SPC-[0-9]{4}([^0-9]|$)",
             "with the house anchoring convention, not \\b: '_' is a word character")

# Install it, exactly as test_name_gate.R installs the fixture shapes:
# name_gate.R looks M1_SHAPES up in the global environment at call time.
assign("M1_SHAPES", .ref, envir = globalenv())
assign(".M1_RAW",   .ref, envir = globalenv())

# The stated recall limits of the anchored form. They are asserted so that a
# later reader who "improves" the shape has to come here and decide, rather than
# discovering by accident that the tutorial's boundary examples stopped being true.
expect(name_gate("results/qc_outlier_IRIS-SPC-0042.png")$halt, "the shape fires on a file name")
expect(name_gate("results/IRIS-SPC-0042/fig.png")$halt, "and on a DIRECTORY component")
expect_equal(name_gate("results/IRIS-SPC-0042/fig.png")$findings$component, "IRIS-SPC-0042",
             "pointing at the offending component rather than the whole path")
expect(!name_gate("results/IRIS-SPC-00421.png")$halt,
       "LIMIT: a fifth digit glued on escapes it -- [0-9]{4} is fixed-width and cannot backtrack")
expect(!name_gate("results/xIRIS-SPC-0042.png")$halt,
       "LIMIT: and so does an alphanumeric glued on the FRONT, which is what the leading anchor costs")
expect(!name_gate("results/iris-spc-0042.png")$halt,
       "LIMIT: the match is case-sensitive, so the lowercased form is missed")

# The regression target: a gate that cries wolf on the source tree gets switched
# off. The scenario's own shape must be as quiet on a real tree as the fixture's.
real <- character(0)
for (d in c("analysis", "src", "doc", "results"))
  if (dir.exists(d)) real <- c(real, list.files(d, recursive = TRUE, full.names = TRUE))
gr <- name_gate(real)
expect(length(real) > 20L,
       paste("the tracked tree was actually scanned (", length(real), "paths )"))
expect_equal(nrow(gr$findings), 0L,
             sprintf("the iris M1 shape has ZERO false positives across %d real tracked paths",
                     length(real)))
