# =============================================================================
# src/tests/test_run_sh.R -- run.sh picks the container engine (D35).
#
# Each engine is a fake on an otherwise empty PATH that prints the command it
# was given, so the order (apptainer/singularity with the .sif, then docker,
# then conda) and the command handed to each are pinned without running one.
# =============================================================================

BASH <- find_bash()
if (is.null(BASH) || .Platform$OS.type == "windows") {
  # system2(env =) is not supported on Windows, and every case below needs it.
  cat("\n  !! SKIPPED — run.sh was NOT tested (no bash 4+, or Windows).\n")
} else {

RUN <- normalizePath(file.path("src", "run.sh"), mustWork = TRUE)

fake_bin <- function(names) {
  d <- tempfile("bin_"); dir.create(d)
  for (n in names) {
    p <- file.path(d, n)
    writeBin(charToRaw(paste0("#!/bin/sh\n[ \"$1\" = pull ] && echo junk > \"$2\"\necho ", n, " \"$@\"\n")), p)
    Sys.chmod(p, "755")
  }
  for (t in c("sed", "dirname", "mkdir", "rm", "mv", "sha256sum")) file.symlink(Sys.which(t), file.path(d, t))
  d
}
run_in <- function(root, bin, ...) {
  owd <- setwd(root); on.exit(setwd(owd))
  out <- suppressWarnings(system2(BASH, shQuote(c(RUN, ...)), stdout = TRUE, stderr = TRUE,
                                  env = paste0("PATH=", bin)))
  st <- attr(out, "status")
  list(status = if (is.null(st)) 0L else as.integer(st), out = paste(out, collapse = "\n"))
}
root_with_sif <- function(nm) {
  r <- file.path(tempdir(), nm)
  dir.create(file.path(r, "archive/transfer_log"), recursive = TRUE)
  writeBin(as.raw(1:4), file.path(r, "archive/transfer_log/transfer.sif"))
  r
}
ALL <- c("apptainer", "singularity", "docker", "conda", "id")

a <- run_in(root_with_sif("run_sif"), fake_bin(ALL), "preflight", "--x")
expect(a$status == 0L && grepl("^apptainer exec .*archive/transfer_log/transfer.sif Rscript src/preflight.R --x$", a$out),
       paste("with the .sif present, apptainer runs the tool in it -", a$out))

s <- run_in(root_with_sif("run_sing"), fake_bin(c("singularity", "docker")), "move", "--apply")
expect(s$status == 0L && grepl("^singularity exec .*transfer.sif bash src/move.sh --apply$", s$out),
       paste("singularity stands in for apptainer -", s$out))

nosif <- file.path(tempdir(), "run_nosif"); dir.create(nosif)
d <- run_in(nosif, fake_bin(c("docker", "conda", "id")), "pack_transfer", "--pack")
expect(d$status == 0L && grepl(paste0(" -v ", normalizePath(nosif), ":/work/run_nosif -w /work/run_nosif "),
                               d$out, fixed = TRUE) &&
         grepl("community.wave.seqera.io/library/transfer:[0-9a-f]+ Rscript src/pack_transfer.R --pack$", d$out),
       paste("without apptainer, docker runs the image with the project under its own name -", d$out))

pull <- file.path(tempdir(), "run_pull"); dir.create(pull)
p <- run_in(pull, fake_bin(ALL), "preflight")
expect(p$status == 1L &&
         grepl("apptainer pull archive/transfer_log/transfer.sif.part oras://community.wave.seqera.io/library/transfer:", p$out, fixed = TRUE) &&
         grepl("HALT: the image pulled", p$out, fixed = TRUE) &&
         length(list.files(file.path(pull, "archive/transfer_log"))) == 0L,
       paste("without a .sif, apptainer pulls the pinned image and refuses one whose hash differs -", p$out))

dir.create(file.path(nosif, "src/tests"), recursive = TRUE)
file.create(file.path(nosif, "src/tests/run_tests.R"))
k <- run_in(nosif, fake_bin("conda"), "tests")
expect(k$status == 0L && identical(k$out, "conda run --no-capture-output -n transfer Rscript src/tests/run_tests.R"),
       paste("with conda alone, the transfer environment runs the tool -", k$out))

toy <- file.path(tempdir(), "run_toy"); dir.create(toy)
y <- run_in(toy, fake_bin("conda"), "tests")
expect(y$status == 0L && identical(y$out, "conda run --no-capture-output -n transfer Rscript tests/run_tests.R"),
       paste("tests runs tests/run_tests.R where there is no src/tests -", y$out))

n <- run_in(nosif, fake_bin(character()), "preflight")
expect(n$status == 1L && grepl("no container engine found", n$out, fixed = TRUE),
       paste("with no engine, run.sh refuses and says why -", n$out))

u <- run_in(nosif, fake_bin(ALL), "nope")
expect(u$status == 1L && grepl("unknown tool 'nope'", u$out, fixed = TRUE),
       paste("an unknown tool is refused by name -", u$out))

}  # end: bash available
