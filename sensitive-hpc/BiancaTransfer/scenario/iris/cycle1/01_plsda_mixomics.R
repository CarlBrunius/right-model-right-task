# =============================================================================
# scenario/iris/cycle1/01_plsda_mixomics.R — cycle 1 of the iris scenario: the
# NAIVE fit. Synthetic data, illustrative only, supports no scientific claim.
#
# ESTIMAND, IN ONE SENTENCE, AND IT IS A SENTENCE ABOUT WHAT THIS IS NOT.
# The accuracy this script writes is the proportion of the same 150 specimens the
# model was fitted on that it re-classifies correctly — a resubstitution figure,
# and therefore an estimate of NOTHING: not of accuracy on a new specimen, not at
# a new site, not of anything a reader would want to quote. Every row was used to
# fit the model that scores it, and the centring and unit-variance scaling saw
# every row as well, so two distinct optimism sources are baked in. Cycle 2
# (02_plsda_muvr2.R) replaces both with repeated double cross-validation, which
# holds out what it scores. The gap between the two cycles is the lesson; it is
# not a defect to fix here.
#
# THE FIT USES ALL 100 PREDICTORS — the four measurements AND the 96 pure-noise
# columns 00_make_specimens.R draws — and that is deliberate, because it is what
# gives those two optimisms something to bite on. Measured on this file, at the
# configuration below: 0.813 on the four measurements alone against a cycle-2
# rdCV of 0.800, a gap of 1.3 points, which is two flowers and inside what a
# change of seed moves; 0.933 on all hundred against a cycle-2 rdCV of 0.820, a
# gap of 11.3 points. Drop the noise columns and both scripts still run, both
# still report, and the scenario's central claim quietly stops being true.
#
# WHY THIS SCRIPT WRITES FILES THE OUTBOUND GATE WILL REFUSE. Six of the eight
# artifacts below are withheld, on purpose. They are what a real PLS-DA workflow
# writes when nobody has thought about disclosure yet, and discovering and
# resolving them is the tutorial (steps 6 and 7 of doc/IRIS_SCENARIO.md). DO NOT
# "fix" the destinations here — the wrong destination IS the exercise. Every such
# write carries a marker comment saying so.
#
# THE TRANSFER TOOLING DOES NOT NEED mixOmics. Nothing under src/ loads a package
# at all: it is base R 3.6, because that is Bianca's R with no module loaded.
# THIS script needs mixOmics; the protocol does not. Carrying the opposite belief
# into a project that has no module to load would make its setup look impossible.
#
# Usage — on Bianca, from the project root:
#   module load R_packages/4.3.1
#   Rscript analysis/00_make_specimens.R
#   Rscript analysis/01_plsda_mixomics.R
#
# INPUT CONTRACT — data_raw/specimens.tsv, written by 00_make_specimens.R.
#   columns: specimen  site  Sepal.Length  Sepal.Width  Petal.Length  Petal.Width
#            noise_001 ... noise_096  Species
#   150 rows, 103 columns, tab separated, LF. The 100 PREDICTORS are the four
#   measurements followed by the 96 noise columns, contiguous, outcome last.
#   Asserted below rather than assumed, on two counts: a generator that drifts
#   would retire two rows of the gate map silently, and one that quietly stopped
#   writing the noise columns would leave both cycles running, both reporting,
#   and the optimism they exist to demonstrate gone.
#
# SIZE. One section is over the 150-line budget and the reason is stated rather
# than left to be discovered: the artifacts section runs to about 160, of which
# roughly two thirds is comment. Each of the eight writes carries the marker
# comment the tutorial navigates by, and splitting the section would put those
# markers somewhere other than beside the write they mark, which is the one thing
# a participant is asked to read here. Every other section is inside the budget;
# the next longest is constants, at about 80. The three writers sit under their
# own banner rather than being inlined eight times over: content identity in this
# protocol is the sha256 of RAW BYTES, and a text-mode connection that turned LF
# into CRLF would change every hash without changing a single character.
#
# NO SEED IS SET HERE, deliberately. plsda() is deterministic and cycle 1 does no
# resampling, so there is nothing to scope; and a script that sets a seed as a
# side effect silently changes the RNG state of whatever sourced it. The seed
# that matters belongs to 00_make_specimens.R and is part of the scenario's
# contract (D16).
# =============================================================================

# --- dependencies -------------------------------------------------------------
# mixOmics only, called with :: at every site so the reader can see which names
# are not base R. It earns the coupling: PLS-DA on a short wide-ish matrix is what
# this audience actually runs, and plotIndiv()'s one-point-per-specimen figure is
# the artifact the scenario's sharpest lesson is about.
if (!requireNamespace("mixOmics", quietly = TRUE)) {
  stop("mixOmics is not available. On Bianca: module load R_packages/4.3.1. ",
       "This is an ANALYSIS dependency only -- the transfer tooling in src/ needs ",
       "no packages at all and must keep working without one.", call. = FALSE)
}

# --- constants ----------------------------------------------------------------
SPECIMEN_FILE <- file.path("data_raw", "specimens.tsv")
OUT_DIR       <- "results"
N_SPECIMENS   <- 150L

# The four real columns, named rather than discovered: they are what the input
# contract is checked against, and they are what the QC figure is about.
MEASURES      <- c("Sepal.Length", "Sepal.Width", "Petal.Length", "Petal.Width")

# The noise block is DISCOVERED by shape and then COUNTED against a literal. A
# hard-coded list of 96 names would be 96 lines of nothing; a bare grep would let
# a generator that wrote 40 columns run silently at p = 44, and p is what the
# whole comparison rests on. The literal 100 is the tripwire.
NOISE_PATTERN <- "^noise_[0-9]{3}$"
N_PREDICTORS  <- 100L

# FIXED, not tuned, and that is a D15 decision rather than laziness: no gate
# demonstration may depend on a model outcome. results/tuning_note.txt exists to
# carry the string "n=2" as a number that is not about people, and a tune.plsda()
# run that returned 3 next year would quietly retire the scenario's only genuine
# override case.
NCOMP <- 2L

# WHICH DISTANCE TURNS PREDICTED DUMMY RESPONSES INTO A CLASS. PINNED, AND THE
# PIN IS LOAD-BEARING RATHER THAN TIDINESS: this is a DISPLAY choice that moves
# the headline number by more than the effect the scenario is teaching about.
# Measured on this file, all three of mixOmics' distances at this script's own
# ncomp = 2 over all 100 predictors: max.dist 0.933, centroids.dist 0.953,
# mahalanobis.dist 0.913 — 4.0 points. On the four measurements alone at
# ncomp = 3 the same three give 0.847, 0.873 and 0.967 — 12.0 points, which is
# larger than the 11.3-point optimism gap this script exists to expose. Pick the
# flattering one and most of the "optimism" a reader sees is metric choice.
#
# max.dist, and "least flattering" would be TOO STRONG, so it is not what this
# says. The ordering of the three is not stable: at this script's ncomp = 2 over
# 100 predictors max.dist is the MIDDLE one, with mahalanobis.dist 2.0 points
# below it, while on the four measurements alone it is the lowest of the three at
# both ncomp = 2 and ncomp = 3. What holds at every configuration measured above
# is the weaker and sufficient claim: max.dist is never the HIGHEST, so the gap
# cycle 2 opens up cannot have been manufactured by scoring cycle 1 generously.
# It is also the rule that assumes least (largest predicted dummy response wins:
# no class centroid, no covariance), and it is what this script already used
# before the noise columns arrived, so pinning it records the existing choice
# rather than quietly moving the headline number.
#
# ONE THING CYCLE 2 CANNOT DO, said plainly rather than implied: it cannot use
# this same distance, because MUVR2 classifies with its own PLS-DA and exposes no
# distance argument at all. The two numbers are therefore NOT computed the same
# way, and the honest form of the pin is the sentence above — cycle 1 does not
# pick the flattering rule — not a claim that the two cycles are matched.
PRED_DIST <- "max.dist"

# HOW MANY ROWS OF THE VIP RANKING TRAVEL. A FIXED cut, not a threshold: a rule
# like "everything above VIP 1" would make the length of a shareable file depend
# on how the fit came out, and D15 keeps outputs that cross a gate off model
# outcomes. Twenty is a fifth of the predictors, which is short enough to read
# and long enough that the four measurements and the run of noise behind them
# both appear — and on this file 16 of the 20 rows ARE noise, which is the
# ranking telling the truth about itself.
VIP_TOP_N <- 20L

# The specimen the QC figure is drawn for. A CONSTANT — D15 again: were this "the
# specimen the model scores worst", a differently-behaving fit would rename the
# file and the M1-in-a-name demonstration would move or disappear. In a real
# workflow "plot specimen X" is a request from a colleague, not a model output.
# Asserted present below.
#
# The literal below is a specimen code inside a script, and UNTIL 2026-09-08 this
# comment said it was safe, because gate_out() returned INCLUDE for any path
# outside results/ before it ever reached the content scan. D22 removed that
# early return: code and docs are now content-scanned, so this line makes this
# script WITHHELD on content:M1:specimen_code, and it travels home out of Bianca
# only under a reviewed override row pinned to the bytes you edited.
#
# The line stays, and the tutorial is better for it. A subject id hard-coded in
# an analysis script is a real disclosure channel in a real study, and the whole
# point of the widening was to look at the surfaces nobody was looking at. What
# was wrong here was not the literal -- it was a comment asserting a protection,
# which is the one thing a comment cannot check. See D22 and TASKS T-30/T-31.
QC_SPECIMEN <- "IRIS-SPC-0042"

# The constructed small stratum. THIS IS WHERE THE CONSTRUCTED NUMBER ENTERS
# (D15): site C holds three specimens because 00_make_specimens.R put three there
# — never because the model happened to misclassify three. Both facts are
# asserted below, so a changed generator fails loudly here instead of silently
# retiring the two M2 rows of the gate map.
SMALL_SITE   <- "C"
SMALL_SITE_N <- 3L

# Mirrors small_cell in sync.conf. Deliberately NOT read from there: an analysis
# script must not acquire a dependency on the transfer tooling, or the blunt
# sentence in the header stops being true. Used once, to assert that the
# constructed stratum really is below the threshold M2 tests against.
SMALL_CELL <- 5L

# --- writers ------------------------------------------------------------------
# Byte-exact, because the protocol's notion of content identity is the sha256 of
# raw bytes and an override is pinned to it.

write_lf <- function(lines, path) {
  # writeBin opens in binary, so an LF stays an LF on every host. write.table()
  # and writeLines() go through a TEXT connection, which on Windows silently
  # emits CRLF — a different hash for the same characters.
  writeBin(charToRaw(paste0(paste(lines, collapse = "\n"), "\n")), path)
  invisible(path)
}

write_tsv_lf <- function(cols, path) {
  # cols: a NAMED list of character vectors, already formatted. Formatting is the
  # caller's job on purpose — how a number renders is part of the file's bytes,
  # and as.matrix() on a mixed data.frame pads numerics with leading spaces.
  stopifnot(is.list(cols), length(cols) > 0L,
            length(unique(vapply(cols, length, integer(1L)))) == 1L)
  write_lf(c(paste(names(cols), collapse = "\t"),
             do.call(paste, c(unname(cols), list(sep = "\t")))), path)
}

png_file <- function(path, expr) {
  # BLOCKING, and stated here because it is the one environment failure this
  # script can meet on a cluster and not on a laptop: a headless R built without
  # cairo and with no X11 has no PNG device at all. png() would abort with
  # "unable to start device", which is loud but says nothing about the remedy.
  if (!capabilities("png"))
    stop("this R has no PNG device (no cairo, no X11), so two of the eight ",
         "artifacts cannot be written. On Bianca: module load R_packages/4.3.1, ",
         "which provides one.", call. = FALSE)
  # expr is a promise, so it is forced only after the device is open. on.exit
  # closes the device even when the plotting call fails — a left-open device
  # swallows every later plot into a half-written file, which is a silent failure.
  grDevices::png(path, width = 1000, height = 800, res = 120)
  on.exit(grDevices::dev.off(), add = TRUE)
  force(expr)
  invisible(path)
}

# --- read, and check the contract with the generator --------------------------
if (!file.exists(SPECIMEN_FILE)) {                                    # BLOCKING
  stop(SPECIMEN_FILE, " is missing. Run 00_make_specimens.R first -- it is ",
       "pre-analysis, it writes that one file and nothing else, and the scenario ",
       "ships no data at all (D16).", call. = FALSE)
}

# stringsAsFactors is passed explicitly because its DEFAULT changed in R 4.0, and
# this script has to behave identically under Bianca's module R and a bare 3.6.
specimens <- read.delim(SPECIMEN_FILE, sep = "\t", header = TRUE,
                        stringsAsFactors = FALSE, check.names = FALSE)

missing_cols <- setdiff(c("specimen", "site", MEASURES, "Species"), names(specimens))
if (length(missing_cols)) {                                           # BLOCKING
  stop("data_raw/specimens.tsv is missing column(s): ",
       paste(missing_cols, collapse = ", "),
       ". The generator writes them; see this script's INPUT CONTRACT.", call. = FALSE)
}

# The predictor set, assembled here rather than declared above, because 96 of the
# 100 names belong to the generator. Order matters only for reading: measurements
# first, then the noise block in the order the file carries it.
NOISE_COLS <- grep(NOISE_PATTERN, names(specimens), value = TRUE)
PREDICTORS <- c(MEASURES, NOISE_COLS)

# BLOCKING, and it is the assertion this whole script leans on. Everything
# downstream still runs at p = 4: the fit succeeds, every artifact is written,
# every gate verdict is unchanged, and cycle 1 reports 0.813 against cycle 2's
# 0.800 — a gap of two flowers, which the tutorial would then present as a
# demonstration of optimism. A silent p is the one failure here that produces a
# complete, plausible, wrong lesson, so it is the one that must HALT.
if (length(PREDICTORS) != N_PREDICTORS) {                             # BLOCKING
  stop("data_raw/specimens.tsv carries ", length(PREDICTORS), " predictor column(s), ",
       "not ", N_PREDICTORS, ". The ", length(NOISE_COLS), " noise column(s) are what ",
       "make cycle 1's accuracy optimistic enough for cycle 2 to have something to ",
       "show; without them both cycles report almost the same number and the ",
       "scenario teaches nothing. Regenerate with 00_make_specimens.R.", call. = FALSE)
}

predictor_matrix <- as.matrix(specimens[, PREDICTORS])
species          <- factor(specimens$Species)
site             <- specimens$site
site_n           <- table(site)   # <- the constructed site sizes, D15's entry point

stopifnot(nrow(specimens) == N_SPECIMENS)                             # BLOCKING
# iris is complete. A missing value would send plsda() down its NIPALS
# missing-data path and the scores would stop being what the header claims.
stopifnot(!anyNA(predictor_matrix))                                   # BLOCKING
stopifnot(QC_SPECIMEN %in% specimens$specimen)                        # BLOCKING
# D15, pinned: the small stratum is a property of the DATA, and it is below the
# threshold M2 tests against. If this fails, the gate map is wrong, not the test.
stopifnot(identical(names(which.min(site_n)), SMALL_SITE),             # BLOCKING
          as.integer(site_n[[SMALL_SITE]]) == SMALL_SITE_N,
          SMALL_SITE_N < SMALL_CELL)

# Every number this script writes about the small stratum is read back out of the
# DATA here, not out of the constant above. The constant is only the expectation
# the assertion guards, so deleting the assertion cannot silently let the two
# drift apart -- which is the failure mode D15 is guarding against.
small_site_n <- as.integer(site_n[[SMALL_SITE]])

# --- the fit, and every boundary it crosses -----------------------------------
# Feature-level scaling is mixOmics' centring + unit variance, and it is fitted on
# ALL 150 rows. That is the second optimism source named in the header, and it is
# left in deliberately: cycle 2 fits the same scaling INSIDE the resampling, and
# the two scripts read side by side are the leakage lesson.
plsda_fit <- mixOmics::plsda(X = predictor_matrix, Y = species,
                             ncomp = NCOMP, scale = TRUE)

# Resubstitution: newdata IS the training matrix. Named as its own object so a
# reader can confirm in one line that no held-out set exists anywhere here.
# predict() dispatches to mixOmics' method: requireNamespace() loads the namespace
# and registers its S3 methods without attaching the package, which is why there
# is no library() call anywhere in this file.
resub_prediction <- predict(plsda_fit, newdata = predictor_matrix)
resub_class      <- as.character(resub_prediction$class[[PRED_DIST]][, NCOMP])
resub_correct    <- resub_class == as.character(species)
resub_accuracy   <- mean(resub_correct)                               # DIAGNOSTIC

specimen_scores <- plsda_fit$variates$X          # 150 x NCOMP, colnames comp1..
vip_scores      <- mixOmics::vip(plsda_fit)      # predictors x NCOMP
stopifnot(nrow(specimen_scores) == N_SPECIMENS,                       # BLOCKING
          ncol(specimen_scores) >= NCOMP, nrow(vip_scores) == length(PREDICTORS),
          VIP_TOP_N <= N_PREDICTORS)

# Per-site performance. n comes from the constructed sizes; n_correct is a model
# outcome and is allowed to be anything, because no gate demonstration depends on
# it — the M2 hit is on the NAME, and the name carries the constructed 3.
site_order    <- names(site_n)
site_size     <- as.integer(site_n[site_order])
site_correct  <- as.integer(tapply(resub_correct, site, sum)[site_order])

# Ranked on the LAST VIP column, which is the fitted model's own. mixOmics' vip()
# returns one column per component, and column h is the VIP of a model with h
# components -- checked rather than read off the help page, by refitting at
# ncomp = 1 and finding its column 1 identical to the ncomp = 2 fit's column 1.
# Ranking on comp1 would rank on the first component alone and throw the second
# away, which at four predictors was invisible and at a hundred decides which
# rows travel. Ties broken by NAME so the bytes cannot depend on column order.
vip_order <- order(-vip_scores[, NCOMP], rownames(vip_scores))[seq_len(VIP_TOP_N)]

# The noise columns carry no species information BY CONSTRUCTION, so this is not
# an estimate of anything -- it is a count of how many of them clear the
# conventional "VIP above 1 matters" rule of thumb anyway, in-sample.
noise_vip <- vip_scores[grep(NOISE_PATTERN, rownames(vip_scores)), NCOMP]

cat(sprintf(paste0("PLS-DA fitted: %d specimens, %d predictors",
                   " (%d measured, %d noise), %d components (%s)\n"),
            N_SPECIMENS, length(PREDICTORS), length(MEASURES), length(NOISE_COLS),
            NCOMP, PRED_DIST))
cat(sprintf("resubstitution accuracy %.3f -- IN-SAMPLE, not a performance estimate\n",
            resub_accuracy))                                          # DIAGNOSTIC
cat(sprintf("   %d of %d misclassified by the model that was fitted on them\n",
            sum(!resub_correct), N_SPECIMENS))                        # DIAGNOSTIC
cat(sprintf(paste0("   %d of the %d noise columns score VIP above 1.0",
                   " -- there is nothing in them\n"),
            sum(noise_vip > 1), length(NOISE_COLS)))                  # DIAGNOSTIC
cat(sprintf("smallest constructed stratum: site %s, n=%d\n",
            SMALL_SITE, small_site_n))

# --- the eight artifacts ------------------------------------------------------
dir.create(OUT_DIR, showWarnings = FALSE, recursive = TRUE)

# 1. the fitted model. THIS WRITE IS DELIBERATELY WRONG; SEE THE GATE MAP: .rds
# inside a tracked directory is denylisted, with no override. The fix is not to
# stop saving the fit — it is to save it outside the tracked tree.
saveRDS(plsda_fit, file.path(OUT_DIR, "plsda_fit.rds"))

# 2. a per-specimen QC figure. THIS WRITE IS DELIBERATELY WRONG; SEE THE GATE MAP:
# the specimen code is in the FILE NAME, so M1 fires and the file is withheld AND
# never named in anything that travels. Note the code is drawn into the image too
# — which is why renaming this one would not have been a fix either.
#
# "outlier" names the QUESTION, not the answer. This is the figure you draw when
# someone asks whether one specimen is extreme, and the honest answer is often no;
# the figure reports the z-score it found so it answers its own question. Which
# specimen is asked about is a constant (see QC_SPECIMEN), so the M1-in-a-name
# demonstration does not depend on this figure finding anything.
#
# DRAWN OVER THE FOUR MEASUREMENTS, NOT THE HUNDRED PREDICTORS, and the choice is
# not laziness about the axis label. This figure asks whether one flower was
# MEASURED oddly; a z-score against 96 columns of N(0, 1) asks whether the
# generator's RNG behaved, which is a question about the simulator and not about
# the specimen. It also stays readable: a hundred boxes at this width is a smear.
# Nothing in the gate map depends on that -- M1 fires on the file NAME, whatever
# the figure shows.
qc_row     <- which(specimens$specimen == QC_SPECIMEN)
qc_species <- as.character(species[qc_row])
qc_peers   <- predictor_matrix[species == qc_species, MEASURES, drop = FALSE]
qc_z       <- (predictor_matrix[qc_row, MEASURES] - colMeans(qc_peers)) /
              apply(qc_peers, 2L, stats::sd)
qc_note    <- sprintf("largest within-species |z| = %.2f over %d measurements",
                      max(abs(qc_z)), length(MEASURES))
cat(sprintf("QC %s (%s): %s\n", QC_SPECIMEN, qc_species, qc_note))    # DIAGNOSTIC
png_file(file.path(OUT_DIR, paste0("qc_outlier_", QC_SPECIMEN, ".png")), {
  graphics::boxplot(qc_peers, ylab = "cm", las = 1L, sub = qc_note,
                    main = paste0("QC outlier check: ", QC_SPECIMEN,
                                  " against its own species (", qc_species, ")"))
  graphics::points(seq_along(MEASURES), predictor_matrix[qc_row, MEASURES],
                   pch = 19L, cex = 1.6, col = "red")
})

# 3. per-specimen scores. THIS WRITE IS DELIBERATELY WRONG; SEE THE GATE MAP: the
# NAME is clean, so only the content scan can catch this one — which is exactly
# the point it exists to make. Column names avoid the M2 near-misses: a column
# literally named `n` followed by a digit, and any of case/subject/sample/control/
# patient as a noun after a number. Hence `specimen`, never `sample`.
write_tsv_lf(list(specimen = specimens$specimen,
                  site     = site,
                  species  = as.character(species),
                  comp1    = sprintf("%.2f", specimen_scores[, 1L]),
                  comp2    = sprintf("%.2f", specimen_scores[, 2L])),
             file.path(OUT_DIR, "plsda_scores_per_specimen.tsv"))

# 4. per-site performance. THIS WRITE IS DELIBERATELY WRONG; SEE THE GATE MAP, and
# it is the one row with no mechanical fix: the name discloses (M2 catches it),
# the n column discloses, and the accuracy discloses too, because a rate over a
# denominator of three has essentially one small-integer preimage — it announces
# the denominator even if you delete the n column. D19's answer is that a
# breakdown below small_cell does not belong in the shareable tree at all,
# unstratified performance goes here instead. Renaming it clears both
# gates with the disclosure fully intact — that is the trap, not the fix.
write_tsv_lf(list(site      = site_order,
                  n         = as.character(site_size),
                  n_correct = as.character(site_correct),
                  accuracy  = sprintf("%.3f", site_correct / site_size)),
             file.path(OUT_DIR, sprintf("site_%s_n%d_summary.tsv",
                                        SMALL_SITE, small_site_n)))

# 5. the run summary. It labels its own number, because an unlabelled number in a
# tutorial gets copied. THE GATE STILL REFUSES IT, on the string "n=3" — and that
# is a rewording job, not an override: write n<5 and the finding goes away without
# losing anything a reader needed.
write_lf(c(
  sprintf("PLS-DA (mixOmics), %d specimens, %d predictors, %d components.",
          N_SPECIMENS, length(PREDICTORS), NCOMP),
  sprintf("Of those predictors, %d are the flower measurements and %d are synthetic",
          length(MEASURES), length(NOISE_COLS)),
  "columns drawn independently of species, so they carry no signal by construction.",
  sprintf("Class assignment rule: %s, pinned rather than defaulted -- the three",
          PRED_DIST),
  "distances mixOmics offers disagree here by enough to move the headline number,",
  "so the choice is part of the result. See the script for the measured spread.",
  "",
  sprintf("Resubstitution (in-sample) classification accuracy: %.3f", resub_accuracy),
  "",
  "THIS IS NOT A PERFORMANCE ESTIMATE. Every specimen was used to fit the model",
  "that classifies it, and the centring and unit-variance scaling saw every row as",
  "well, so the number above is optimistic by an unknown amount and must not be",
  "quoted as accuracy. An honest estimate has to hold out what it scores.",
  "",
  sprintf("results/vip_table.tsv ranks the top %d of those %d predictors; it is a",
          VIP_TOP_N, length(PREDICTORS)),
  "truncated ranking, not the whole field.",
  "",
  sprintf("Smallest site stratum: site %s, n=%d.", SMALL_SITE, small_site_n)),
  file.path(OUT_DIR, "model_summary.txt"))

# 6. the tuning note. Also refused, on "n=2", and this is the ONE row where the
# output was right and the gate was wrong: the number is a count of components.
# It is a separate file from model_summary.txt on purpose — an override is keyed
# on (path, rule), so one row covering both would release the rewording case too.
write_lf(c(
  "Component tuning.",
  "",
  sprintf("ncomp is FIXED at %d in this worked example rather than chosen by a", NCOMP),
  "tuning run, so that every figure and table here is reproducible byte for byte.",
  sprintf("The fitted model therefore retains n=%d components.", NCOMP),
  "",
  "That number is a model dimension, not a group size. No rewording turns it into",
  "one and no rule can tell the difference, which is why releasing it is a",
  "reviewed decision rather than an edit."),
  file.path(OUT_DIR, "tuning_note.txt"))

# 7. the scores plot. This one travels, and it is the sharpest moment in the
# scenario: one point per specimen, a clean name, and binary — so nothing can read
# it.
#
# ind.names = FALSE IS LOAD-BEARING, NOT COSMETIC, and it was measured rather than
# assumed. plotIndiv()'s DEFAULT is ind.names = TRUE, which labels every point
# with the row name: with specimen codes as rownames the returned ggplot carries
# three GeomText layers holding all 150 codes, and they would be drawn into the
# one file in this run that leaves Bianca — through a gate that cannot scan a PNG
# and an allowlist that admits it on its extension. With FALSE there is no text
# layer at all. This script also never sets rownames on the predictor matrix, so
# the default would be harmless here; the argument is passed anyway, because the
# next person to add rownames for a different reason should not be one default
# away from a disclosure.
png_file(file.path(OUT_DIR, "plsda_scores.png"),
         mixOmics::plotIndiv(plsda_fit, group = species, ind.names = FALSE,
                             legend = TRUE, ellipse = TRUE,
                             title = "PLS-DA scores (resubstitution fit)"))

# 8. the VIP ranking. This one travels too. VIP is a DESCRIPTIVE ranking of the
# predictors, not inference: no p-value, no testing family, nothing to correct for.
#
# MOST OF THIS TABLE IS NOISE, AND THAT IS THE POINT RATHER THAN A BUG TO FIX.
# 96 of the 100 columns ranked here were drawn independently of species, so there
# is nothing in them to find -- and in-sample, eight of them still clear the
# conventional VIP-of-1 threshold, while 16 of the 20 rows that travel are noise.
# The run prints that first count on every execution, so a comment that has gone
# stale is visible from the console rather than only from a re-read.
# Nobody has to argue that those are spurious. On this seed the four real
# measurements do come out on top, so the honest statement is the milder one: an
# in-sample VIP ranking puts pure noise directly behind the real predictors, at
# values a reader would not dismiss on sight. Cycle 2 makes the sharper version of
# the same point, where MUVR2's selection retains noise columns outright.
#
# TRUNCATED, and the file says so in its own rank column rather than only in a
# summary that does not travel with it: "rank_of_100" is the field size, so a
# reader holding this file alone can see that 20 rows are not the whole ranking.
# The name is built from the predictor count, so it cannot drift away from it.
write_tsv_lf(stats::setNames(list(rownames(vip_scores)[vip_order],
                           sprintf("%.3f", vip_scores[vip_order, 1L]),
                           sprintf("%.3f", vip_scores[vip_order, 2L]),
                           as.character(seq_along(vip_order))),
                      c("variable", "vip_comp1", "vip_comp2",
                        sprintf("rank_of_%d", length(PREDICTORS)))),
             file.path(OUT_DIR, "vip_table.tsv"))

cat(sprintf("wrote %d file(s) to %s/\n", length(list.files(OUT_DIR)), OUT_DIR))
# NO NUMBER HERE, deliberately. This line used to say "Six of them will be
# refused", which is true only before the gate map's column-2 producer fix is
# applied: afterwards the per-specimen artifacts are written to the sensitive tree
# instead, the script writes four files, and none of them is refused -- while
# still announcing six. The participant meets that contradiction twice, once per
# cycle. The script cannot know the answer without running the gate itself, and
# predicting the count is the TUTORIAL's exercise, so it asks rather than asserts.
cat("How many will the outbound gate refuse? Predict it from the gate map before\n",
    "you run Rscript src/postrun.R -- that prediction is the exercise.\n", sep = "")
