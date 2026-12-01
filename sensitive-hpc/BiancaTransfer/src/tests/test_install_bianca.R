# =============================================================================
# src/tests/test_install_bianca.R -- T-01, the Bianca half: src/install_bianca.sh.
#
# Driven the way LAPTOP.md drives the iris scenario: a temp folder plays the
# wharf and another plays /proj/<project> (--proj-root), and "uploading" is a
# copy. So this proves the logic, not Bianca: bash 4.2 and Lustre are only
# confirmed by a real run there (T-01 is tagged for that).
#
# The end-to-end claim is T-01's done-when across BOTH hosts: from install_local
# with only identity values, through install_bianca, to a workstation whose
# preflight is 0 FAIL and whose tree verifies against Bianca's epoch 1 -- with
# no file edited by hand except the laptop-only wharf_bianca line.
# =============================================================================

PROJ <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
RSCRIPT <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
BASH <- find_bash()   # Bianca's floor is bash 4.2; the installer is not written for 3.2

if (is.null(BASH)) {
  bash_skip_note("install_bianca.sh")
} else {

T0 <- normalizePath(gsub("\\\\", "/", file.path(tempdir(), "install_bianca")), winslash = "/", mustWork = FALSE)
unlink(T0, recursive = TRUE, force = TRUE)
dir.create(T0, recursive = TRUE, showWarnings = FALSE)
T0 <- normalizePath(T0, winslash = "/", mustWork = TRUE)

sh <- function(args, wd = PROJ) {
  owd <- getwd(); on.exit(setwd(owd)); setwd(wd)
  out <- suppressWarnings(system2(BASH, shQuote(args), stdout = TRUE, stderr = TRUE,
                                  env = paste0("RSCRIPT=", RSCRIPT)))
  st <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}
rs <- function(args, wd) {
  owd <- getwd(); on.exit(setwd(owd)); setwd(wd)
  out <- suppressWarnings(system2(RSCRIPT, args, stdout = TRUE, stderr = TRUE))
  st <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}
ls_all <- function(d) sort(list.files(d, all.files = TRUE, no.. = TRUE))
same <- function(a, b) identical(unname(tools::md5sum(a)), unname(tools::md5sum(b)))

## --- the workstation side, by the local installer ----------------------------------
LOCAL <- file.path(T0, "ws_proj")
rl <- sh(c("src/install_local.sh", "--user=testuser", "--project=naiss2099-1-1",
           paste0("--local-dir=", LOCAL), "--bianca-dir=bproj"))
expect(rl$status == 0L, paste("fixture: install_local.sh sets up the workstation -", rl$out))
expect(file.exists(file.path(LOCAL, "install_bianca.sh")),
       "fixture: and stages install_bianca.sh for the upload")

# A fresh fake wharf + /proj for each scenario. The one hand edit is LAPTOP.md's:
# wharf_bianca points at the fake wharf, since /proj/nobackup does not exist here.
# `edit` may change sync.conf further; `extra` adds items to the wharf root.
make_bianca <- function(nm, edit = identity, extra = character()) {
  base <- file.path(T0, nm)
  unlink(base, recursive = TRUE, force = TRUE)
  wharf <- file.path(base, "wharf"); proj <- file.path(base, "proj")
  dir.create(wharf, recursive = TRUE); dir.create(proj, recursive = TRUE)
  wharf <- normalizePath(wharf, winslash = "/"); proj <- normalizePath(proj, winslash = "/")
  for (d in c("src", "doc")) {
    dir.create(file.path(wharf, d))
    file.copy(list.files(file.path(LOCAL, d), full.names = TRUE), file.path(wharf, d))
  }
  file.copy(file.path(LOCAL, "install_bianca.sh"), file.path(wharf, "install_bianca.sh"))
  conf <- readLines(file.path(LOCAL, "sync.conf"), warn = FALSE)
  conf <- sub("^wharf_bianca[[:space:]]*=.*$", paste0("wharf_bianca  = ", wharf), conf)
  writeBin(charToRaw(paste0(paste(edit(conf), collapse = "\n"), "\n")), file.path(wharf, "sync.conf"))
  for (x in extra) dir.create(file.path(wharf, x))
  list(wharf = wharf, proj = proj, target = file.path(proj, "bproj"))
}
inst <- function(b, ...) sh(c(file.path(b$wharf, "install_bianca.sh"), paste0("--proj-root=", b$proj), ...))
UPLOADED <- c("doc", "install_bianca.sh", "src", "sync.conf")

## --- 1. the dry run checks and writes nothing --------------------------------------
B1 <- make_bianca("b1")
expect_equal(ls_all(B1$wharf), UPLOADED, "fixture: the wharf holds the upload")
d1 <- inst(B1)
expect(d1$status == 0L && grepl("DRY RUN", d1$out, fixed = TRUE),
       paste("with no flag it is a dry run -", d1$out))
expect(grepl(B1$target, d1$out, fixed = TRUE), "and the plan names the target folder")
expect(d1$status == 0L && !file.exists(B1$target), "the dry run creates no target")
expect_equal(ls_all(B1$wharf), UPLOADED, "and leaves the wharf as it was")

## --- 2. --apply installs, clears the wharf, authors epoch 1 ------------------------
a1 <- inst(B1, "--apply")
expect(a1$status == 0L, paste("--apply exits 0 -", a1$out))
expect(grepl(" 0 FAIL", a1$out, fixed = TRUE), paste("its preflight reports 0 FAIL -", a1$out))
expect_equal(ls_all(B1$target), c("analysis", "doc", "results", "src", "sync.conf"),
             "the target holds the four tracked dirs and sync.conf")
expect_equal(sort(list.files(file.path(B1$target, "src"))), sort(list.files(file.path(LOCAL, "src"))),
             "src/ arrived complete")
expect(all(vapply(list.files(file.path(LOCAL, "src")), function(f)
         same(file.path(LOCAL, "src", f), file.path(B1$target, "src", f)), logical(1))),
       "and byte-identical to the workstation's")
expect(file.exists(file.path(B1$target, "doc/FILE_MANIFEST.tsv")), "epoch 1 is written on Bianca")
expect(grepl("^# epoch=1 ", readLines(file.path(B1$target, "doc/FILE_MANIFEST.tsv"), n = 1L)),
       "and it is epoch 1")
expect_equal(ls_all(B1$wharf), "FILE_MANIFEST.tsv",
             "the wharf root is cleared, installer included, and holds only the manifest to download")
expect(same(file.path(B1$wharf, "FILE_MANIFEST.tsv"), file.path(B1$target, "doc/FILE_MANIFEST.tsv")),
       "which is Bianca's manifest, byte for byte")
expect(grepl("get FILE_MANIFEST.tsv", a1$out, fixed = TRUE) && grepl("rm FILE_MANIFEST.tsv", a1$out, fixed = TRUE),
       paste("and the closing screen says to download it and then remove it -", a1$out))

## --- 3. the workstation completes: 0 FAIL, and its tree verifies against epoch 1 ----
file.copy(file.path(B1$wharf, "FILE_MANIFEST.tsv"), file.path(LOCAL, "doc"), overwrite = TRUE)
pw <- rs("src/preflight.R", LOCAL)
expect(pw$status == 0L && grepl(" 0 FAIL", pw$out, fixed = TRUE),
       paste("the workstation's preflight is 0 FAIL with Bianca's manifest -", pw$out))
vw <- rs(c("src/sync_check.R", "verify"), LOCAL)
expect(vw$status == 0L && grepl("OK: every tracked file matches", vw$out, fixed = TRUE),
       paste("and its tree verifies against Bianca's epoch 1 -", vw$out))

## --- 4. refusals: each a HALT, and nothing written ----------------------------------
untouched <- function(b, extra = character())
  !file.exists(b$target) && identical(ls_all(b$wharf), sort(c(UPLOADED, extra)))

B2 <- make_bianca("b2", extra = "Raw")
r2 <- inst(B2, "--apply")
expect(r2$status != 0L && grepl("HALT", r2$out, fixed = TRUE) && grepl("Raw", r2$out, fixed = TRUE),
       paste("an item in the wharf root it did not bring is a HALT naming it -", r2$out))
expect(r2$status != 0L && untouched(B2, "Raw"), "and nothing is installed, moved or removed")

B2b <- make_bianca("b2b", extra = c("to_bianca", "from_bianca"))
d2b <- inst(B2b)
expect(d2b$status == 0L && grepl("DRY RUN", d2b$out, fixed = TRUE),
       paste("the to_bianca/ and from_bianca/ dirs are expected there, not strays -", d2b$out))

OTHER <- file.path(T0, "someone_elses_wharf"); dir.create(OTHER, showWarnings = FALSE)
B3 <- make_bianca("b3", edit = function(conf)
  sub("^wharf_bianca[[:space:]]*=.*$", paste0("wharf_bianca  = ", normalizePath(OTHER, winslash = "/")), conf))
r3 <- inst(B3, "--apply")
expect(r3$status != 0L && grepl("HALT", r3$out, fixed = TRUE) && grepl("resolves to", r3$out, fixed = TRUE),
       paste("a wharf_bianca that resolves elsewhere is a HALT, before move.sh would meet it -", r3$out))
expect(r3$status != 0L && untouched(B3), "and nothing is written")

B4 <- make_bianca("b4")
dir.create(B4$target); writeBin(charToRaw("mine\n"), file.path(B4$target, "notes.txt"))
r4 <- inst(B4, "--apply")
expect(r4$status != 0L && grepl("HALT", r4$out, fixed = TRUE) && grepl("not empty", r4$out, fixed = TRUE),
       paste("a target folder that already holds something is a HALT -", r4$out))
expect_equal(ls_all(B4$target), "notes.txt", "and nothing is written into it")
expect_equal(ls_all(B4$wharf), UPLOADED, "nor taken from the wharf")

B5 <- make_bianca("b5", edit = function(conf) sub("^wd_bianca[[:space:]]*=.*$", "wd_bianca     =", conf))
r5 <- inst(B5, "--apply")
expect(r5$status != 0L && grepl("HALT", r5$out, fixed = TRUE) && grepl("wd_bianca", r5$out, fixed = TRUE),
       paste("an empty wd_bianca is a HALT naming it -", r5$out))
expect(r5$status != 0L && untouched(B5), "and nothing is written")

}
