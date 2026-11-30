#!/usr/bin/env Rscript
# =============================================================================
# 02_plsda_muvr2.R - cycle 2: repeated double cross-validation, and the honest
# number. Runs as analysis/02_plsda_muvr2.R on Bianca, AFTER 00_ and 01_.
#
# DO NOT MOVE THIS INTO cycle1/, AND DO NOT SEND IT IN THE FIRST BUNDLE. It
# ships in scenario/iris/cycle2/ and is copied into analysis/ only when cycle 2
# starts, so that it reaches Bianca as a genuinely NEW path authored locally
# AFTER the first exchange. That is the only thing in the scenario that
# exercises the inbound leg against an advanced baseline. Shipping it early
# looks tidier and costs the whole second half of the lesson.
#
# ESTIMAND. The balanced error rate written to results/ estimates the error this
# PLS-DA pipeline - component tuning, variable SELECTION and feature scaling
# included - would make on specimens drawn from the SAME distribution as these
# 150, with each of those choices made without seeing the specimen being scored.
# It removes tuning-and-selection optimism. It says NOTHING about distribution
# shift: rdCV resamples these rows, so another cohort, site, instrument or year
# is outside what it can speak to. Illustrative; it supports no claim.
#
# WHY THIS EXISTS. Cycle 1 reported a resubstitution rate from one fit whose
# centering and scaling saw all 150 rows. Those are two different optimisms -
# one reuses rows, the other leaks their moments - and cycle 2 fixes both.
#
# WHY 100 PREDICTORS AND NOT 4. 00_make_specimens.R writes the four morphometric
# measures plus 96 columns of pure N(0,1) noise, and this script fits all 100.
# Two things only become visible above p=4. First, MUVR2's variable selection
# stops being vacuous: on four predictors it returns all four in every model
# size, so the selection step is present but does nothing and the file does not
# earn the package. Second, and this is the lesson, THE SELECTION KEEPS NOISE.
# The retained set below contains columns that are noise BY CONSTRUCTION - no
# generating process links them to Species - so every one of them is a measured
# unit of optimism rather than an inference about flowers. That is the honest
# result and not a failure of MUVR2: rdCV removes the optimism from the reported
# ERROR RATE, which is what it is for; it does not make a selected variable
# real, and no resampling scheme does. Read the retained set as "this is how
# much a selection procedure picks up from nothing at this n", never as a
# finding. It is also why the number in results/ is worth more than the list.
#
# THE DISTANCE CONFOUND, AND WHY IT CANNOT BE PINNED FROM HERE. Cycle 1 turns
# predicted dummy responses into classes with a named mixOmics distance, and the
# choice moves its number. Measured on the file this generator writes: the three
# mixOmics offers span 4.0 points at ncomp=2 and 1.3 at ncomp=3 over all 100
# predictors, and 11.3 and 12.0 points over the four morphometric ones alone.
# The awkward half of that is worth stating rather than leaving for someone to
# find: over 100 predictors the in-sample fit is so nearly separable that the
# assignment rule almost stops mattering, so the confound is SMALLER here than
# the p=4 figure usually quoted for it. Four points is still the size of an
# effect a reader would act on. Cycle 2 has NO SUCH ARGUMENT to
# match it with: MUVR2 classifies with its own internal PLS-DA, so there is no
# distance on this side at all. The remedy is one-sided, and worth saying
# plainly rather than implying
# the two numbers are computed the same way: cycle 1 must NAME its distance and
# must not pick the flattering one, and the check at the foot of this file
# reports what cycle 1's own output says it used. If the two disagree with
# CYCLE1_DISTANCE below, the headline comparison is confounded - fix cycle 1.
#
# USAGE, from the project ROOT on Bianca:
#   module load R_packages/4.3.1 && Rscript analysis/02_plsda_muvr2.R
#
# DEPENDENCIES. MUVR2, and only MUVR2 - it carries its OWN PLS (MUVR2:::pls,
# MUVR2:::plsda), so cycle 2 needs no mixOmics even though cycle 1 does. It
# earns the coupling by BEING the resampling design - nested inner/outer loops
# with selection in the inner loop, repeated - and hand-rolling that is where
# leakage gets written. THE TRANSFER TOOLING NEEDS NEITHER PACKAGE: nothing
# under src/ loads them, and a module load is not a prerequisite for the
# protocol. One consequence worth stating: the two cycles use different PLS
# implementations, so the gap between their numbers is a comparison of
# PROCEDURES, not a controlled ablation. Resubstitution-versus-rdCV dominates
# it, but it is not the only difference between the two fits.
#
# OUTPUT POLICY, the part to copy into your own project: results_sensitive/
# takes per-specimen anything, the model fit, and any breakdown with a stratum
# below small_cell (D19); results/ takes whole-cohort performance only. The
# dangerous failure is the quiet one - a per-specimen table in results/ is
# caught only if a code or a small count happens to be in it. Choosing the tree
# is the control; the gate is the backstop.
#
# BUDGET, AND IT IS OVER. 205 executable lines against a 150-line guide, plus
# rather more comment than code. Counted, not estimated, and stated here because
# an unstated overrun is how a file stops being auditable. Where it goes: six
# outputs across two trees, and WHICH TREE each one lands in is the subject being
# taught, so the comment saying why is the deliverable rather than the packaging;
# 50 of the 205 are the shareable text itself, prose this file has to author
# because no other file can; and the move to p=100 bought a predictor-
# discovery step and two properties (the M2 token, the changed bytes) that are
# now made true BY ASSERTION rather than by luck. Splitting it would put the
# results/ text in one file and the reason for its wording in another, which is
# the one thing this script must not do. Reviewed and accepted, not overlooked.
# =============================================================================

# --- constants ---------------------------------------------------------------
SPECIMENS_FILE <- file.path("data_raw", "specimens.tsv")
SENS_DIR       <- "results_sensitive"
SHARE_DIR      <- "results"
RDCV_SEED      <- 20260907L

MORPHOMETRIC <- c("Sepal.Length", "Sepal.Width", "Petal.Length", "Petal.Width")

# The noise block, discovered by prefix rather than listed, but its SIZE is a
# literal: a generator that stopped writing 96 noise columns would otherwise
# quietly turn this back into the p=4 run where selection does nothing, and the
# demonstration would be gone with every assertion still passing.
#
# THE PREFIX ITSELF IS LOAD-BEARING AND NOT COSMETIC (D15). The retained-variable
# line written to results/ carries these names, and the content gate's M2 rule
# reads "n" followed by an optional "=" or "_" and then digits as a count. A
# prefix of "n_" would therefore make every one of those lines a gate finding
# whose presence depends on WHICH variables the model happened to keep - a model
# outcome deciding a gate demonstration, which is precisely what D15 forbids.
# "noise_" cannot match. Verified against src/name_gate.R's pattern, not assumed.
NOISE_PREFIX <- "^noise_"
N_PREDICTORS <- 100L

# DELIBERATELY UNDERPOWERED - A DEMONSTRATION SETTING, NOT A RESULT SETTING, and
# the file says which it is because the reader cannot tell from the output. 3
# repetitions of a 5-outer/4-inner loop over 150x100 takes 8-11 seconds on the
# bench this was written on, and Bianca's shared login node will be slower - but
# it is seconds, not minutes, so nobody waits. What that costs was MEASURED at
# p=100 rather than asserted:
#   * the balanced error rate moves 0.033 between nRep 3 and nRep 10 at the seed
#     pinned below, and spans 0.180 to 0.207 across three seeds at nRep = 3.
#     That seed sits at the FAVOURABLE end of its own spread, so read the number
#     this script prints as one draw with two or three points of slack in it -
#     not as a point estimate, and certainly not as better than a neighbouring
#     seed's. Nothing here was chosen for the number it produced; the seed is the
#     one the scenario already used, and it is stated so that it can be changed.
#   * the retained SET is less stable still: 9, 17 and 12 variables over those
#     same three seeds, with pairwise Jaccard 0.53 to 0.75. What does NOT move is
#     the four morphometric columns - every run kept all four. Stable signal and
#     an unstable noise tail is the shape to expect, and it is the reason the
#     retained list is worth less than the error rate.
# nRep = 10 costs about 25 seconds here. For a RESULT, raise it until BOTH the
# estimate and the selection stop moving, and say in the paper that you did.
RDCV_REPETITIONS <- 3L
OUTER_SEGMENTS   <- 5L
INNER_SEGMENTS   <- 4L
VARIABLE_RATIO   <- 0.75

# small_cell as this project's sync.conf sets it, mirrored rather than read: an
# analysis script must not acquire a dependency on the transfer tooling.
SMALL_CELL_CONVENTION <- 5L

# THE COMPONENT CAP IS A CONSTANT ON PURPOSE (D15). tuning_note.txt must carry a
# count below small_cell or the M2 finding it demonstrates does not exist, and a
# demonstration that depends on what MUVR2 happens to select breaks the year the
# package or the data changes. Capping the search makes the property true by
# construction: every value MUVR2 can now return is below 5. At p=4 the cap was
# a formality - four predictors already cap PLS at four components - and at
# p=100 it is a REAL restriction on the search. Measured at this configuration
# MUVR2 returns 3 for the min model, so the cap is not binding and costs the
# demonstration nothing; a run that returned 4 would mean the search had been
# truncated and the number should not be read as a tuning outcome. The assertion
# below turns a future package that ignores compMax into a HALT rather than a
# silently dead lesson.
MAX_COMPONENTS <- 4L

# MUVR returns min/mid/max models. At p=4 all three kept all four predictors, so
# the choice was presentational; at p=100 they differ (9/12/17 retained here),
# and "min" is now a substantive choice - the most parsimonious of the three,
# and the one that makes the retained-noise count hardest to dismiss. Named
# rather than defaulted for that reason.
MODEL_SIZE <- "min"

# Two facts about CYCLE 1, mirrored rather than imported: cycle 2 must run with
# cycle 1's source absent - on Bianca it usually is, because analysis/ is
# populated one cycle at a time. Both are checked against cycle 1's own OUTPUT
# rather than trusted, so a drifted mirror shows up as a message and not as a
# quietly skipped check.
CYCLE1_DISTANCE     <- "max.dist"
CYCLE1_NOTE_OPENING <- "Component tuning."
KNOWN_DISTANCES     <- c("max.dist", "centroids.dist", "mahalanobis.dist")
CYCLE1_SUMMARY      <- file.path(SHARE_DIR, "model_summary.txt")
TUNING_NOTE         <- file.path(SHARE_DIR, "tuning_note.txt")

# --- helpers -----------------------------------------------------------------
# LF on disk on every platform: content identity here is sha256 of the RAW
# BYTES, so a CRLF from a text-mode connection is a different file.
.write_lf <- function(lines, path) {
  con <- file(path, open = "wb")
  on.exit(close(con), add = TRUE)
  writeLines(lines, con = con, sep = "\n")
}

.write_tsv_lf <- function(df, path)
  .write_lf(c(paste(names(df), collapse = "\t"),
              do.call(paste, c(lapply(df, as.character), list(sep = "\t")))), path)

.raw_bytes <- function(path) {
  n <- file.info(path)$size
  if (is.na(n)) NULL else readBin(path, "raw", n)
}

# The convention M2 is actually asking for: never write an exact count below
# small_cell into a travelling file, group size or event count alike. Applied at
# the producer, which is the half of the remedy that stops the identical finding
# returning at every exchange. Every count below that comes out of the MODEL goes
# through this, so that no gate finding anywhere can turn on what the model did.
fmt_count <- function(k)
  if (k < SMALL_CELL_CONVENTION) paste0("n<", SMALL_CELL_CONVENTION) else as.character(k)

# --- input, and the two ways it can be absent --------------------------------
if (!requireNamespace("MUVR2", quietly = TRUE))
  stop("HALT: MUVR2 is not available. On Bianca: module load R_packages/4.3.1")
if (!file.exists(SPECIMENS_FILE))
  stop("HALT: ", SPECIMENS_FILE, " not found. Run analysis/00_make_specimens.R first.")

specimens <- utils::read.delim(SPECIMENS_FILE, stringsAsFactors = FALSE,
                               check.names = FALSE)
# "Species" is capitalised because that is what 00_make_specimens.R writes -
# it keeps datasets::iris's own column name. Checked against the generator, not
# guessed; 01_plsda_mixomics.R asserts the same contract.
missing_cols <- setdiff(c("specimen", "site", "Species", MORPHOMETRIC), names(specimens))
# BLOCKING: continuing would mean guessing which column is the outcome.
if (length(missing_cols))
  stop("HALT: ", SPECIMENS_FILE, " lacks column(s): ", paste(missing_cols, collapse = ", "),
       ". The generator writes them; run analysis/00_make_specimens.R.")

noise_columns <- sort(grep(NOISE_PREFIX, names(specimens), value = TRUE))
PREDICTORS    <- c(MORPHOMETRIC, noise_columns)
# BLOCKING. See N_PREDICTORS: a shrunken noise block is a silently different
# demonstration, so it stops the run instead of producing a smaller one.
if (length(PREDICTORS) != N_PREDICTORS)
  stop("HALT: ", SPECIMENS_FILE, " offers ", length(PREDICTORS), " predictor column(s), ",
       "not ", N_PREDICTORS, ". The noise block this script needs is written by ",
       "analysis/00_make_specimens.R; regenerate it rather than fitting a smaller model.")

# --- the leakage boundary ----------------------------------------------------
# THE MATRIX HANDED TO MUVR2 IS UNSCALED, AND ITS NAME SAYS SO. scale = TRUE
# makes centering and unit-variance scaling a step INSIDE the resampling, and
# that is checkable rather than promised: MUVR2's outer loop fits on
# xIn <- X[!testIndex, ], MUVR2:::pls then does scale(x, center = TRUE,
# scale = TRUE) on THAT matrix alone, and MUVR2:::predict.plsdaMUVR transforms
# the held-out rows with the training fit's own attr "scaled:center" and
# "scaled:scale". So no held-out specimen contributes to the mean or SD used to
# score it. Scaling the matrix here instead would hand it exactly that - the
# second of cycle 1's two optimisms. THE SAME BOUNDARY CARRIES THE SELECTION:
# variables are eliminated in the INNER loop, on training rows only, which is
# why the retained set below costs the reported error rate nothing. Ranking all
# 100 columns once, here, and then resampling the survivors is the classic
# version of this mistake and it is not what this does. Two limits before
# reusing this: the guarantee is specific to method = "PLS" (for "ANN" and "SVM"
# MUVR2 scales the whole matrix once, up front, before any split), and ID names
# the resampling unit - one specimen per row here, but repeated measures on one
# subject need the subject id or the folds leak across it.
predictor_matrix_unscaled <- as.matrix(specimens[, PREDICTORS])
outcome <- factor(specimens$Species)

# BLOCKING. A metadata column that reached PREDICTORS would coerce the whole
# matrix to character, and a non-finite cell would be silently dropped or
# imputed by something downstream. One check covers both.
stopifnot(is.numeric(predictor_matrix_unscaled), all(is.finite(predictor_matrix_unscaled)))

# Scoped seed. The stream is captured here and put back at the very end, so
# sourcing this from a session leaves it as it was. parallel = FALSE because
# this runs on a login node.
.rng_before <- if (exists(".Random.seed", envir = globalenv()))
  get(".Random.seed", envir = globalenv()) else NULL
set.seed(RDCV_SEED)

rdcv_fit <- MUVR2::MUVR2(
  X = predictor_matrix_unscaled, Y = outcome, ID = seq_len(nrow(specimens)),
  scale = TRUE, nRep = RDCV_REPETITIONS, nOuter = OUTER_SEGMENTS,
  nInner = INNER_SEGMENTS, varRatio = VARIABLE_RATIO, DA = TRUE,
  fitness = "MISS", method = "PLS", parallel = FALSE,
  methParam = MUVR2::customParams(method = "PLS", compMax = MAX_COMPONENTS))

# --- assertions --------------------------------------------------------------
# BLOCKING, and it reads only constants so it cannot fail on data: this is what
# guarantees the tuning note carries a count the M2 rule will see.
stopifnot(MAX_COMPONENTS < SMALL_CELL_CONVENTION)

# BLOCKING. MUVR2 rewrites its row names ("1_ID1", ...), so the per-specimen
# tables below are joined by ROW POSITION. If that order ever stops matching the
# input, every misclassified specimen is attributed to the wrong flower - a
# wrong answer that looks entirely normal. Check it; do not trust it.
row_index <- suppressWarnings(as.integer(sub("_.*$", "", rownames(rdcv_fit$yClass))))
stopifnot(identical(row_index, seq_len(nrow(specimens))))

# BLOCKING. A future MUVR2 that ignores compMax must stop the run loudly rather
# than write a number no gate flags.
retained_components <- as.integer(rdcv_fit$nComp[[MODEL_SIZE]])
stopifnot(retained_components >= 1L, retained_components <= MAX_COMPONENTS)

# --- named objects at each boundary ------------------------------------------
cv_predicted_class <- rdcv_fit$yClass[[MODEL_SIZE]]  # out-of-fold, per specimen
correct            <- cv_predicted_class == outcome
n_misclassified    <- sum(!correct)
balanced_error     <- as.numeric(rdcv_fit$ber[[MODEL_SIZE]])

# The retained set, in MUVR2's own rank order. getVIRank() is the documented
# accessor; the assertion ties its length to the nVar the object reports, so the
# two cannot drift apart and leave the count in results/ describing a different
# table from the one that produced it.
retained          <- MUVR2::getVIRank(rdcv_fit, model = MODEL_SIZE)
retained_names    <- as.character(retained$name)
n_retained        <- length(retained_names)
n_retained_noise  <- sum(grepl(NOISE_PREFIX, retained_names))
stopifnot(n_retained == as.integer(rdcv_fit$nVar[[MODEL_SIZE]]),   # BLOCKING
          all(retained_names %in% PREDICTORS))

site_performance <- do.call(rbind, lapply(split(correct, specimens$site),
  function(v) data.frame(n = length(v), n_correct = sum(v),
                         accuracy = sprintf("%.3f", mean(v)), stringsAsFactors = FALSE)))
site_performance <- data.frame(site = rownames(site_performance), site_performance,
                               stringsAsFactors = FALSE, row.names = NULL)
smallest_stratum <- min(site_performance$n)

# DIAGNOSTIC, all three: numbers on the Bianca console, never blocking. A stratum
# below small_cell is the REASON the breakdown is individual-level output, not a
# fault to stop on - and a reader who cannot see it cannot audit the choice. The
# retained-noise line is the one an operator should read out loud.
cat(sprintf("diagnostic: retained components = %d (cap %d, small_cell %d)\n",
            retained_components, MAX_COMPONENTS, SMALL_CELL_CONVENTION))
cat(sprintf("diagnostic: %d of %d misclassified; smallest site stratum n = %d%s\n",
            n_misclassified, nrow(specimens), smallest_stratum,
            if (smallest_stratum < SMALL_CELL_CONVENTION)
              " -- below small_cell, so the breakdown stays sensitive" else ""))
cat(sprintf("diagnostic: %d of %d predictors retained; %d of them are noise columns\n",
            n_retained, length(PREDICTORS), n_retained_noise))

# --- results_sensitive/ : never travels --------------------------------------
dir.create(SENS_DIR, showWarnings = FALSE, recursive = TRUE)
dir.create(SHARE_DIR, showWarnings = FALSE, recursive = TRUE)

# Straight here, not to results/ and then moved: cycle 1's denylist finding
# fixed at the producer, so the fit never enters a tracked tree at all.
saveRDS(rdcv_fit, file.path(SENS_DIR, "muvr2_rdcv_fit.rds"))

# One point per specimen, labelled with the specimen code. A figure like this is
# individual-level output whatever its file name says, which is exactly why the
# tree matters more than the gate.
#
# "swimlane" IS A DESCRIPTION OF THE PICTURE, NOT A FUNCTION NAME. MUVR2 0.1.0
# exports no swimlane(); the per-specimen plot is plotMV(), and plotStability()
# and plotVIRank() are the other two worth knowing. The file name is kept because
# the scenario's text refers to it, and this comment exists so that nobody goes
# looking through MUVR2's index for a function that was never there.
grDevices::png(file.path(SENS_DIR, "muvr2_swimlane.png"),
               width = 1600, height = 1000, res = 150)
MUVR2::plotMV(rdcv_fit, model = MODEL_SIZE, sampLabels = specimens$specimen)
# invisible(): at top level dev.off() AUTOPRINTS its return, so an unwrapped call
# emits "null device / 1" between this script's own diagnostics, where it reads as
# an error report. Nothing is wrong; the device closed normally.
invisible(grDevices::dev.off())

.write_tsv_lf(data.frame(
  specimen  = specimens$specimen[!correct],
  site      = specimens$site[!correct],
  observed  = as.character(outcome[!correct]),
  predicted = as.character(cv_predicted_class[!correct]),
  stringsAsFactors = FALSE), file.path(SENS_DIR, "misclassified_specimens.tsv"))

# D19: stratified below small_cell, so it lives HERE and results/ gets no
# per-site table at all. Not a rename - renaming clears both gates with the
# disclosure fully intact, which is the trap and not the fix.
.write_tsv_lf(site_performance, file.path(SENS_DIR, "site_performance.tsv"))

# --- results/ : gated, may travel --------------------------------------------
# The retained set goes in HERE rather than into a seventh file, and it belongs
# in the shareable tree: a variable name is a feature label, not a specimen. Both
# counts go through fmt_count() even though neither is a group size, because both
# ARE model outcomes - and a bare "4" from a run that happened to keep four
# variables would create a gate finding out of a model result (D15).
.write_lf(c(
  "Repeated double cross-validated PLS-DA (MUVR2).",
  sprintf("Specimens: %d.  Predictors: %d.  Classes: %d.",
          nrow(specimens), length(PREDICTORS), nlevels(outcome)),
  "",
  sprintf("Balanced error rate (rdCV): %.3f", balanced_error),
  sprintf("Classification rate (rdCV): %.3f", mean(correct)),
  sprintf("Misclassified specimens: %s", fmt_count(n_misclassified)),
  "",
  sprintf("Variables retained by the '%s' model: %s of %d, of which %s are pure noise.",
          MODEL_SIZE, fmt_count(n_retained), length(PREDICTORS),
          fmt_count(n_retained_noise)),
  paste("Retained, in rank order:", paste(retained_names, collapse = ", ")),
  "",
  "The noise columns are drawn independently of Species by the generator, so they",
  "cannot carry signal: their retention measures how much a selection procedure",
  "picks up from nothing at this sample size. It is not a finding about flowers",
  "and must not be reported as one. The error rate above is unaffected - the",
  "selection happens inside the resampling, so its cost is already priced in.",
  "",
  "Out-of-sample: no prediction above came from a model that had seen the",
  "specimen it scored, the scaling was fitted inside the resampling, and so was",
  "the variable selection. That removes tuning-and-selection optimism. It says",
  "nothing about a different cohort, site or year - resampling cannot see that.",
  "",
  "Compare results/model_summary.txt from cycle 1: a resubstitution rate from a",
  "single fit that saw every row and every column, under a named class-assignment",
  "rule this script has no equivalent of. The difference is mostly that optimism,",
  "but it is a comparison of procedures rather than a controlled ablation.",
  "",
  "Whole cohort only; the per-site breakdown stays in results_sensitive/ (D19)."),
  file.path(SHARE_DIR, "rdcv_performance.txt"))

# REGENERATED ON PURPOSE, overwriting cycle 1's file - which is why this script
# runs after 01_. The count goes in as a literal because it is a model
# dimension, not a count of people: it is the one number here that fmt_count
# must NOT be applied to, and that is what makes it an override case rather than
# a rewording. Expect postrun to report cycle 1's override as STALE.
tuning_note_lines <- c(
  "Component tuning under repeated double cross-validation (MUVR2).",
  "",
  "The number of components is chosen inside each inner loop, on training rows",
  "only, jointly with the variable selection; the count below is what MUVR2",
  "returned for the run as a whole.",
  sprintf("The returned model retains n=%d components.", retained_components),
  "",
  "That is a model dimension, not a group size. No specimen is described by it",
  "and no rewording makes it go away, which is why it is the genuine override",
  "case rather than a wording fix.",
  "",
  "These are not cycle 1's bytes: the note describes a different tuning",
  "procedure, chosen under resampling rather than read off a scree plot, and",
  "over 100 candidate predictors rather than 4. The override written in cycle 1",
  "is pinned to the cycle 1 hash, so it no longer applies and postrun reports it",
  "as reviewed against different bytes. That is the pin working, and it works",
  "whatever number MUVR2 returned.")

# BLOCKING, and BOTH halves of the demonstration are made true here rather than
# left to luck. (1) The token the content gate reads must actually be in the
# bytes: assert the rendered "n=<k>" is present AND that k is below small_cell,
# so a future refactor that reworded the line into "3 components" would HALT
# instead of quietly retiring the M2 finding and the override case with it.
if (!any(grepl(sprintf("n=%d", retained_components), tuning_note_lines, fixed = TRUE)) ||
    retained_components >= SMALL_CELL_CONVENTION)
  stop("HALT: tuning_note.txt would not carry a sub-small_cell 'n=<k>' token, so the ",
       "content:M2 finding this file exists to demonstrate would not fire. Components ",
       "returned: ", retained_components, "; small_cell: ", SMALL_CELL_CONVENTION, ".")

# (2) The bytes must DIFFER from cycle 1's, or there is no stale override to
# demonstrate: postrun would find the pinned hash still matching and report
# nothing at all. The property is made true BY CONSTRUCTION rather than checked
# after the fact - a different opening line is already a different file, whatever
# number MUVR2 returned and whether or not cycle 1's output is on this host - and
# then the mirror itself is checked against cycle 1's real bytes when they are
# here. Doing it in that order is what makes a SECOND run of 02_ safe: the note
# already on disk is then cycle 2's own, identical bytes are correct, and a check
# that only compared bytes would refuse a re-run for no reason.
prev_note_bytes <- if (file.exists(TUNING_NOTE)) .raw_bytes(TUNING_NOTE) else NULL
prev_is_cycle1  <- !is.null(prev_note_bytes) &&
  identical(strsplit(rawToChar(prev_note_bytes), "\n", fixed = TRUE)[[1]][1],
            CYCLE1_NOTE_OPENING)
if (identical(tuning_note_lines[1], CYCLE1_NOTE_OPENING))
  stop("HALT: this note now opens with cycle 1's own first line, so nothing here ",
       "guarantees the regenerated bytes differ from cycle 1's. The cycle 1 override ",
       "could still match its pinned hash and the stale-override demonstration would ",
       "vanish. Reword the opening line.")

.write_lf(tuning_note_lines, TUNING_NOTE)

if (prev_is_cycle1 && identical(prev_note_bytes, .raw_bytes(TUNING_NOTE)))
  stop("HALT: the regenerated ", TUNING_NOTE, " is byte-identical to cycle 1's, so the ",
       "cycle 1 override still matches its pinned hash and nothing goes stale.")
if (!is.null(prev_note_bytes) && !prev_is_cycle1)
  cat("diagnostic: the note already here did not open as cycle 1's, so this is a",
      " re-run of 02_ (or cycle 1's wording moved) and the byte change was not",
      " checked against cycle 1's own file\n", sep = "")

cat("wrote, and it never travels:\n",
    paste0("   ", file.path(SENS_DIR, c("muvr2_rdcv_fit.rds", "muvr2_swimlane.png",
                                        "misclassified_specimens.tsv",
                                        "site_performance.tsv")), collapse = "\n"),
    "\nwrote, and it is gated:\n",
    paste0("   ", file.path(SHARE_DIR, c("rdcv_performance.txt", "tuning_note.txt")),
           collapse = "\n"), "\n", sep = "")

# --- the distance confound, checked rather than asserted ---------------------
# DIAGNOSTIC, deliberately not blocking, and the reason is not squeamishness:
# there is nothing cycle 2 could do about a disagreement. The distance is cycle
# 1's argument, this script does not use one, and halting here would also break
# a standalone run of cycle 2 in a tree where cycle 1 has not been run. So it
# reports, loudly, and the operator fixes 01_plsda_mixomics.R. It looks for the
# distance NAME anywhere in cycle 1's summary rather than parsing a sentence, so
# rewording that file does not silently turn the check off.
cycle1_says <- if (!file.exists(CYCLE1_SUMMARY)) NULL else {
  txt <- paste(readLines(CYCLE1_SUMMARY, warn = FALSE), collapse = "\n")
  KNOWN_DISTANCES[vapply(KNOWN_DISTANCES, function(d) grepl(d, txt, fixed = TRUE),
                         logical(1))]
}
cat(if (is.null(cycle1_says))
      sprintf("diagnostic: %s absent, so cycle 1's rule is unchecked (assumed %s)\n",
              CYCLE1_SUMMARY, CYCLE1_DISTANCE)
    else if (identical(cycle1_says, CYCLE1_DISTANCE))
      sprintf("diagnostic: cycle 1's summary names %s, as this script expects\n",
              CYCLE1_DISTANCE)
    else
      sprintf(paste0("WARNING: cycle 1's summary names '%s', not the expected '%s'. The",
                     " gap between the two cycles is then confounded by a display",
                     " choice; fix 01_plsda_mixomics.R, not this file.\n"),
              if (length(cycle1_says)) paste(cycle1_says, collapse = "/")
                else "no distance at all", CYCLE1_DISTANCE))

# Put the RNG stream back. Here and not in an on.exit(): a TOP-LEVEL on.exit()
# does not fire under source() - measured, not assumed - so it would have been a
# comment claiming a protection that is not there. The limit of doing it here is
# that an error above leaves the stream advanced, which is the honest trade.
#
# THE SECOND BRANCH IS NOT SYMMETRY FOR ITS OWN SAKE. A session that had drawn no
# random number has NO .Random.seed, and set.seed() above creates one; restoring
# only in the non-NULL case therefore left this script's seed behind in a session
# that started without one, so the next unseeded draw anywhere in that session
# was determined by this file. Measured, not reasoned about: sourcing this into a
# clean session used to leave .Random.seed present. "Leaves it as it was" has to
# include the case where it was nothing.
if (!is.null(.rng_before)) {
  assign(".Random.seed", .rng_before, envir = globalenv())
} else if (exists(".Random.seed", envir = globalenv())) {
  rm(".Random.seed", envir = globalenv())
}
