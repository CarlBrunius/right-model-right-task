#!/usr/bin/env Rscript
# =============================================================================
# scenario/iris/cycle1/00_make_specimens.R -- the iris scenario, PRE-analysis.
#
# Writes exactly one file, data_raw/specimens.tsv: the 150 datasets::iris rows
# with a synthetic specimen code, a synthetic site label and 96 synthetic pure-
# noise predictors attached, giving 150 x 100 predictors. It runs on Bianca and
# produces no result of any kind. Hence 00 and not 01 -- it stands in for the
# step where source data ARRIVES, and nothing downstream depends on it having
# been an analytical choice.
#
# ESTIMAND: none. This script estimates nothing and supports no claim -- it is a
# data simulator, and saying so plainly is the point rather than a formality:
# every number the rest of the scenario prints is computed from data invented
# here, so none of it is evidence about irises, about sites, or about anything.
#
# USAGE (on Bianca, from the project root)
#   Rscript analysis/00_make_specimens.R
#
# WHERE IT WRITES, AND WHY THE PROTOCOL CARES
#   data_raw/ is a sensitive_dir: OUTSIDE track_dirs, so it is never hashed into
#   a baseline, never bundled and never named in a manifest or a wharf listing,
#   and it is gitignored. Nothing written here can travel -- which is what makes
#   it the right home for source data.
#   It also decides this host's ROLE (D18): the sensitive-tree owner, the only
#   host that may author the baseline and pack an outbound review bundle, is
#   whichever host has a NON-EMPTY sensitive tree. Writing this one file is what
#   makes Bianca that host; nothing else in cycle 1 does, and `postrun.R --pack`
#   has no --bootstrap escape, so until it exists the return leg refuses.
#
# SIZE: 115 lines of code and the rest rationale, over the 150-line budget on
# purpose. What this file decides is disclosure control and what the scenario is
# able to demonstrate, not computation, and the reasons are the part a reviewer
# must check; splitting 115 lines of code into helpers would move that burden
# rather than reduce it. The noise-column block below is the largest single
# rationale here because it is the one choice that changes what the whole
# scenario can teach -- and its numbers are checkable, which is the point.
# =============================================================================

# --- dependencies -------------------------------------------------------------
# NONE, and the absence is the demonstration rather than an accident: base R
# 3.6.0, no `module load`. If the step producing the scenario's data needed a
# package, a reader would conclude the protocol needs one too, and carry that
# false belief into a project where it costs them a day. rnorm() below lives in
# stats and datasets::iris in datasets -- both ship with R and are on the search
# path of a bare session, so neither is an exception to the line above.

# --- constants ----------------------------------------------------------------
OUT_DIR    <- "data_raw"      # a sensitive_dir: untracked, gitignored, never sent
OUT_FILE   <- "specimens.tsv"
ROOT_MARK  <- "sync.conf"     # the file that identifies the project root
SEED       <- 20260907L       # D16: the seed is part of the scenario's contract
CODE_PREF  <- "IRIS-SPC-"     # + a zero-padded four-digit serial, 1 to 150
MEASURES   <- c("Sepal.Length", "Sepal.Width", "Petal.Length", "Petal.Width")
DECIMALS   <- 1L              # iris is recorded to 0.1 cm; invent no further digits
SMALL_SITE <- "C"

# THE 96 NOISE COLUMNS ARE THE DEMONSTRATION, NOT PADDING.
#
# The scenario's central claim is that cycle 1's in-sample accuracy is
# optimistic and that cycle 2's repeated double cross-validation shows by how
# much. ON THE FOUR MORPHOMETRIC COLUMNS ALONE THAT CLAIM IS FALSE. Measured on
# this file with the noise columns dropped: resubstitution 0.8133, rdCV 0.8000
# -- a gap of 1.3 points, which is two flowers. That is inside what a change of
# seed moves and it can come out the wrong way round. Four strong predictors
# over 150 rows leave a model nothing to overfit, so cycle 2 has nothing to
# reveal and the reader is asked to take the lesson on faith.
#
# With all 100 columns the same comparison gives 0.9333 against 0.8200, a gap of
# 11.3 points. n = 150 with 100 columns of which four carry signal IS the regime
# an omics audience works in, and the gap now exceeds the seed-to-seed wobble.
#
# THE CONFIGURATION IS PART OF THE NUMBER, so it is stated rather than implied.
# Both figures come from this file, scored with mixOmics::plsda(ncomp = 2,
# scale = TRUE) under max.dist and MUVR2's min model at nRep = 3, nOuter = 5,
# nInner = 4, compMax = 4 -- what cycles 1 and 2 carry today. At ncomp = 3 the
# same file gives 0.9867 against 0.8200; and at p = 4, ncomp = 2, swapping
# max.dist for mahalanobis.dist moves resubstitution from 0.8133 to 0.9267, so
# 11.3 points of apparent optimism are available from a DISPLAY choice alone.
# Change either cycle's ncomp or its distance and these figures are stale --
# and the comparison is only honest while both cycles are scored the same way.
#
# BY CONSTRUCTION these columns carry no species information: N(0, 1), drawn
# without reference to Species. That is the pedagogical payload, because it is
# what lets the downstream lesson skip the statistical argument entirely.
# Measured on this file, MUVR2's min model retains 9 of the 100 columns and FIVE
# OF THE NINE ARE NOISE; at p = 4 it retained 4 of 4, which is not a selection
# at all. Nobody has to INFER that those five are spurious -- there was nothing
# in them to find. (Cycle 1's VIP ranking is the milder form of the same point.
# On this seed the four real columns do come out on top; the noise columns
# behind them still carry VIP scores a reader would not dismiss on sight.)
#
# THIS DOES NOT TOUCH D15. No gate demonstration reads these columns. The M2
# findings downstream fire from SITE_BY_SPECIES -- constructed sizes, fixed
# above -- and from constructed component counts, never from how a model behaves
# on the noise. Delete every noise column and the scenario would stop teaching
# anything about optimism while every gate demonstration still fired unchanged.
N_NOISE      <- 96L           # + the 4 measures = 100 predictors
NOISE_PREFIX <- "noise_"      # + a zero-padded three-digit serial, 1 to N_NOISE

# Rounded, and the ROUNDED VALUE IS THE DATUM -- the file is the source of
# truth here, not the generator's RNG. Printing a double at full precision costs
# 17 significant figures and leaves the last of them to the platform's C
# library, and content identity in this protocol is the sha256 of raw bytes: an
# unrounded column is the one thing in this file that could plausibly hash
# differently on Bianca than on a workstation. Three decimals is far more
# resolution than N(0, 1) nuisance columns need -- the morphometric columns
# carry one -- and it costs 93,592 bytes for the noise block against the 261,443
# full precision would spend, holding the whole file to 100,824 bytes. Measured,
# not estimated; the write step below prints the size on every run.
NOISE_DECIMALS <- 3L

# The site-by-species allocation is FIXED, not drawn. Two reasons, both binding:
#
#  * COLUMN C HOLDS THREE (D15). The M2 demonstrations downstream must fire from
#    how the data was built, never from how a model happened to behave: one that
#    stops demonstrating when PLS-DA misclassifies a different number of flowers
#    is worse than no demonstration at all.
#  * SITE MUST NOT BECOME A PREDICTOR. Drawn at random, site would carry species
#    signal by chance, and site C -- three rows -- could easily come out all one
#    species, making the label informative and quietly changing what the file
#    discloses. A fixed table keeps every cell within one specimen of its
#    proportional share and makes site C exactly one of each species, so it
#    carries no species information at all; only WHICH flower lands where is
#    left to chance. The 20/19 row is arbitrary -- the two sets of margins
#    cannot both be met by three identical rows.
SITE_BY_SPECIES <- rbind(
  setosa     = c(A = 21L, B = 18L, C = 1L, D = 10L),
  versicolor = c(A = 21L, B = 18L, C = 1L, D = 10L),
  virginica  = c(A = 20L, B = 19L, C = 1L, D = 10L))
SITE_SIZES <- colSums(SITE_BY_SPECIES)   # 62, 55, 3, 30 -- and they sum to 150

# --- failure states -----------------------------------------------------------
# 1. data_raw/ absent               -> created. The normal first run, not a failure.
# 2. data_raw/specimens.tsv present -> overwritten. Safe only because the script is
#    deterministic (D16): the rerun reproduces the same bytes, so the overwrite is
#    a no-op anyone can verify rather than a silent edit.
# 3. THE DANGEROUS ONE: data_raw/ holding anything else. This tree stands in for
#    regulated source data as it arrives, and source data is the one thing that
#    cannot be regenerated -- while no path distinguishes a scenario tree from a
#    real one. So the script HALTs rather than write into an occupied tree.
# 4. Run anywhere but the project root -> HALT, or it silently creates an
#    untracked, UN-gitignored tree of regulated-looking data where nobody looks.

# The body is a function only so on.exit() has a frame to fire in -- at top level
# on.exit is silently a no-op (verified), and the RNG restore below is the whole
# reason this script is safe to source.
make_specimens <- function() {

  blocking <- function(ok, msg) if (!isTRUE(ok)) stop("HALT: ", msg, call. = FALSE)

  # The seed is scoped, not set. This script may be sourced into a live session,
  # and one that leaves its seed behind makes every later draw in that session
  # look reproducible when it is not. Restored whatever happens, a HALT included.
  prior_seed <- if (exists(".Random.seed", envir = globalenv(), inherits = FALSE))
    get(".Random.seed", envir = globalenv()) else NULL
  on.exit({
    if (is.null(prior_seed)) {
      if (exists(".Random.seed", envir = globalenv(), inherits = FALSE))
        rm(".Random.seed", envir = globalenv())
    } else assign(".Random.seed", prior_seed, envir = globalenv())
  }, add = TRUE)

  # The generator is pinned alongside the seed. R 3.6.0 changed the default
  # sample kind, so "same seed" only means "same data" once the kind is stated --
  # a session that selected the old kind for backwards compatibility would
  # otherwise produce different specimens with no warning at all.
  set.seed(SEED, kind = "Mersenne-Twister", sample.kind = "Rejection")

  blocking(file.exists(ROOT_MARK), paste0(
    "no ", ROOT_MARK, " here, so this is not the project root. Refusing to create",
    " a sensitive tree under ", getwd()))
  if (!dir.exists(OUT_DIR)) dir.create(OUT_DIR, recursive = TRUE)
  blocking(dir.exists(OUT_DIR), paste0("could not create ", OUT_DIR))

  # Counted, not named: a file name in a sensitive tree discloses, and the house
  # rule is that anything withheld for its name is reported as a number.
  occupants <- setdiff(list.files(OUT_DIR, all.files = TRUE, no.. = TRUE), OUT_FILE)
  blocking(length(occupants) == 0L, paste0(
    OUT_DIR, "/ already holds ", length(occupants), " other file(s). This tree is",
    " where source data lands and source data cannot be regenerated, so this",
    " script will not write into it. Empty it deliberately, or run elsewhere."))

  # --- boundary 1: the source rows, untouched ---------------------------------
  # Columns 3 to 6 and the last column are datasets::iris row for row and column
  # for column, so the file can still be diffed against the source. Nothing is
  # filtered, reordered or rescaled; everything else in the table is invented
  # here -- the specimen code, the site label, and the 96 noise columns, which
  # sit between the measurements and Species so that all 100 predictors form one
  # contiguous block and the outcome stays last.
  source_rows <- datasets::iris
  species     <- as.character(source_rows$Species)

  # --- boundary 2: the specimen codes -----------------------------------------
  # Serials are dealt in SHUFFLED order. The source rows are grouped by species,
  # so a serial assigned in sequence would encode species: the code becomes a
  # covariate, and a per-specimen table then discloses more than its columns
  # admit to.
  specimen <- sprintf("%s%04d", CODE_PREF, sample(nrow(source_rows)))

  # --- boundary 3: the site labels --------------------------------------------
  # Dealt WITHIN species, so the fixed table above is realised exactly and the
  # only thing chance decides is which flower goes where.
  site <- character(nrow(source_rows))
  for (sp in rownames(SITE_BY_SPECIES)) {
    site[sample(which(species == sp))] <-
      rep(colnames(SITE_BY_SPECIES), times = SITE_BY_SPECIES[sp, ])
  }

  # --- boundary 4: the noise predictors ---------------------------------------
  # DRAWN LAST, AND THAT ORDER IS LOAD-BEARING. sample() and rnorm() consume one
  # stream, so a draw inserted anywhere above re-deals every specimen code and
  # every site label. Measured, that is worse than it sounds: the site TALLY
  # survives untouched -- it is fixed by the table above, so 62/55/3/30 comes out
  # either way -- and every assertion in this script is about counts, so nothing
  # fails. What silently changes is WHICH flower carries which code and WHICH
  # three flowers land in the small site, and anything downstream keyed to a
  # named specimen moves under it without a word. Appending here leaves
  # boundaries 2 and 3 emitting the bytes they emitted before these columns
  # existed; that was verified by diffing both columns against a pre-noise run.
  noise_draw <- matrix(rnorm(nrow(source_rows) * N_NOISE),
                       nrow = nrow(source_rows), ncol = N_NOISE)
  colnames(noise_draw) <- sprintf("%s%03d", NOISE_PREFIX, seq_len(N_NOISE))

  # --- boundary 5: the table exactly as it will be written --------------------
  # Measurements are formatted here rather than left to the writer: converting a
  # double to text depends on options(digits), and a scenario whose bytes move
  # with a session option is not the deterministic one D16 promises.
  specimens <- data.frame(specimen = specimen, site = site, stringsAsFactors = FALSE)
  for (m in MEASURES)
    specimens[[m]] <- sprintf(paste0("%.", DECIMALS, "f"), source_rows[[m]])
  for (j in seq_len(N_NOISE))
    specimens[[colnames(noise_draw)[j]]] <-
      sprintf(paste0("%.", NOISE_DECIMALS, "f"), noise_draw[, j])
  specimens$Species <- species

  # --- assertions: BLOCKING ---------------------------------------------------
  # Each of these is something a later gate demonstration rests on, so a failure
  # must stop the run rather than leave a table that merely looks right.
  site_n <- table(specimens$site)
  blocking(nrow(specimens) == sum(SITE_BY_SPECIES),
           "not 150 rows -- datasets::iris is not what this script assumes")
  blocking(identical(as.integer(site_n[names(SITE_SIZES)]), as.integer(SITE_SIZES)),
           "the realised site sizes do not match the fixed allocation")
  blocking(site_n[[SMALL_SITE]] == SITE_SIZES[[SMALL_SITE]] &&
             SITE_SIZES[[SMALL_SITE]] == 3L,
           "site C does not hold exactly three specimens -- D15 depends on it")
  blocking(all(rowSums(SITE_BY_SPECIES) == 50L),
           "the allocation does not preserve the 50-per-species margins")
  blocking(anyDuplicated(specimens$specimen) == 0L, "specimen codes are not unique")
  blocking(!any(is.na(unlist(specimens, use.names = FALSE))),
           "the table carries NA -- iris is complete, so this means a bug here")
  predictor_cols <- c(MEASURES, colnames(noise_draw))
  # Checked against the RESERVED NAMES, not against the assembled table: `[[<-`
  # OVERWRITES a column of the same name rather than duplicating it, so a
  # collision leaves names(specimens) perfectly unique and destroys a column
  # instead. anyDuplicated() on the table would be a check that cannot fail.
  blocking(!any(colnames(noise_draw) %in%
                  c("specimen", "site", MEASURES, "Species")), paste0(
    "a noise column name collides with a real column, which would silently",
    " overwrite it rather than duplicate it"))
  blocking(sum(names(specimens) %in% predictor_cols) == 100L, paste0(
    "the table carries ", sum(names(specimens) %in% predictor_cols),
    " predictor columns, not 100. The literal is deliberate: change N_NOISE and",
    " this stops the run, because p is what the optimism lesson rests on"))
  blocking(all(is.finite(noise_draw)), paste0(
    "a noise draw is not finite. It is checked as a number, before formatting,",
    " because sprintf renders NA, NaN and Inf as text that the is.na() check",
    " above reads as ordinary data -- the bad column would then surface in",
    " cycle 1, in a script that did not create it"))

  # --- assertions: DIAGNOSTIC -------------------------------------------------
  # Reported, not enforced. "Site is balanced across species" is a claim a reader
  # should be able to check rather than take, and whole flowers cannot meet both
  # margins exactly -- so the honest statement is how far off the worst cell is.
  expected <- outer(rowSums(SITE_BY_SPECIES), SITE_SIZES) / sum(SITE_BY_SPECIES)
  cat(sprintf(
    "diagnostic  site x species: worst cell is %.3f specimen(s) from proportional\n",
    max(abs(SITE_BY_SPECIES - expected))))

  # "The noise columns are unrelated to Species" is REPORTED, NOT ENFORCED, and
  # the choice is not a soft one. Independence holds in EXPECTATION only: with 96
  # columns over 150 rows the largest eta-squared by chance runs several times
  # the per-column average, and that excess is exactly what cycle 1 is about to
  # mistake for signal. Blocking on a threshold would halt the run on an unlucky
  # but perfectly valid seed -- and, worse, choosing a seed until no noise column
  # looked associated would be screening out the optimism this file exists to
  # create, quietly, in the one place nobody would look for it. So the honest
  # form is a number: the observed worst case, next to what independent columns
  # give in expectation, for the reader to judge.
  grand_ss <- colSums((noise_draw -
                         rep(colMeans(noise_draw), each = nrow(noise_draw)))^2)
  within_ss <- 0
  for (sp in rownames(SITE_BY_SPECIES)) {
    block <- noise_draw[species == sp, , drop = FALSE]
    within_ss <- within_ss +
      colSums((block - rep(colMeans(block), each = nrow(block)))^2)
  }
  eta_sq <- 1 - within_ss / grand_ss
  cat(sprintf(paste0(
    "diagnostic  noise x species: largest eta^2 over %d columns is %.4f;",
    " independent columns average %.4f\n"),
    N_NOISE, max(eta_sq),
    (nrow(SITE_BY_SPECIES) - 1) / (nrow(noise_draw) - 1)))

  # --- write ------------------------------------------------------------------
  # A BINARY connection, because content identity in this protocol is the sha256
  # of raw bytes: a CRLF written here would hash differently from the same table
  # written on Bianca, and "same data, different hash" is the confusing failure.
  out_path <- file.path(OUT_DIR, OUT_FILE)
  lines <- c(paste(names(specimens), collapse = "\t"),
             do.call(paste, c(unname(as.list(specimens)), list(sep = "\t"))))
  con <- file(out_path, open = "wb")
  on.exit(try(close(con), silent = TRUE), add = TRUE)  # also closed on a HALT
  writeBin(charToRaw(paste0(paste(lines, collapse = "\n"), "\n")), con)
  close(con)

  blocking(file.exists(out_path), paste0("nothing was written to ", out_path))
  cat(sprintf("diagnostic  wrote %d rows, %d bytes to %s\n",
              nrow(specimens), file.info(out_path)$size, out_path))
  cat("This host now owns a non-empty sensitive tree, so it may author the",
      "baseline and pack a review bundle (D18).\n")
  invisible(out_path)
}

invisible(make_specimens())
