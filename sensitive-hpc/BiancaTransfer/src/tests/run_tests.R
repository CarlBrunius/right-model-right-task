# =============================================================================
# src/tests/run_tests.R — run every src/tests/test_*.R; exit 1 on any failure.
#
# USAGE (from the PROJECT ROOT):  Rscript src/tests/run_tests.R
#   Windows, R not on PATH:      "C:/Program Files/R/R-<newest>/bin/Rscript.exe" src/tests/run_tests.R
# =============================================================================

# Run-from-root assertion (spec §14). results/ is deliberately NOT required here:
# per spec §12 a wholly-absent results/ is a legitimate local state (Bianca-owned,
# review-back only), and the tooling must stay runnable in exactly that state.
stopifnot(dir.exists("analysis"), dir.exists("src"), dir.exists("doc"))

here <- "src/tests"
.fa <- grep("^--file=", commandArgs(FALSE), value = TRUE)
if (length(.fa)) {
  .d <- dirname(sub("^--file=", "", .fa[1]))
  if (!is.na(.d) && nzchar(.d) && file.exists(file.path(.d, "helpers.R"))) here <- .d
}
source(file.path(here, "helpers.R"))

# Guard against a test leaking a manifest into the real project tree: a test that
# forgets to setwd() into its fake tree would write a bogus doc/FILE_MANIFEST.tsv,
# which is exactly the "fake baseline" the sync protocol must never see.
.real_manifest <- "doc/FILE_MANIFEST.tsv"
.manifest_before <- file.exists(.real_manifest)
.manifest_backup <- NULL
if (.manifest_before) {
  # Once Phase-0 Step 4 has brought Bianca's authoritative manifest here, an
  # existence check is not enough — a stray sc_write() at the project root would
  # OVERWRITE the real baseline and the run would still report 0 failed. Keep a
  # copy so the baseline can be put back.
  .manifest_backup <- tempfile("FILE_MANIFEST_backup_")
  file.copy(.real_manifest, .manifest_backup, overwrite = TRUE)
}

files <- sort(list.files(here, pattern = "^test_.*[.]R$", full.names = TRUE), method = "radix")
if (!length(files)) cat("(no test_*.R files in ", here, ")\n", sep = "")
for (f in files) {
  cat("== ", basename(f), "\n", sep = "")
  run_file(f)
}

.leak <- NULL
if (!.manifest_before) {
  if (file.exists(.real_manifest)) {
    unlink(.real_manifest)
    .leak <- "created it (removed)"
  }
} else if (!identical(unname(tools::md5sum(.real_manifest)),
                      unname(tools::md5sum(.manifest_backup)))) {
  file.copy(.manifest_backup, .real_manifest, overwrite = TRUE)
  .leak <- "overwrote or deleted it (restored from backup)"
}
if (!is.null(.leak)) {
  .TEST_STATE$fail <- .TEST_STATE$fail + 1L
  .TEST_STATE$msgs <- c(.TEST_STATE$msgs,
    paste0("FAIL: a test touched the real ", .real_manifest, " — ", .leak,
           ". A test must setwd() into its fake tree before calling sc_write()."))
}
unlink(.manifest_backup)

cat(sprintf("\n%d passed, %d failed\n", .TEST_STATE$pass, .TEST_STATE$fail))
if (.TEST_STATE$fail > 0L) {
  writeLines(.TEST_STATE$msgs)
  quit(save = "no", status = 1L)
}
