# =============================================================================
# src/tests/test_install_local.R -- T-01, the workstation half: src/install_local.sh.
#
# What T-01 asks of setup: a fresh tree reaches `preflight ... 0 FAIL` with no
# hand-editing beyond the identity values. This file holds the workstation side
# to that, and to the walkthrough's "Using this for real work": the project is a
# COPY in its own root -- no .git, no scenario/, policy files EMPTY even when the
# source tree's are filled -- never a clone whose origin is shared.
#
# The installer must start before a newer bash is guaranteed, so it is driven
# with the OLDEST bash found (macOS: /bin/bash 3.2), not the newest.
#
# Identity values are placeholders. Real ones never go into this public repo.
# =============================================================================

PROJ <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
INSTALLER <- file.path(PROJ, "src", "install_local.sh")
RSCRIPT <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")

# The oldest bash at 3+ -- the opposite of find_bash(), on purpose.
oldest_bash <- function() {
  cand <- bash_candidates()
  if (!length(cand)) return(NULL)
  mj <- vapply(cand, bash_major, integer(1), USE.NAMES = FALSE)
  ok <- which(!is.na(mj) & mj >= 3L)
  if (!length(ok)) return(NULL)
  unname(cand[ok[which.min(mj[ok])]])
}
BASH <- oldest_bash()

if (is.null(BASH)) {
  bash_skip_note("install_local.sh", min_major = 3L)
} else {

cat("  (install_local.sh driven with ", BASH, ", bash ", bash_major(BASH), ")\n", sep = "")

T0 <- gsub("\\\\", "/", file.path(tempdir(), "install_local"))
unlink(T0, recursive = TRUE, force = TRUE)
dir.create(T0, recursive = TRUE, showWarnings = FALSE)

run_inst <- function(args, installer = INSTALLER, env = character()) {
  out <- suppressWarnings(system2(BASH, shQuote(c(installer, args)), stdout = TRUE,
                                  stderr = TRUE, env = c(paste0("RSCRIPT=", RSCRIPT), env)))
  st <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}
noncomment <- function(p) {
  l <- readLines(p, warn = FALSE)
  l[!grepl("^[[:space:]]*(#|$)", l)]
}
POLICY <- c("doc/identifiers.tsv", "doc/allowlist.tsv", "doc/sensitivity_overrides.tsv")
ID <- c("--user=testuser", "--project=naiss2099-1-1", "--bianca-dir=testbianca")

## --- 1. a fresh install reaches preflight 0 FAIL --------------------------------
D1 <- file.path(T0, "myproj")
r1 <- run_inst(c(ID, paste0("--local-dir=", D1)))
expect(r1$status == 0L, paste("a fresh install exits 0 -", r1$out))
expect(grepl(" 0 FAIL", r1$out, fixed = TRUE), paste("and its preflight reports 0 FAIL -", r1$out))
for (d in c("analysis", "src", "doc", "results"))
  expect(dir.exists(file.path(D1, d)), paste0("the tracked dir ", d, "/ is created"))

# Every file preflight's tooling check requires, preflight itself, and run.sh (D36).
NEED <- c("config.R", "config.sh", "hash_util.R", "manifest_io.R", "sync_check.R",
          "name_gate.R", "bundle_util.R", "overrides.R", "pack_transfer.R", "postrun.R",
          "stage_review.R", "move.sh", "preflight.R", "run.sh")
expect(all(file.exists(file.path(D1, "src", NEED))), "every tool file is copied into src/")
copied <- sort(list.files(file.path(D1, "src")))
expect_equal(copied, sort(NEED),
             "src/ holds exactly the tool: not the installer, not tests/")
top <- sort(list.files(D1, all.files = TRUE, no.. = TRUE))
expect_equal(top, sort(c("analysis", "doc", "install_bianca.sh", "results", "src", "sync.conf")),
             "the root holds the four tracked dirs, sync.conf and the staged Bianca installer: no .git, no scenario/, no README")
expect(identical(unname(tools::md5sum(file.path(D1, "install_bianca.sh"))),
                 unname(tools::md5sum(file.path(PROJ, "src", "install_bianca.sh")))),
       "the staged install_bianca.sh is the tree's own, byte for byte")
expect(grepl("put install_bianca.sh", r1$out, fixed = TRUE) &&
         grepl("/proj/nobackup/naiss2099-1-1/wharf/testuser/testuser-naiss2099-1-1/install_bianca.sh --apply", r1$out, fixed = TRUE),
       paste("and the next steps say to upload it and run it from the resolved wharf -", r1$out))
expect_equal(sort(list.files(file.path(D1, "doc"))), sort(basename(POLICY)),
             "doc/ holds the three policy files and nothing else: no manifest, no design docs")
for (p in POLICY)
  expect_equal(length(noncomment(file.path(D1, p))), 1L,
               paste0(p, " is installed EMPTY: its header line and nothing more"))

C <- new.env(parent = globalenv())
sys.source(file.path(PROJ, "src", "config.R"), envir = C)
cfg <- C$read_config(file.path(D1, "sync.conf"))
expect_equal(cfg$uppmax_user, "testuser", "uppmax_user is written")
expect_equal(cfg$naiss_project, "naiss2099-1-1", "naiss_project is written")
expect_equal(cfg$wd_local, "myproj", "wd_local is the new folder's own name")
expect_equal(cfg$wd_bianca, "testbianca", "wd_bianca is written")
expect_equal(cfg$wharf_bianca, "/proj/nobackup/naiss2099-1-1/wharf/testuser/testuser-naiss2099-1-1",
             "wharf_bianca resolves from the two identity values")
wl <- grep("^[[:space:]]*wharf_bianca[[:space:]]*=", readLines(file.path(D1, "sync.conf")), value = TRUE)
expect_equal(length(wl), 1L, "sync.conf has one wharf_bianca line")
expect(grepl("{naiss_project}", wl[1], fixed = TRUE) && grepl("{uppmax_user}", wl[1], fixed = TRUE),
       paste("and it keeps its {placeholder} form rather than a spelled-out path -", wl[1]))
expect(grepl("/proj/nobackup/naiss2099-1-1/wharf/testuser/testuser-naiss2099-1-1", r1$out, fixed = TRUE),
       "the installer prints the resolved wharf, so the operator can check it before uploading")

# Preflight run on its own, outside the installer, agrees.
owd <- getwd(); setwd(D1)
pf <- suppressWarnings(system2(RSCRIPT, "src/preflight.R", stdout = TRUE, stderr = TRUE))
setwd(owd)
pfs <- attr(pf, "status"); if (is.null(pfs)) pfs <- 0L
expect(pfs == 0L && any(grepl(" 0 FAIL", pf, fixed = TRUE)),
       paste("preflight run by hand in the new root reports 0 FAIL -", paste(pf, collapse = "\n")))

## --- 2. filled policy files in the SOURCE are not inherited -----------------------
# A source tree whose identifiers.tsv carries a shape (a rehearsal clone, say).
S2 <- file.path(T0, "source_tree")
dir.create(file.path(S2, "src"), recursive = TRUE, showWarnings = FALSE)
dir.create(file.path(S2, "doc"), recursive = TRUE, showWarnings = FALSE)
for (f in c(NEED, "install_local.sh", "install_bianca.sh"))
  file.copy(file.path(PROJ, "src", f), file.path(S2, "src", f), overwrite = TRUE)
file.copy(file.path(PROJ, "sync.conf"), file.path(S2, "sync.conf"), overwrite = TRUE)
for (p in POLICY) file.copy(file.path(PROJ, p), file.path(S2, p), overwrite = TRUE)
idp <- file.path(S2, "doc/identifiers.tsv")
writeBin(c(readBin(idp, "raw", file.info(idp)$size),
           charToRaw("fakeid\t(^|[^A-Za-z0-9])XQ[0-9]{5}([^0-9]|$)\tfake shape for this test\n")), idp)
expect_equal(length(noncomment(idp)), 2L, "fixture: the source identifiers.tsv now holds a row")
D2 <- file.path(T0, "proj2")
r2 <- run_inst(c(ID, paste0("--local-dir=", D2)), installer = file.path(S2, "src", "install_local.sh"))
expect(r2$status == 0L, paste("installing from a tree with a filled policy file succeeds -", r2$out))
expect_equal(length(noncomment(file.path(D2, "doc/identifiers.tsv"))), 1L,
             "but the installed identifiers.tsv is EMPTY: a shape is a fact about one study")
expect(grepl("identifiers.tsv", r2$out, fixed = TRUE) && grepl("not copied", r2$out, fixed = TRUE),
       paste("and the installer says it left the rows behind -", r2$out))

## --- 3. a folder that already holds something is refused --------------------------
D3 <- file.path(T0, "occupied")
dir.create(D3, showWarnings = FALSE)
writeBin(charToRaw("mine\n"), file.path(D3, "notes.txt"))
r3 <- run_inst(c(ID, paste0("--local-dir=", D3)))
expect(r3$status != 0L, "installing into a non-empty folder is refused")
expect(grepl("HALT", r3$out, fixed = TRUE), paste("with a HALT that says why -", r3$out))
expect_equal(sort(list.files(D3, all.files = TRUE, no.. = TRUE)), "notes.txt",
             "and nothing is written into it")

## --- 4. suspicious identity values warn, and the install still happens -------------
D4 <- file.path(T0, "proj4")
r4 <- run_inst(c("--user=testuser-naiss2099-1-1", "--project=naiss-2099-1-1",
                 "--bianca-dir=testbianca", paste0("--local-dir=", D4)))
expect(r4$status == 0L, paste("an odd-looking project id warns, it does not refuse -", r4$out))
expect(grepl("WARN", r4$out, fixed = TRUE) && grepl("naiss2099-1-1", r4$out, fixed = TRUE),
       paste("the warning suggests the usual spelling, naiss2099-1-1 -", r4$out))
expect(grepl("plain UPPMAX username", r4$out, fixed = TRUE),
       paste("and a user-project login draws its own warning -", r4$out))
D4b <- file.path(T0, "proj4b")
r4b <- run_inst(c("--user=testuser", "--project=sens2099001", "--bianca-dir=x", paste0("--local-dir=", D4b)))
expect(r4b$status == 0L && !grepl("WARN  project", r4b$out, fixed = TRUE),
       paste("an older sensYYYYNNN project id is accepted without a warning -", r4b$out))

## --- 5. missing or unsafe values are refused before anything is written ------------
D5 <- file.path(T0, "proj5")
r5 <- run_inst(c("--project=naiss2099-1-1", paste0("--local-dir=", D5)))
expect(r5$status != 0L && grepl("HALT", r5$out, fixed = TRUE) && grepl("--user", r5$out, fixed = TRUE),
       paste("a missing --user is a HALT naming it -", r5$out))
expect(r5$status != 0L && !dir.exists(D5), "and no folder is created")
r5b <- run_inst(c("--user=test user", "--project=naiss2099-1-1", paste0("--local-dir=", D5)))
expect(r5b$status != 0L && grepl("HALT", r5b$out, fixed = TRUE),
       paste("a value with a space is refused: it would land in a path -", r5b$out))
r5c <- run_inst(c("--user=testuser", "--project=../naiss", paste0("--local-dir=", D5)))
expect(r5c$status != 0L && grepl("HALT", r5c$out, fixed = TRUE),
       paste("and so is one with a slash -", r5c$out))
expect(r5b$status != 0L && r5c$status != 0L && !dir.exists(D5), "still no folder")

## --- 6. the space-separated option form works too -------------------------------
D6 <- file.path(T0, "proj6")
r6 <- run_inst(c("--user", "testuser", "--project", "naiss2099-1-1", "--local-dir", D6))
expect(r6$status == 0L && file.exists(file.path(D6, "sync.conf")),
       paste("--key value works as well as --key=value -", r6$out))

## --- 7. --local-dir=~/x means the home folder, not a folder named "~" ------------
# The shell does not expand ~ after "=", so the script gets a literal ~. Found on
# the first real run (2026-12-01): it made <cwd>/~/bt-test. Run from a scratch
# cwd with HOME pointed at a temp folder, so neither the repo nor the real home is
# touched.
H7 <- file.path(T0, "home7"); W7 <- file.path(T0, "cwd7")
dir.create(H7); dir.create(W7)
owd <- getwd(); setwd(W7)
r7 <- run_inst(c(ID, "--local-dir=~/tproj"), env = paste0("HOME=", H7))
# Also from W7: on a script without the fix this would make ./~someone/ -- in the
# scratch cwd, not in the repo.
r7b <- run_inst(c(ID, "--local-dir=~someone/tproj"), env = paste0("HOME=", H7))
setwd(owd)
expect(r7$status == 0L && file.exists(file.path(H7, "tproj", "sync.conf")),
       paste("--local-dir=~/tproj installs into $HOME/tproj -", r7$out))
expect(r7$status == 0L && identical(list.files(W7, all.files = TRUE, no.. = TRUE), character(0)),
       "and creates nothing named ~ in the folder it was run from")
expect(r7b$status != 0L && grepl("HALT", r7b$out, fixed = TRUE),
       paste("~user/ is refused rather than guessed at -", r7b$out))

## --- 8. --bianca-dir as a full path ---------------------------------------------
# wd_bianca is a label (the folder name preflight compares with where you stand),
# so a full path is split: its last folder becomes wd_bianca, and the whole path
# is handed to install_bianca.sh as --target in the printed next step.
D8 <- file.path(T0, "proj8")
r8 <- run_inst(c("--user=testuser", "--project=naiss2099-1-1", paste0("--local-dir=", D8),
                 "--bianca-dir=/proj/naiss2099-1-1/sub/btest"))
expect(r8$status == 0L, paste("a full --bianca-dir path is accepted -", r8$out))
expect_equal(C$read_config(file.path(D8, "sync.conf"))$wd_bianca, "btest",
             "and wd_bianca is its last folder")
expect(grepl("install_bianca.sh --target=/proj/naiss2099-1-1/sub/btest --apply", r8$out, fixed = TRUE),
       paste("and the Bianca command carries the full path as --target -", r8$out))
expect(r8$status == 0L && !grepl("not under /proj/", r8$out, fixed = TRUE),
       "a path under /proj/<project>/ draws no warning")
D8b <- file.path(T0, "proj8b")
r8b <- run_inst(c("--user=testuser", "--project=naiss2099-1-1", paste0("--local-dir=", D8b),
                  "--bianca-dir=/home/testuser/btest"))
expect(r8b$status == 0L && grepl("not under /proj/naiss2099-1-1/", r8b$out, fixed = TRUE),
       paste("a path outside /proj/<project>/ installs, with a warning -", r8b$out))
D8c <- file.path(T0, "proj8c")
r8c <- run_inst(c(ID[1:2], paste0("--local-dir=", D8c), "--bianca-dir=/proj/naiss2099-1-1/../x"))
expect(r8c$status != 0L && grepl("HALT", r8c$out, fixed = TRUE),
       paste("a path with '..' is refused -", r8c$out))
r8d <- run_inst(c(ID[1:2], paste0("--local-dir=", D8c), "--bianca-dir=~/btest"))
expect(r8d$status != 0L && grepl("HALT", r8d$out, fixed = TRUE) && grepl("Bianca", r8d$out, fixed = TRUE),
       paste("and so is ~, which would mean this computer's home, not Bianca's -", r8d$out))
expect(r8c$status != 0L && r8d$status != 0L && !dir.exists(D8c), "neither creates the local folder")

}
