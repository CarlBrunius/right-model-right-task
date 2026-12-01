# =============================================================================
# src/tests/test_config.R — sync.conf, parsed by R and by bash.
#
# The settings that decide which directories exist, who owns them and what may
# leave are now read by TWO parsers in two languages, because move.sh must not
# depend on R. That is the same shape of risk as the two hash implementations,
# and it gets the same treatment: the load-bearing test is not "does R parse
# this", it is "do R and bash parse this to the SAME thing".
#
# A drift here is quiet and expensive. If bash read push_dirs as "analysis src"
# and R read "analysis src doc", every doc/ file would be packed by one end and
# refused by the other, and the error message would be about containment rather
# than about configuration.
# =============================================================================

PROJ <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
C <- new.env(parent = globalenv())
sys.source(file.path(PROJ, "src", "config.R"), envir = C)

BASH  <- find_bash(3L)  # config.sh parses under the bash macOS ships
BASH4 <- find_bash()    # move.sh does not -- associative arrays

wr <- function(txt, nm = "cfg_test.conf") {
  p <- file.path(tempdir(), nm)
  writeBin(charToRaw(txt), p)   # LF bytes; CRLF is tested explicitly below
  p
}

## --- defaults, and an absent file ---------------------------------------------
d <- C$read_config(file.path(tempdir(), "no_such_file.conf"))
expect_equal(d$push_dirs, c("analysis", "src", "doc"),
             "an absent sync.conf gives the built-in defaults, not an error")
expect_equal(d$.source, "built-in defaults", "and says where the values came from")

## --- the live project file parses and is valid --------------------------------
live <- C$read_config(file.path(PROJ, "sync.conf"))
# Not a hardcoded name: this suite ships with the tool and must mean the same
# thing in every project that adopts it. Compared against a naive grep of the same
# file, so it still catches a parser that drops or mangles the value.
.pl <- grep("^\\s*project\\s*=", readLines(file.path(PROJ, "sync.conf"), warn = FALSE), value = TRUE)
expect_equal(live$project, trimws(sub("^\\s*project\\s*=", "", .pl[1])),
             "the project's own sync.conf parses")
expect_equal(live$track_dirs, c("analysis", "src", "doc", "results"), "track_dirs")
expect_equal(live$push_dirs, c("analysis", "src", "doc"), "push_dirs")
expect_equal(live$small_cell, 5L, "small_cell")
expect(live$gate_mode %in% c("review", "allowlist"),
       paste("gate_mode is one of the two the tool implements -- which one is this",
             "project's decision, not the tool's, so it is not asserted here. Got:",
             live$gate_mode))

# It must also describe the tooling that is actually running: a config that has
# drifted from the hardcoded constants is worse than no config at all.
S <- new.env(parent = globalenv())
sys.source(file.path(PROJ, "src", "hash_util.R"),   envir = S)
sys.source(file.path(PROJ, "src", "manifest_io.R"), envir = S)
sys.source(file.path(PROJ, "src", "sync_check.R"),  envir = S)
sys.source(file.path(PROJ, "src", "name_gate.R"),   envir = S)
expect_equal(live$track_dirs, S$TRACK_DIRS, "sync.conf's track_dirs matches sync_check.R's")
expect_equal(live$manifest,   S$MANIFEST,   "...and its manifest path")
expect_equal(live$archive_dir, S$ARCHIVE,   "...and its archive dir")
expect_equal(live$sensitive_dir, S$SENS_DIR, "...and its sensitive dir")
expect_equal(live$small_cell, S$SMALL_CELL, "...and small_cell, which governs three surfaces")

## --- an unknown key is an error, not a shrug ----------------------------------
expect_error(C$read_config(wr("push_dir = analysis src\n")),
             "a MISSPELLED key is refused -- silently doing nothing is the worst failure here")
expect_error(C$read_config(wr("Track_Dirs = a b\n")), "keys are lower-case; a wrong-case key is refused")
expect_error(C$read_config(wr("this is not a setting\n")), "a line that is neither comment nor assignment is refused")

## --- validation catches configurations that cannot work -----------------------
expect_error(C$read_config(wr("track_dirs = analysis\npush_dirs = analysis doc\n")),
             "push_dirs must be a subset of track_dirs -- an untracked push cannot be verified on arrival")
expect_error(C$read_config(wr("track_dirs = analysis/sub\npush_dirs = analysis/sub\n")),
             "a directory with a slash is refused; ownership is decided by the FIRST path segment")
expect_error(C$read_config(wr("gate_mode = whatever\n")), "an unknown gate_mode is refused")
expect_error(C$read_config(wr("small_cell = five\n")), "a non-integer small_cell is refused")
expect_error(C$read_config(wr("track_dirs = analysis data_raw\npush_dirs = analysis\n")),
             "the sensitive tree may not be tracked -- keeping it off the other host is the point")
expect_error(C$read_config(wr("push_dirs =\n")), "an empty push_dirs is refused")

## =============================================================================
## sensitive_dir is a LIST, and its default is data_raw
##
## It used to be one scalar directory, defaulting to results_sensitive. Two things
## were wrong with that, and both are about the same mistake -- keying the HOST
## ROLE on one conventional directory name instead of on the property that
## actually matters, which is "this host holds data that must not leave".
##
##   1. A project that keeps raw data in data_raw/ and emits only aggregates into
##      results/ has an empty results_sensitive/ for ever. sync_check.R write has
##      a --bootstrap escape; postrun.R --pack has NONE, so it would refuse for
##      ever on a host that plainly holds regulated data.
##   2. Raw data is the tree every project has. results_sensitive/ is a convention
##      this tool invented, so it is the wrong thing to make the default.
##
## The trade, recorded because it is a real cost: data_raw is a GENERIC directory
## name, far more likely to exist by accident on a workstation than
## results_sensitive is. A consumer host with anything in data_raw/ now claims to
## own the sensitive tree. preflight.R prints the resolved role and the whole
## list, which is the mitigation; there is no way to have both a useful default
## and no chance of a false positive.
## =============================================================================
dflt2 <- C$read_config(file.path(tempdir(), "no_such_file.conf"))
expect_equal(dflt2$sensitive_dir, "data_raw",
             "the default sensitive tree is data_raw -- the one tree every project has")

sd <- C$read_config(wr("sensitive_dir = data_raw results_sensitive\n"))
expect_equal(sd$sensitive_dir, c("data_raw", "results_sensitive"),
             "sensitive_dir takes a LIST: a project's untracked sensitive trees are plural")

# The containment check must cover EVERY entry. Checking only the first is the
# defect that makes a list worse than a scalar: it looks configured and validates
# nothing.
expect_error(C$read_config(wr(paste0("track_dirs = analysis src doc results_sensitive\n",
                                     "push_dirs = analysis src doc\n",
                                     "sensitive_dir = data_raw results_sensitive\n"))),
             "a tracked SECOND sensitive dir is refused -- the check covers every entry")

# Regression guard rather than a new behaviour: as a chr key this was refused by
# the empty-value loop, which only walks chr keys. As a list it needs its own
# check, and losing it would silently demote the secure host to a consumer.
expect_error(C$read_config(wr("sensitive_dir =\n")),
             "an empty sensitive_dir is still refused")

## --- the host role is "ANY of the sensitive trees is non-empty" ---------------
# The load-bearing behaviour, and the reason for the list. Only the SECOND entry
# is non-empty here, so a scalar reading of sensitive_dir cannot see it.
RT <- gsub("\\\\", "/", file.path(tempdir(), "role_project"))
unlink(RT, recursive = TRUE, force = TRUE)
for (d in c("analysis", "src", "doc", "results", "tools", "results_sensitive"))
  dir.create(file.path(RT, d), recursive = TRUE, showWarnings = FALSE)
for (f in c("config.R", "config.sh", "hash_util.R", "manifest_io.R", "sync_check.R",
            "name_gate.R", "bundle_util.R", "overrides.R"))
  file.copy(file.path(PROJ, "src", f), file.path(RT, "tools", f), overwrite = TRUE)
writeBin(charToRaw("x <- 1\n"), file.path(RT, "analysis", "run.R"))
writeBin(charToRaw("aggregate\n"), file.path(RT, "results", "table.tsv"))
# data_raw/ is absent entirely; the individual-level tree is the non-empty one.
writeBin(charToRaw("per-specimen\n"), file.path(RT, "results_sensitive", "scores.tsv"))
# A deliberately narrow tracked set: this fixture is about the HOST ROLE, and the
# default track_dirs would drag in the empty-subtree guard (src/ and doc/ hold
# nothing here) and fail for a reason that has nothing to do with sensitive_dir.
writeBin(charToRaw(paste0("project = role\n",
                          "track_dirs = analysis results\n",
                          "push_dirs = analysis\n",
                          "sensitive_dir = data_raw results_sensitive\n")),
         file.path(RT, "sync.conf"))

rt_run <- function(...) {
  owd <- getwd(); on.exit(setwd(owd)); setwd(RT)
  out <- suppressWarnings(system2(file.path(R.home("bin"),
           if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript"),
           shQuote(c(...)), stdout = TRUE, stderr = TRUE))
  st <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}

rw <- rt_run("tools/sync_check.R", "write")
expect(rw$status == 0L,
       paste("a host whose SECOND sensitive tree is non-empty may author the baseline",
             "without --bootstrap -", rw$out))

# ...and the mirror: only the FIRST entry non-empty works too.
unlink(file.path(RT, "results_sensitive"), recursive = TRUE)
dir.create(file.path(RT, "data_raw"), showWarnings = FALSE)
writeBin(charToRaw("raw\n"), file.path(RT, "data_raw", "specimens.tsv"))
unlink(file.path(RT, "doc", "FILE_MANIFEST.tsv"))
rw2 <- rt_run("tools/sync_check.R", "write")
expect(rw2$status == 0L,
       paste("and so may one whose FIRST sensitive tree is the non-empty one -", rw2$out))

# Neither tree non-empty: still a consumer, still refused without --bootstrap.
unlink(file.path(RT, "data_raw"), recursive = TRUE)
unlink(file.path(RT, "doc", "FILE_MANIFEST.tsv"))
rw3 <- rt_run("tools/sync_check.R", "write")
expect(rw3$status != 0L,
       "with every sensitive tree empty or absent the host is a consumer and write is refused")

## --- parsing details ------------------------------------------------------------
p <- C$read_config(wr(paste0(
  "# a comment\n",
  "   \n",
  "   project    =    spaced out   \n",
  "track_dirs = analysis   src\tdoc\n",
  "push_dirs = analysis src\n")))
expect_equal(p$project, "spaced out", "blanks around key and value are trimmed, inner ones kept")
expect_equal(p$track_dirs, c("analysis", "src", "doc"), "lists split on any whitespace, tabs included")

p2 <- C$read_config(wr("project = a = b = c\n"))
expect_equal(p2$project, "a = b = c", "only the FIRST '=' separates; the rest is value")

p3 <- C$read_config(wr("project = has # a hash\n"))
expect_equal(p3$project, "has # a hash",
             "there are no inline comments, so '#' in a value is just a character")

## --- CRLF ------------------------------------------------------------------------
crlf <- C$read_config(wr("project = windows\r\ntrack_dirs = analysis src\r\npush_dirs = analysis\r\n"))
expect_equal(crlf$project, "windows", "a CRLF config parses")
expect_equal(crlf$track_dirs, c("analysis", "src"),
             "and no directory name ends up with a 0x0D stuck to it")

## =============================================================================
if (is.null(BASH)) {
  cat("\n  !! SKIPPED — no bash, so the R/bash config agreement was NOT checked.\n")
} else {
# EVERYTHING BELOW, to the end of the file, runs only when BASH is non-NULL. Four
# inner `if (!is.null(BASH))` wrappers used to sit in here; every one of them was
# always true, and each read as though its assertions were optional when they were
# not. Removed 2026-09-10 after the guard lint found them -- two at the top level
# and two inside `for` bodies, which is why the lint descends into loops. BASH4 is
# a DIFFERENT variable (bash 4+, which stock macOS does not ship): its guards are
# live, and one of them is marked GUARD-OK below.

# Dump every setting from the bash side, in a fixed order, for comparison.
bash_cfg <- function(path) {
  scr <- file.path(tempdir(), "cfg_dump.sh")
  writeBin(charToRaw(paste0(
    ". ", shQuote(file.path(PROJ, "src", "config.sh")), "\n",
    "cfg_load ", shQuote(path), " || exit 1\n",
    "for k in $SYNC_KEYS; do eval \"v=\\$CFG_$k\"; printf '%s=%s\\n' \"$k\" \"$v\"; done\n",
    "printf 'FINGERPRINT=%s\\n' \"$(cfg_fingerprint)\"\n")), scr)
  out <- suppressWarnings(system2(BASH, shQuote(scr), stdout = TRUE, stderr = TRUE))
  st <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = out)
}
r_cfg <- function(cfg) {
  v <- vapply(names(C$.CFG_SPEC), function(k) paste(cfg[[k]], collapse = " "), character(1))
  paste0(names(C$.CFG_SPEC), "=", v)
}

## --- THE test: both parsers, one file, same answer ----------------------------
b <- bash_cfg(file.path(PROJ, "sync.conf"))
expect(b$status == 0L, paste("bash parses the live sync.conf -", paste(b$out, collapse = " ")))
got  <- b$out[!startsWith(b$out, "FINGERPRINT=")]
want <- r_cfg(live)
expect_equal(sort(got), sort(want),
             "R and bash parse the live sync.conf to IDENTICAL values, key for key")

## --- and the key LISTS themselves must not drift ------------------------------
# Two parsers with two hand-maintained key lists is how a setting comes to exist
# on one side only, which looks exactly like the setting being ignored.
bkeys <- sub("=.*$", "", got)
expect_equal(sort(bkeys), sort(names(C$.CFG_SPEC)),
             "src/config.sh's SYNC_KEYS lists exactly the keys src/config.R knows")

## --- the fingerprint the two hosts compare must match too ---------------------
fp <- sub("^FINGERPRINT=", "", b$out[startsWith(b$out, "FINGERPRINT=")])
expect_equal(fp, C$config_fingerprint(live),
             "and both compute the same fingerprint, which is what a receiver checks")

## --- agreement holds on awkward files, not just the tidy one ------------------
tricky <- wr(paste0("# comment\n\n",
                    "project =  a = b # not a comment\n",
                    "track_dirs =  analysis\tsrc   doc  \n",
                    "push_dirs = analysis\n",
                    "small_cell = 12\n"), "cfg_tricky.conf")
bt <- bash_cfg(tricky)
expect(bt$status == 0L, paste("bash parses the awkward file -", paste(bt$out, collapse = " ")))
rt <- C$read_config(tricky)
expect_equal(sort(bt$out[!startsWith(bt$out, "FINGERPRINT=")]), sort(r_cfg(rt)),
             "R and bash agree on multiple '=', tabs in lists, and '#' inside a value")
expect_equal(rt$small_cell, 12L, "and a non-default small_cell survives both parsers")

## --- agreement on a LIST-valued sensitive_dir --------------------------------
# sensitive_dir became a list on 2026-09-04. Neither the live sync.conf nor the
# awkward file above SETS it, so without this the two parsers were never compared
# on a multi-entry value -- and bash reading "data_raw results_sensitive" as one
# word is exactly the drift that makes a host silently the wrong role. It also
# pins that the key left CFG_SCALARS in config.sh, matching the chr-only rule for
# {name} substitution in config.R.
sdl <- wr(paste0("project = lists\n",
                 "sensitive_dir = data_raw  results_sensitive\tarchive_raw\n"),
          "cfg_sens_list.conf")
bs <- bash_cfg(sdl)
expect(bs$status == 0L, paste("bash parses a list-valued sensitive_dir -", paste(bs$out, collapse = " ")))
expect_equal(sort(bs$out[!startsWith(bs$out, "FINGERPRINT=")]),
             sort(r_cfg(C$read_config(sdl))),
             "R and bash agree on a multi-entry sensitive_dir, tabs and double spaces included")

# Both must refuse a SECOND entry that is tracked, not just the first.
sdbad <- wr(paste0("track_dirs = analysis src doc results_sensitive\n",
                   "push_dirs = analysis src doc\n",
                   "sensitive_dir = data_raw results_sensitive\n"), "cfg_sens_bad.conf")
expect(bash_cfg(sdbad)$status != 0L, "bash rejects a tracked SECOND sensitive dir")
expect(inherits(try(C$read_config(sdbad), silent = TRUE), "try-error"),
       "R rejects the same file")

sdempty <- wr("sensitive_dir =\n", "cfg_sens_empty.conf")
expect(bash_cfg(sdempty)$status != 0L, "bash rejects an empty sensitive_dir")
expect(inherits(try(C$read_config(sdempty), silent = TRUE), "try-error"),
       "R rejects it too -- an empty value would silently demote the secure host")

## --- T-50: a declared wharf mount reads the same in both parsers --------------
# The live sync.conf leaves wharf_local_mount unset (a comment: see sync.conf for
# why), so THE test above compares only the default. move.sh never reads the key, but an unknown or misread key is an
# error in both parsers, so they must agree on "yes" too.
wmc <- wr("wharf_local = /mnt/bianca_wharf\nwharf_local_mount = yes\n", "cfg_mount.conf")
bwm <- bash_cfg(wmc)
expect(bwm$status == 0L, paste("bash parses wharf_local_mount = yes -", paste(bwm$out, collapse = " ")))
expect_equal(sort(bwm$out[!startsWith(bwm$out, "FINGERPRINT=")]), sort(r_cfg(C$read_config(wmc))),
             "R and bash agree on a declared wharf mount, key for key")

## --- both parsers must REJECT the same files ----------------------------------
# A file one side accepts and the other refuses is worse than one both refuse:
# the hosts would then be running different configurations.
for (bad in list(c("unknown key", "push_dir = analysis\n"),
                 c("bad gate_mode", "gate_mode = sometimes\n"),
                 c("non-integer small_cell", "small_cell = five\n"),
                 c("push not tracked", "track_dirs = analysis\npush_dirs = doc\n"),
                 c("sensitive tracked", "track_dirs = analysis data_raw\npush_dirs = analysis\n"),
                 c("not an assignment", "just some words\n"),
                 c("bad wharf_local_mount", "wharf_local_mount = maybe\n"))) {
  f <- wr(bad[2], "cfg_bad.conf")
  expect(bash_cfg(f)$status != 0L, paste0("bash rejects: ", bad[1]))
  expect(inherits(try(C$read_config(f), silent = TRUE), "try-error"),
         paste0("R rejects the same file: ", bad[1]))
}


## =============================================================================
## A SECOND PROJECT, with a different layout, actually works.
##
## Until 2026-09-02 twelve of the fourteen keys were parsed, validated and then
## ignored: every module used its own hardcoded constant. Every test still passed,
## because the configured values happened to equal the hardcoded ones -- so the
## suite could not tell a working config seam from a decorative one. The
## adversarial audit found it by reading rather than by running.
##
## This exercises a layout that shares NOTHING with the host project's: different tracked
## directory names, a different manifest path, a different wharf, a different
## sensitive dir, a different small_cell. If any constant is still hardcoded, the
## run below fails.
## =============================================================================
# Forward slashes: SP is interpolated into an Rscript -e string below, and a
# Windows path with a backslash reads as an invalid escape there.
SP <- gsub("\\\\", "/", file.path(tempdir(), "second_project"))
unlink(SP, recursive = TRUE, force = TRUE)
for (d in c("code", "notes", "output", "secret", "staging"))
  dir.create(file.path(SP, d), recursive = TRUE, showWarnings = FALSE)
writeBin(charToRaw("private"), file.path(SP, "secret", "patients.rds"))
writeBin(charToRaw("x <- 1\n"), file.path(SP, "code", "run.R"))
writeBin(charToRaw("# notes\n"), file.path(SP, "notes", "readme.md"))
writeBin(charToRaw("result\n"), file.path(SP, "output", "table.tsv"))
# The tooling lives in its own directory, which is NOT one of the tracked dirs --
# that is the realistic shape, and it also proves the modules find each other by
# resolving their own location rather than by assuming "src/".
dir.create(file.path(SP, "tools"), showWarnings = FALSE)
for (f in c("config.R", "config.sh", "hash_util.R", "manifest_io.R", "sync_check.R",
            "name_gate.R", "bundle_util.R", "overrides.R", "pack_transfer.R",
            "postrun.R", "stage_review.R", "move.sh"))
  file.copy(file.path(PROJ, "src", f), file.path(SP, "tools", f), overwrite = TRUE)
writeBin(charToRaw(paste0(
  "project       = second\n",
  "track_dirs    = code notes output\n",
  "push_dirs     = code notes\n",
  "sensitive_dir = secret\n",
  "wharf_local   = staging\n",
  "wharf_bianca  = staging_b\n",
  "manifest      = notes/BASELINE.tsv\n",
  "archive_dir   = notes/baseline_history\n",
  "log_dir       = .transfers\n",
  "incoming_dir  = .incoming\n",
  "overrides     = notes/exceptions.tsv\n",
  "identifiers   = notes/ids.tsv\n",
  "gate_mode     = review\n",
  "small_cell    = 10\n",
  "deny_ext      = rds sav dta\n")), file.path(SP, "sync.conf"))
writeBin(charToRaw("name\tpattern\tnote\nsubj\t(^|[^A-Za-z0-9])SUBJ[0-9]{3}([^0-9]|$)\tthis study's id\n"),
         file.path(SP, "notes", "ids.tsv"))

sp_run <- function(...) {
  owd <- getwd(); on.exit(setwd(owd)); setwd(SP)
  out <- suppressWarnings(system2(file.path(R.home("bin"),
           if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript"),
           shQuote(c(...)), stdout = TRUE, stderr = TRUE))
  st <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}

w <- sp_run("tools/sync_check.R", "write")
expect(w$status == 0L, paste("a project with entirely different directory names baselines -", w$out))
expect(file.exists(file.path(SP, "notes/BASELINE.tsv")),
       "the manifest is written where sync.conf says, not at doc/FILE_MANIFEST.tsv")
expect(!file.exists(file.path(SP, "doc")), "and no doc/ directory is invented")
expect(grepl("code", w$out) && grepl("output", w$out),
       "and the per-subtree report names the CONFIGURED tracked dirs")

v <- sp_run("tools/sync_check.R", "verify")
expect(v$status == 0L, paste("and verifies clean against it -", v$out))

# small_cell = 10 here, so a count of 7 must HALT even though it passes at 5.
ng <- sp_run("-e", paste0("setwd('", SP, "'); source('tools/name_gate.R'); ",
                          "cat(SMALL_CELL, name_gate('output/fig_n7.png')$halt, ",
                          "name_gate('output/SUBJ104_x.png')$halt)"))
expect(any(grepl("10 TRUE TRUE", strsplit(ng$out, "\n")[[1]], fixed = TRUE)),
       paste("small_cell and the identifier shapes come from THIS project's files -", ng$out))

# deny_ext = rds sav dta: .sav is denied here and .xlsx is not -- the reverse of the
# default list, so a hardcoded denylist cannot pass this.
dn <- sp_run("-e", paste0("setwd('", SP, "'); source('tools/sync_check.R'); ",
                          "cat(.denylisted(c('output/a.sav','output/b.xlsx')))"))
expect(any(grepl("TRUE FALSE", strsplit(dn$out, "\n")[[1]], fixed = TRUE)),
       paste("the denylist is the CONFIGURED one, not a built-in -", dn$out))

# The whole point: a bundle lands in the CONFIGURED wharf.
writeBin(charToRaw("x <- 2\n"), file.path(SP, "code", "run.R"))
pk <- sp_run("tools/pack_transfer.R", "--pack")
expect(pk$status == 0L, paste("and the packer runs -", pk$out))
expect(dir.exists(file.path(SP, "staging/to_bianca")) && !dir.exists(file.path(SP, "staging_b")),
       "the packer writes to wharf_local only")
## --- {name} substitution: one template, two parsers ---------------------------
# The reason this exists: on UPPMAX the same three facts -- who you are, which
# NAISS allocation, which analysis folder -- appear in several paths, and a project
# moved between allocations should be three edits, not a hunt. The reason it is
# risky: it is a second language feature that two hand-written parsers must agree
# about, so every case below is checked in BOTH.
TMPL <- paste0("uppmax_user   = alice\n", "naiss_project = naiss2026-4-9999\n",
               "wd_local      = AliceLocal\n", "wd_bianca     = AliceBianca\n",
               "track_dirs    = analysis src doc results\n", "push_dirs     = analysis src doc\n",
               "sensitive_dir = data_raw results_sensitive\n", "wharf_local   = wharf\n",
               "wharf_bianca  = /proj/nobackup/{naiss_project}/wharf/{uppmax_user}/{uppmax_user}-{naiss_project}\n")
tf <- wr(TMPL, "cfg_tmpl.conf")
WANT_W <- "/proj/nobackup/naiss2026-4-9999/wharf/alice/alice-naiss2026-4-9999"
ct <- C$read_config(tf)
expect_equal(ct$wharf_bianca, WANT_W, "R expands {naiss_project} and {uppmax_user} in wharf_bianca")
expect_equal(ct$wharf_local, "wharf", "wharf_local is read as written")
expect_equal(c(ct$wd_local, ct$wd_bianca), c("AliceLocal", "AliceBianca"), "both wd keys read")
expect_equal(ct$sensitive_dir, c("data_raw", "results_sensitive"),
             "a value with no placeholder is untouched")
bt <- bash_cfg(tf)
expect(bt$status == 0L, paste("bash accepts the same template -", paste(bt$out, collapse = " | ")))
expect(identical(sort(r_cfg(ct)), sort(bt$out[bt$out != "" & !startsWith(bt$out, "FINGERPRINT")])),
       paste("and every expanded key matches R's, not just the wharf -",
             paste(setdiff(bt$out, r_cfg(ct)), collapse = " | ")))

# One pass only, so a value that expands INTO a brace is an error rather than a
# second round -- which makes a reference cycle impossible by construction.
for (bad in list(
    c("unknown placeholder",  "uppmax_user = x\nwharf_bianca = /w/{nope}\n"),
    c("a placeholder naming a list key", "uppmax_user = x\nwharf_bianca = /w/{track_dirs}\n"),
    c("a self-reference",     "wharf_bianca = /w/{wharf_bianca}\n"),
    c("an empty referent",    "wharf_bianca = /w/{uppmax_user}\n"),
    c("an unclosed brace",    "uppmax_user = x\nwharf_bianca = /w/{uppmax_user\n"))) {
  bf <- wr(paste0("track_dirs = analysis src doc\npush_dirs = analysis src doc\n", bad[2]),
           paste0("cfg_tmpl_bad_", gsub("[^a-z]", "", bad[1]), ".conf"))
  expect_error(C$read_config(bf), paste("R refuses", bad[1]))
  expect(bash_cfg(bf)$status != 0L, paste("and so does bash:", bad[1]))
}

## --- absolute paths: allowed for the wharf, refused for the manifest ---------
# On Bianca the wharf is on a different filesystem from the project root and
# neither contains the other, so wharf_bianca MUST be absolute there. The manifest
# and the archive must not be: both are excluded from the tracked set by RELATIVE
# path, so an absolute value would stop matching the exclusion and the manifest
# would begin tracking itself.
ABSW <- if (.Platform$OS.type == "windows") "C:/proj/nobackup/p/wharf/u/u-p"
        else "/proj/nobackup/p/wharf/u/u-p"
absok <- wr(paste0("track_dirs = analysis src doc\npush_dirs = analysis src doc\n",
                   "wharf_bianca = ", ABSW, "\n"), "cfg_abs_ok.conf")
cok <- C$read_config(absok)
expect_equal(cok$wharf_bianca, ABSW, "an absolute wharf_bianca is accepted by R")
b_ok <- bash_cfg(absok)
expect(b_ok$status == 0L, paste("...and by bash -", b_ok$out))
expect(any(grepl(paste0("wharf_bianca=", ABSW), b_ok$out, fixed = TRUE)),
       paste("with the same value -", paste(b_ok$out, collapse = " | ")))

for (k in c("manifest", "archive_dir")) {
  absbad <- wr(paste0("track_dirs = analysis src doc\npush_dirs = analysis src doc\n",
                      k, " = ", ABSW, "/x.tsv\n"), paste0("cfg_abs_bad_", k, ".conf"))
  expect_error(C$read_config(absbad), paste("R refuses an absolute", k))
  expect(bash_cfg(absbad)$status != 0L, paste("and so does bash:", k))
}

## --- retired keys are refused by name, by both parsers (T-02 5.2) ------------
# The old per-host layout is refused as a whole file, naming every retired line
# in file order, with byte-identical text from R and bash (spec 5.2). The fix is
# a whole file, not an edit: two of the old keys each split into one per host,
# and only the shared copy says which value is which host's.
retired_lines <- function(path, rows) c(
  paste0(path, ": this sync.conf uses the old per-host layout. Retired settings:"),
  vapply(rows, function(r) paste0("  line ", r[1], ": '", r[2], "'",
                                  if (r[2] == "supr_user") " (now uppmax_user)" else ""),  # RETIRED-OK: the renamed-key hint in the refusal
         character(1)),
  "Replace the whole file with the shared copy (during the migration it waits in the project root as sync.conf.new). Do not fix these lines by hand: wharf_dir and wd_name each became two keys, one per host, and only the shared copy says which value is which host's.")  # RETIRED-OK: the refusal names the retired keys by design
r_lines <- function(f) {
  e <- tryCatch({ C$read_config(f); NULL }, error = function(e) conditionMessage(e))
  if (is.null(e)) character(0) else strsplit(e, "\n", fixed = TRUE)[[1]]
}
cases <- list(
  list(nm = "supr_user alone",  # RETIRED-OK: the case name names the retired key
       rows = list(c(2, "supr_user")),  # RETIRED-OK: the refusal names the retired key
       txt = "project = r\nsupr_user = x\n"),  # RETIRED-OK: an old-layout line
  list(nm = "wd_name beside a new key",  # RETIRED-OK: the case name names the retired key
       rows = list(c(3, "wd_name")),  # RETIRED-OK
       txt = "project = r\nwharf_bianca = /w\nwd_name = x\n"),  # RETIRED-OK
  list(nm = "wharf_dir alone",  # RETIRED-OK: the case name names the retired key
       rows = list(c(1, "wharf_dir")),  # RETIRED-OK
       txt = "wharf_dir = x\n"),  # RETIRED-OK
  # the real case: a whole old-layout file, all three, interleaved with valid keys
  list(nm = "all three, in file order",
       rows = list(c(2, "supr_user"), c(4, "wd_name"), c(6, "wharf_dir")),  # RETIRED-OK
       txt = paste0("project = r\nsupr_user = u\nnaiss_project = p\nwd_name = w\n",  # RETIRED-OK
                    "track_dirs = analysis src doc results\nwharf_dir = /x\n")),  # RETIRED-OK
  # the pre-pass must win over the main loop: a retired line before an
  # otherwise-fatal line gives the retired refusal, not the later error
  list(nm = "retired line wins over a later fatal line",
       rows = list(c(1, "wharf_dir")),  # RETIRED-OK
       txt = "wharf_dir = x\ngate_mode = sometimes\n"))  # RETIRED-OK
for (cs in cases) {
  f <- wr(cs$txt, "cfg_retired.conf")
  want <- retired_lines(f, cs$rows)
  expect_equal(r_lines(f), want, paste("R refuses, naming every retired line:", cs$nm))
  b <- bash_cfg(f)
  expect(b$status != 0L, paste("bash refuses:", cs$nm))
  expect_equal(b$out[b$out %in% want], want,
               paste("with the byte-identical lines, in order:", cs$nm))
}

# Case six: a string that is not a valid key name, even though it holds retired
# words, is not a retired key. R checks the whole name ([a-z_][a-z0-9_]*); bash
# used to check only the first character, which let "wd_name wharf_dir" match  # RETIRED-OK: names the case that matched across list elements
# across two elements of the retired list and trip the refusal (2026-11-28
# review). Red before the fix on the last two assertions.
badkey <- wr(paste0("project = r\n",
                    "wd_name wharf_dir = x\n",  # RETIRED-OK: retired words inside an invalid key name
                    "track_dirs = analysis src doc results\n"), "cfg_retired_badkey.conf")
rbk <- r_lines(badkey)
expect(any(grepl("is not a valid key name", rbk)),
       "R names the invalid key, not the old layout")
expect(!any(grepl("old per-host layout", rbk, fixed = TRUE)),
       "and the retired refusal does not fire for it")
bbk <- bash_cfg(badkey)
expect(bbk$status != 0L, "bash refuses the same line")
expect(any(grepl("unknown setting", bbk$out)),
       "with its own main-loop error")
expect(!any(grepl("old per-host layout", bbk$out, fixed = TRUE)),
       "and not the retired refusal")

# The two retired lists agree: bash prints $CFG_RETIRED, R holds .CFG_RETIRED --
# so this pins the lists the code actually uses, not a copy of them.
rsl <- file.path(tempdir(), "cfg_retired_list.sh")
writeBin(charToRaw(paste0(". ", shQuote(file.path(PROJ, "src", "config.sh")), "\n",
                          "printf '%s' \"$CFG_RETIRED\"\n")), rsl)
bret <- trimws(paste(suppressWarnings(
  system2(BASH, shQuote(rsl), stdout = TRUE, stderr = TRUE)), collapse = " "))
expect(nzchar(bret), "bash names its retired list")
expect_equal(sort(strsplit(bret, " ")[[1]]), sort(C$.CFG_RETIRED),
             "the two retired lists agree, key for key")

# A retired key inside a COMMENT is not a retired key (review focus 2): the
# shipped file's old Bianca block sits commented out and must not trip the
# refusal. Green before the fix by nature, so its red run is the mutation of
# checking the raw line before the comment skip (Task 1 step 5).
cm <- wr(paste0("project = r\n",
                "#   wharf_dir = /x\n",  # RETIRED-OK: the comment must not trip the refusal
                "#   wd_name = y\n",  # RETIRED-OK
                "track_dirs = analysis src doc results\n",
                "push_dirs = analysis src doc\n"), "cfg_retired_comments.conf")
rcm <- C$read_config(cm)
expect_equal(rcm$project, "r", "R parses a file whose retired keys are only in comments")
bcm <- bash_cfg(cm)
expect(bcm$status == 0L, paste("and so does bash -", bcm$out))
expect_equal(sort(bcm$out[!startsWith(bcm$out, "FINGERPRINT=")]), sort(r_cfg(rcm)),
             "R and bash parse it to the same values")

## --- T-20: no retired key name outside its allowed places ---------------------
# The live surfaces are src/, sync.conf and the tutorial (spec 5.7); the record
# files (doc/TASKS.md, NOTES.md, doc/HANDOVER.md, doc/DECISIONS.md, doc/TASK_*.md)
# keep the old names on purpose. Every line in the haystack that names a retired
# key carries RETIRED-OK on the same line: the refusal code and messages in both
# parsers, the Task 2 fallback in move.sh, the old-layout fixtures and the
# retired-key tests above. The whole pre-T-02 config.sh fixture is exempt -- its
# sha256 is pinned. CAPTURED holds the tutorial's captured console lines, which
# may not be hand-edited; T-31 re-captures them, and the control below fails
# first, which is what forces the exemption out.
HAY <- c(list.files(file.path(PROJ, "src"), recursive = TRUE, full.names = TRUE),
         file.path(PROJ, c("sync.conf", "scenario/iris/README.md")))
HAY <- HAY[!grepl("fixtures/config_pre_t02\\.sh$", HAY)]
expect(length(HAY) > 20L, "the sweep has a haystack")
# No word boundaries in the pattern: `_` is a word character, so a bounded
# match would miss the CFG_ form of a retired key.
RX <- "supr_user|wd_name|wharf_dir|supr-user"  # RETIRED-OK: the sweep pattern itself
hits <- unlist(lapply(HAY, function(f) { l <- readLines(f, warn = FALSE)
  i <- grep(RX, l, useBytes = TRUE); if (length(i)) paste0(f, ":", i, ": ", l[i]) else character(0) }))
expect(any(grepl("src/config.R:", hits, fixed = TRUE) & grepl("RETIRED-OK", hits, fixed = TRUE)),
       "positive control: the refusal list in config.R is found by the same search")
CAPTURED <- c("  PASS  work directory                     BiancaTransfer  (matches wd_name)")  # RETIRED-OK: a captured console line, verbatim
readme <- file.path(PROJ, "scenario", "iris", "README.md")
expect(all(CAPTURED %in% readLines(readme, warn = FALSE)),
       "control: the captured line is still verbatim (T-31 re-captures it, and this fails first)")
bare <- hits[!grepl("RETIRED-OK", hits, fixed = TRUE)]
bare <- bare[!(sub("^.*?:[0-9]+: ", "", bare, perl = TRUE) %in% CAPTURED)]
expect_equal(bare, character(0),
             "no retired key name outside a RETIRED-OK line or a captured console line")

## --- the sha256 shim: there is no one portable command name -------------------
# Content identity IS this digest, so the tool that computes it is load-bearing.
# GNU sha256sum prints "<hex>  -", macOS has no sha256sum but ships
# `shasum -a 256` (same shape), and `openssl dgst -sha256` prints
# "SHA2-256(stdin)= <hex>". Normalising those is the whole job, and the only host
# that exercises the non-GNU branches is a Mac -- which this suite may never run
# on. So the branches are driven here with shims reproducing each output SHAPE.
shim_dir <- function(nm, files) {
  d <- file.path(tempdir(), nm)
  unlink(d, recursive = TRUE, force = TRUE); dir.create(d, recursive = TRUE)
  for (f in names(files)) {
    writeBin(charToRaw(files[[f]]), file.path(d, f))
    Sys.chmod(file.path(d, f), "0755")   # on MSYS the shebang is what counts
  }
  normalizePath(d, winslash = "/", mustWork = TRUE)
}
# The shims call the REAL sha256sum by absolute path: what is under test is
# config.sh's branch selection and output normalisation, not sha256 itself.
REAL_SHA <- Sys.which("sha256sum")
sha_run <- function(script) {
  f <- tempfile(fileext = ".sh"); on.exit(unlink(f), add = TRUE)
  writeBin(charToRaw(script), f)
  out <- suppressWarnings(system2(BASH, shQuote(f), stdout = TRUE, stderr = TRUE))
  st <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = trimws(paste(out, collapse = "\n")))
}
CFGSH <- shQuote(file.path(PROJ, "src", "config.sh"), type = "sh")
# The published sha256 of the six bytes "hello\n", NOT a value this R computes.
# tools::sha256sum() does not exist below R 4.5 and the floor here is R 3.6.0 --
# Bianca's -- so calling it aborted this whole file under 3.6.0 (found 2026-09-05
# by running the suite there) while the 4.x run stayed green. What is under test
# below is config.sh's branch selection and output normalisation, so the expected
# value must come from outside both R and config.sh anyway.
WANT  <- "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"

if (!nzchar(REAL_SHA)) {
  cat("\n  !! SKIPPED — no sha256sum on this host, so the shims cannot be built.\n",
      "     The three normalisation branches are NOT tested here.\n", sep = "")
} else {
  RS <- shQuote(unname(REAL_SHA), type = "sh")
  # PATH is colon-separated and a Windows absolute path CONTAINS a colon, so bash
  # would split "C:/x" into "C" and "/x". cd into the shim dir and use a relative
  # PATH entry instead: no colon, and identical on all three operating systems.
  BARE <- "#!/bin/sh\nh=$(%s)\necho \"${h%% *}\"\n"    # no external tool: PATH is empty

  # 1. macOS `shasum -a 256`: same output shape as sha256sum. PATH holds ONLY the
  #    shim, which proves detection really falls through sha256sum.
  d1 <- shim_dir("shim_shasum", list(shasum = sprintf(BARE, RS)))
  # Detection uses only shell builtins, so it can run with NOTHING else on PATH --
  # which is what proves it really falls through sha256sum rather than finding it.
  r1 <- sha_run(sprintf("cd %s || exit 1\nPATH=.; export PATH\n. %s\nhash_detect && printf '%%s' \"$HASH_TOOL\"\n",
                        shQuote(d1, type = "sh"), CFGSH))
  expect(identical(r1$out, "shasum"),
         paste("with no sha256sum on PATH, config.sh falls through to shasum -", r1$out))
  # The digest needs `cut`, so this call keeps the real PATH with the shim in front.
  r1b <- sha_run(sprintf("cd %s || exit 1\nPATH=.:$PATH; export PATH\n. %s\nHASH_TOOL=shasum\nprintf 'hello\\n' | hash_stdin\n",
                         shQuote(d1, type = "sh"), CFGSH))
  expect(identical(r1b$out, WANT),
         paste("and normalises `shasum -a 256` output to the bare digest -", r1b$out))

  # 2. openssl: "SHA2-256(stdin)= <hex>". Needs sed, so the shim only PREPENDS to
  #    PATH and the tool is named explicitly rather than detected.
  d2 <- shim_dir("shim_ossl", list(openssl = sprintf(
    "#!/bin/sh\nh=$(%s)\nprintf 'SHA2-256(stdin)= %%s\\n' \"${h%%%% *}\"\n", RS)))
  r2 <- sha_run(sprintf("cd %s || exit 1\nPATH=.:$PATH; export PATH\n. %s\nHASH_TOOL=openssl\nprintf 'hello\\n' | hash_stdin\n",
                        shQuote(d2, type = "sh"), CFGSH))
  expect(identical(r2$out, WANT),
         paste("and strips openssl's \"SHA2-256(stdin)= \" prefix to the bare digest -", r2$out))

  # 3. No tool at all. The failure that matters is the QUIET one: an empty hash
  #    compares equal to nothing, so every file would look changed -- or unchanged.
  d3 <- shim_dir("shim_none", list())
  r3 <- sha_run(sprintf("cd %s || exit 1\nPATH=.; export PATH\n. %s\nprintf 'hello\\n' | hash_stdin\n",
                        shQuote(d3, type = "sh"), CFGSH))
  expect(r3$status != 0L, "with NO sha256 tool, hash_stdin fails rather than succeeding quietly")
  expect(!grepl("^[0-9a-f]{64}$", r3$out) && grepl("no sha256 tool", r3$out),
         paste("and says so instead of printing an empty digest -", r3$out))

  # 4. The tagged form is what gets written down, and the tag must round-trip.
  r4 <- sha_run(sprintf(". %s\nprintf 'hello\\n' | hash_tagged_stdin\necho\nhash_hex \"sha256:%s\"\n",
                        CFGSH, WANT))
  expect(identical(r4$out, paste0("sha256:", WANT, "\n", WANT)),
         paste("hash_tagged_stdin tags it and hash_hex strips the tag -", r4$out))
  r5 <- sha_run(sprintf(". %s\nhash_hex \"md5:deadbeef\"\n", CFGSH))
  expect(r5$status != 0L, "and hash_hex REFUSES a foreign algorithm rather than truncating it")
  expect(grepl("not a sha256 hash", r5$out, fixed = TRUE), "saying which algorithm it wanted")
}

# GUARD-OK: both halves are environmental, not fixture. BASH4 is bash 4+, which
# stock macOS does not ship (BASH above is only 3+); and the staging dir exists
# only if the earlier bash leg produced it, which the same absence prevents.
if (!is.null(BASH4) && dir.exists(file.path(SP, "staging/to_bianca"))) {
  sbid <- list.dirs(file.path(SP, "staging/to_bianca"), recursive = FALSE, full.names = FALSE)
  # T-33, 2026-09-10: the bundle is packed from SP and placed back into SP, so
  # code/run.R already held "x <- 2\n" -- the bytes the fixture itself wrote at
  # line 393 -- before move.sh ran. move.sh found now == want, took the "already
  # placed" branch and wrote NOTHING, and the assertion below read back the
  # fixture's own write. Making the payload loop place nothing at all left it
  # green. Rewinding the file to the BASELINE content first turns the row from
  # ALREADY into UPDATE, so placement has to do the work the assertion claims.
  writeBin(charToRaw("x <- 1\n"), file.path(SP, "code", "run.R"))
  expect(identical(readBin(file.path(SP, "code/run.R"), "raw",
                           file.info(file.path(SP, "code/run.R"))$size),
                   charToRaw("x <- 1\n")),
         "fixture: the push dir is rewound to the baseline content, so the placement below is an UPDATE and not a no-op")
  # T-02: the bundle is carried to Bianca's own wharf (wharf_bianca = staging_b)
  # before the placer runs. A placer reading wharf_local would not find it here,
  # and the containment check would halt on the swap.
  dir.create(file.path(SP, "staging_b/to_bianca"), recursive = TRUE, showWarnings = FALSE)
  expect(file.rename(file.path(SP, "staging/to_bianca", sbid),
                     file.path(SP, "staging_b/to_bianca", sbid)),
         "fixture: the bundle is carried into the wharf_bianca directory")
  mv <- sh_run_sp <- suppressWarnings(system2(BASH4,
          shQuote(c(file.path(SP, "staging_b/to_bianca", sbid, "move.sh"),
                    paste0("--root=", SP), "--apply")), stdout = TRUE, stderr = TRUE))
  st <- attr(mv, "status"); if (is.null(st)) st <- 0L
  expect(st == 0L, paste("and move.sh places it using the same config -", paste(mv, collapse = " ")))
  # The WHOLE file, not the first 7 bytes: a capped read cannot see anything
  # appended past the length the test expects.
  expect(identical(readBin(file.path(SP, "code/run.R"), "raw",
                           file.info(file.path(SP, "code/run.R"))$size),
                   charToRaw("x <- 2\n")),
         "with the edit actually placed in the configured push dir")
}

}  # end: bash available
