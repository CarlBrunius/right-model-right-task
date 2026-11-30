# =============================================================================
# src/tests/test_preflight.R — the readiness screen (spec §14).
#
# preflight.R had no tests at all until 2026-09-06, which is why this file opens
# by saying what it is NOT: it does not re-check the twenty-odd conditions the
# screen reports, each of which is already tested where it is implemented. It
# asserts only the things an operator is told, ELSEWHERE, to read off this
# screen — because those are the claims that can rot without any other test
# noticing.
#
# THE WHARF LINES. Two documents send the operator here for the path to hand to
# move.sh. Until 2026-09-06 the screen named the wharf only when it was ABSENT,
# and named it as the string in sync.conf rather than as the directory that
# string resolves to. Those two omissions compound: a relative wharf key is
# correct on the workstation, fatal on Bianca — where the real wharf is on a
# different filesystem that the project root does not contain — and the word
# `wharf` reads identically in both places. The first rehearsal on real Bianca
# lost a run to exactly that: the bundle went to the true wharf, sync.conf still
# said `wharf`, and move.sh HALTed on containment (I13) comparing inodes that
# were never going to match.
#
# So the resolution is asserted against the rule move.sh's cfg_abs() applies —
# absolute as given, relative joined to the root — and not against the string in
# the config. An assertion that only checked "a wharf line exists" would have
# passed on the very output that cost the rehearsal.
#
# T-02: the screen now prints BOTH wharves, labelled, on every run, because the
# shared config holds one key per host and a readiness screen for one of them is
# a screen for the host that is not here:
#
#   wharf local:  <shown>      pack_transfer.R / stage_review.R's
#   wharf bianca: <shown>      move.sh / postrun.R's
#
# <shown> is the resolved directory, except an absent ABSOLUTE path is printed
# as the configured string (a resolver would render a POSIX-rooted path as
# C:/proj/... on Windows). The CHECKS below deduplicate by resolved path — two
# keys that resolve to one directory are checked once, labelled for both — and
# every verdict is keyed on the KEY, never on the host.
# =============================================================================

PROJ    <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
RSCRIPT <- file.path(R.home("bin"),
                     if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
# preflight.R is copied in ADDITION to the twelve files it checks for, because it
# is the thing under test and it checks its own neighbours.
TOOLS   <- c("config.R", "config.sh", "hash_util.R", "manifest_io.R", "sync_check.R",
             "name_gate.R", "bundle_util.R", "overrides.R", "pack_transfer.R",
             "postrun.R", "stage_review.R", "move.sh", "preflight.R")

run_in <- function(root, ...) {
  owd <- getwd(); on.exit(setwd(owd)); setwd(root)
  out <- suppressWarnings(system2(RSCRIPT, shQuote(c(...)), stdout = TRUE, stderr = TRUE))
  st  <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}
wr <- function(p, v) {
  dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
  writeBin(if (is.raw(v)) v else charToRaw(v), p)
}

# A host that can get as far as printing the screen. conf = NULL writes no
# sync.conf at all, which is a legitimate state (the built-in defaults apply).
#
# make_wharf exists because the two states test different things and the wrong
# default hides the bug. With the directory PRESENT, the printed path can be
# compared for exact equality. With it ABSENT -- Bianca's state at first run --
# the resolution cannot lean on the filesystem at all, and that is the case a
# normalizePath()-only implementation gets wrong: normalizePath resolves a
# relative path against the cwd only when it EXISTS, so on Linux such an
# implementation passes every present-directory assertion and then prints the
# bare word `wharf` on the one host where that word is fatal. Both states are
# therefore exercised, and the absent one asserts without normalising the leaf.
#
# demote_to_consumer() removes the sensitive tree make_fake_tree() plants. It is
# not cosmetic — an owner host FAILs on an unconfigured M1, and this file has no
# business asserting anything about a fixture's identifier shapes.
pf_host <- function(nm, conf, make_wharf = TRUE) {
  root <- make_fake_tree(file.path(tempdir(), nm),
                         list("analysis/a.R" = "code", "src/tool.R" = "tool",
                              "doc/r.md" = "docs"))
  for (f in TOOLS)
    file.copy(file.path(PROJ, "src", f), file.path(root, "src", f), overwrite = TRUE)
  demote_to_consumer(root)
  if (make_wharf)
    dir.create(file.path(root, "wharf"), recursive = TRUE, showWarnings = FALSE)
  if (!is.null(conf)) wr(file.path(root, "sync.conf"), conf)
  root
}

# The value on the screen's `wharf <label>:` line, or NA if the screen carries
# none. label is "local", "bianca", or "local = bianca" (two keys, one path).
wharf_line <- function(out, label) {
  pat <- paste0("^[[:space:]]*wharf ", label, ":")
  hit <- grep(pat, strsplit(out, "\n", fixed = TRUE)[[1]], value = TRUE)
  if (!length(hit)) NA_character_ else trimws(sub(pat, "", hit[1]))
}
abs_of <- function(p) normalizePath(p, winslash = "/", mustWork = FALSE)

## --- a relative wharf_local is named as the directory it resolves to ----------
H1 <- pf_host("pf_rel", "project    = pfrel\ngate_mode  = review\nwharf_local = wharf\n")
r1 <- run_in(H1, "src/preflight.R")
w1 <- wharf_line(r1$out, "local")

expect(!is.na(w1),
       paste("the readiness screen names the wharf at all --", r1$out))
expect_equal(w1, abs_of(file.path(H1, "wharf")),
             "a relative wharf_local is printed as the absolute directory move.sh will use")
# No wd keys in this file: the work-directory line says both are unset, and says
# so on the screen rather than inventing a comparison.
expect(any(grepl("(wd_local and wd_bianca not set in sync.conf)", r1$out, fixed = TRUE)),
       paste("with no wd keys set, the work-directory line names both as unset --", r1$out))

## --- an absolute wharf_local is passed through, not joined to the root --------
# This is the assertion that separates a real resolver from file.path(getwd(), W).
# On Bianca every correct wharf key is absolute and outside the root, so a naive
# join would corrupt precisely the case that matters and leave the relative case
# above still passing.
EXT <- file.path(tempdir(), "pf_ext_wharf")
dir.create(EXT, recursive = TRUE, showWarnings = FALSE)
EXT <- normalizePath(EXT, winslash = "/", mustWork = TRUE)
H2  <- pf_host("pf_abs", paste0("project    = pfabs\ngate_mode  = review\n",
                                "wharf_local = ", EXT, "\n"))
r2  <- run_in(H2, "src/preflight.R")

expect_equal(wharf_line(r2$out, "local"), EXT,
             "an absolute wharf_local is printed as given, not joined to the project root")

## --- the wharf is named whether or not it exists yet --------------------------
# THE CASE THAT MATTERS: Bianca at first run has no wharf directory, and that is
# precisely when the operator needs to be told which directory is meant. Asserted
# WITHOUT normalising the leaf -- absolute, ends in the configured name, and its
# parent is this project's root -- because normalising the leaf is the very thing
# a wrong implementation would get away with here.
# CAN THIS HOST TELL THE TWO IMPLEMENTATIONS APART? Measured here, not assumed,
# because the answer differs by platform and the wrong assumption makes this
# block look like proof when it is not. normalizePath(mustWork = FALSE)
# absolutises a relative path on Windows whether or not it exists (measured
# 2026-09-06: "absent" -> "C:/.../absent"), but on POSIX it hands a non-existent
# path back unchanged. So pf_abs()'s explicit join is INERT on Windows -- the
# three assertions below hold with or without it -- and is the entire fix on
# Bianca. Announced for the same reason the sha256 block announces its skip: a
# green assertion that cannot fail has already kept a file in this suite green
# for weeks once.
.np_absolutises <- local({
  d <- file.path(tempdir(), "pf_np_probe"); dir.create(d, showWarnings = FALSE)
  owd <- getwd(); on.exit(setwd(owd)); setwd(d)
  grepl("^(/|[A-Za-z]:/)", normalizePath("absent_probe", winslash = "/", mustWork = FALSE))
})
if (.np_absolutises)
  cat("\n  !! NOTE -- this platform's normalizePath() absolutises a relative path that\n",
      "     does not exist, so the three assertions below CANNOT distinguish pf_abs()'s\n",
      "     explicit join from normalizePath() alone. They are load-bearing on POSIX,\n",
      "     which is where Bianca is, and inert here. Verified by breaking pf_abs on\n",
      "     2026-09-06: all three still passed on Windows.\n", sep = "")

H4 <- pf_host("pf_absent",
              "project    = pfabsent\ngate_mode  = review\nwharf_local = wharf\n",
              make_wharf = FALSE)
r4 <- run_in(H4, "src/preflight.R")
w4 <- wharf_line(r4$out, "local")

expect(!is.na(w4) && grepl("^(/|[A-Za-z]:/)", w4),
       paste0("an absent wharf is still named, and named absolutely (got <", w4, ">)"))
expect(!is.na(w4) && grepl("/wharf$", w4),
       paste0("...and still ends in the configured directory name (got <", w4, ">)"))
expect_equal(if (is.na(w4)) NA_character_ else abs_of(dirname(w4)), H4,
             "an absent relative wharf is joined to THIS project's root")

## =============================================================================
## T-02: both wharves are checked, labelled, and the wd line says which key
## matched. Every verdict is keyed on the KEY, never on the host: a relative
## wharf_bianca is the decoy this file's header describes, and it keeps its WARN
## everywhere; the other host's wharf that is not on this host at all is
## information, not a fault.
## =============================================================================

## --- the bianca wharf is checked, and a stray in it is a FAIL -----------------
WB <- file.path(tempdir(), "pf_t02_wb")
dir.create(WB, recursive = TRUE, showWarnings = FALSE)
WB <- normalizePath(WB, winslash = "/", mustWork = TRUE)
wr(file.path(WB, "stray.txt"), "loose")
HA <- pf_host("pf_t02_wb", paste0("project      = pft02a\ngate_mode    = review\n",
                                  "wharf_bianca = ", WB, "\n"))
rA <- run_in(HA, "src/preflight.R")
aL <- strsplit(rA$out, "\n", fixed = TRUE)[[1]]
lA <- grep("bundles in flight (bianca)", aL, value = TRUE, fixed = TRUE)
expect(length(lA) == 1L,
       paste("the screen carries one bundles-in-flight line for the bianca wharf --", rA$out))
expect(any(grepl("FAIL", lA) & grepl("loose file", lA)),
       paste("a loose file at the bianca wharf root is a FAIL on its own labelled line --", rA$out))

## --- an absent absolute wharf, with no part of the path on this host ----------
# Review Focus 4's POSIX twin: a root name that cannot exist on any host, UPPMAX
# included. The guard pins the fixture premise; on a host where that root did
# exist, this case would be the "absent under existing" one below.
expect(!dir.exists("/t02-no-such-root-7c1e"),
       "fixture premise: /t02-no-such-root-7c1e does not exist on this host")
HB <- pf_host("pf_t02_absent_abs",
              "project      = pft02b\ngate_mode    = review\nwharf_bianca = /t02-no-such-root-7c1e/nobackup/wharf/u/u-t02\n")
rB <- run_in(HB, "src/preflight.R")
bL <- strsplit(rB$out, "\n", fixed = TRUE)[[1]]
lB <- grep("wharf writable (bianca)", bL, value = TRUE, fixed = TRUE)
expect(length(lB) == 1L,
       paste("the screen carries one writable line for the bianca wharf --", rB$out))
expect(any(grepl("PASS", lB) & grepl("not on this host", lB)),
       paste("an absolute wharf_bianca with no part of the path on this host is informational, not a WARN or FAIL --", rB$out))
bAll <- grep("(bianca)", bL, value = TRUE, fixed = TRUE)
expect(length(bAll) >= 1L,
       paste("the screen talks about the bianca wharf at all --", rB$out))
expect(!any(grepl("^  (WARN|FAIL)", bAll)),
       "no line about the bianca wharf is a WARN or FAIL while none of its path is on this host")
expect_equal(wharf_line(rB$out, "bianca"),
             "/t02-no-such-root-7c1e/nobackup/wharf/u/u-t02",
             "an absent absolute wharf is printed as the configured string, not re-rooted to this drive")

## --- a mistyped absolute wharf, with an existing ancestor: a WARN -------------
WT <- file.path(tempdir(), "pf_t02_wt_root")
dir.create(WT, recursive = TRUE, showWarnings = FALSE)
WT <- normalizePath(WT, winslash = "/", mustWork = TRUE)
HC <- pf_host("pf_t02_wt", paste0("project      = pft02c\ngate_mode    = review\n",
                                  "wharf_bianca = ", file.path(WT, "typo", "wharf"), "\n"))
rC <- run_in(HC, "src/preflight.R")
cL <- strsplit(rC$out, "\n", fixed = TRUE)[[1]]
lC <- grep("wharf writable (bianca)", cL, value = TRUE, fixed = TRUE)
expect(length(lC) == 1L,
       paste("the screen carries one writable line for the bianca wharf --", rC$out))
expect(any(grepl("WARN", lC) & grepl("absent under existing", lC)),
       paste("an absolute wharf whose path is partly here is a WARN naming the existing ancestor --", rC$out))
expect(any(grepl(WT, lC, fixed = TRUE)),
       paste("...and it names the ancestor that is actually here --", lC))

## --- the decoy: a relative wharf_bianca keeps its WARN everywhere --------------
HD <- pf_host("pf_t02_decoy",
              "project      = pft02d\ngate_mode    = review\nwharf_local = wl\nwharf_bianca = wb\n",
              make_wharf = FALSE)
rD <- run_in(HD, "src/preflight.R")
dL <- strsplit(rD$out, "\n", fixed = TRUE)[[1]]
dl <- grep("wharf writable (local)", dL, value = TRUE, fixed = TRUE)
db <- grep("wharf writable (bianca)", dL, value = TRUE, fixed = TRUE)
expect(length(dl) == 1L && length(db) == 1L,
       paste("the screen carries one writable line per distinct wharf --", rD$out))
expect(any(grepl("PASS", dl) & grepl("pack_transfer.R creates it", dl)),
       paste("an absent relative wharf_local is PASS: the packer creates it on the workstation when it first packs --", rD$out))
expect(any(grepl("WARN", db) & grepl("wharf_bianca", db)),
       paste("an absent relative wharf_bianca is the decoy and keeps its WARN, naming the key --", rD$out))

## --- one path, both keys: checked once, counted once ---------------------------
HE1 <- pf_host("pf_t02_dup1", "project    = pft02e1\ngate_mode  = review\n")
wr(file.path(HE1, "wharf", "stray.bin"), "x")
HE2 <- pf_host("pf_t02_dup2", "project    = pft02e2\ngate_mode  = review\n")
rE1 <- run_in(HE1, "src/preflight.R")
rE2 <- run_in(HE2, "src/preflight.R")
eL <- strsplit(rE1$out, "\n", fixed = TRUE)[[1]]
lE <- grep("bundles in flight", eL, value = TRUE)
expect(length(lE) == 1L,
       paste("two wharf keys resolving to one path give ONE bundles-in-flight line, not two --", rE1$out))
expect(any(grepl("(local = bianca)", lE, fixed = TRUE) & grepl("FAIL", lE)),
       paste("...and the single line carries both labels and the loose-file FAIL --", rE1$out))
pf_tally <- function(out) {
  s <- grep("pass, [0-9]+ warn, [0-9]+ FAIL", strsplit(out, "\n", fixed = TRUE)[[1]], value = TRUE)
  as.integer(sub(".*warn, ([0-9]+) FAIL$", "\\1", s[1]))
}
expect_equal(pf_tally(rE1$out) - pf_tally(rE2$out), 1L,
             "the loose file adds exactly one FAIL: the shared wharf is counted once")

## --- the work-directory line says which wd key matched -------------------------
HF <- pf_host("pf_t02_wdb", paste0("project     = pft02f\ngate_mode   = review\nwd_bianca  = pf_t02_wdb\n"))
rf <- run_in(HF, "src/preflight.R")
fL <- strsplit(rf$out, "\n", fixed = TRUE)[[1]]
lf <- grep("work directory", fL, value = TRUE)
expect(length(lf) == 1L, paste("the screen carries one work-directory line --", rf$out))
expect(any(grepl("(matches wd_bianca)", lf, fixed = TRUE)),
       paste("a directory named by wd_bianca reports that key as the match --", rf$out))

HG <- pf_host("pf_t02_wdboth", paste0("project     = pft02g\ngate_mode   = review\nwd_local   = pf_t02_wdboth\nwd_bianca  = pf_t02_wdboth\n"))
rg <- run_in(HG, "src/preflight.R")
gL <- strsplit(rg$out, "\n", fixed = TRUE)[[1]]
lg <- grep("work directory", gL, value = TRUE)
expect(length(lg) == 1L, paste("the screen carries one work-directory line --", rg$out))
expect(any(grepl("(matches wd_local and wd_bianca)", lg, fixed = TRUE)),
       paste("a directory named by BOTH keys says both matched --", rg$out))

HH <- pf_host("pf_t02_wdnone", "project     = pft02h\ngate_mode   = review\nwd_local   = wrong-l\nwd_bianca  = wrong-b\n")
rh <- run_in(HH, "src/preflight.R")
hL <- strsplit(rh$out, "\n", fixed = TRUE)[[1]]
lh <- grep("work directory", hL, value = TRUE)
expect(length(lh) == 1L, paste("the screen carries one work-directory line --", rh$out))
expect(any(grepl("WARN", lh) & grepl("wd_local = 'wrong-l'", lh, fixed = TRUE) &
           grepl("wd_bianca = 'wrong-b'", lh, fixed = TRUE)),
       paste("a directory matching neither key is a WARN naming both --", rh$out))

## --- Review Focus 4: a drive-form wharf_local on a drive that is not here ------
expect(!dir.exists("Q:/"), "fixture premise: the Q: drive is not on this host")
HJ <- pf_host("pf_t02_q", "project      = pft02j\ngate_mode    = review\nwharf_local = Q:/nowhere/wharf\n")
rj <- run_in(HJ, "src/preflight.R")
jL <- strsplit(rj$out, "\n", fixed = TRUE)[[1]]
lj <- grep("wharf writable (local)", jL, value = TRUE, fixed = TRUE)
expect(length(lj) == 1L,
       paste("the screen carries one writable line for the local wharf --", rj$out))
expect(any(grepl("PASS", lj) & grepl("not on this host", lj)),
       paste("a drive-form wharf_local whose drive is not here is informational, on Windows and POSIX alike --", rj$out))

## --- no readable config: say what is wrong, and finish the screen -------------
# An unknown key is an error in both parsers by design (a typo that silently
# changed nothing would be the worst way for a setting about what leaves a secure
# environment to fail), so this is the state a hand-edited sync.conf lands in --
# which, at a workshop where everyone edits three lines by hand on two hosts, is
# not an exotic case.
#
# Three things are owed here, and before 2026-09-06 the tool delivered none of
# them: name the offending setting, not merely the fact that reading failed; do
# not end in a raw R error, in the one tool whose header promises to "report
# every problem in one pass"; and invent no wharf path when there is no
# configuration to derive one from.
H3 <- pf_host("pf_badconf", "project    = pfbad\nnot_a_key  = 1\n")
r3 <- run_in(H3, "src/preflight.R")

expect(grepl("sync.conf could not be read", r3$out, fixed = TRUE),
       paste("an unreadable sync.conf is reported as a FAIL, not thrown --", r3$out))
expect(grepl("unknown setting 'not_a_key'", r3$out, fixed = TRUE),
       paste("...and the screen names the setting at fault, not just the failure --", r3$out))
expect(!grepl("Execution halted", r3$out, fixed = TRUE),
       paste("...and does not end in a raw R error --", r3$out))
expect(grepl("[0-9]+ pass, [0-9]+ warn", r3$out),
       paste("...and still reaches a tally, so the operator knows where it stopped --", r3$out))
expect(is.na(wharf_line(r3$out, "local")) && is.na(wharf_line(r3$out, "bianca")),
       "with no readable config there is no wharf to name, and none is invented")

## --- a retired key is a FAIL line with the message, not a raw error -----------
# Review focus 5: the screen the operator reads at migration step 5. An old
# per-host file must end up as one FAIL carrying the refusal -- which names the
# file and the fix -- with the tally still standing, not as a raw R error that
# stops the screen where the migration story stops.
H6 <- pf_host("pf_retired",
              paste0("project       = pfretired\n",
                     "supr_user     = alice\n",  # RETIRED-OK: an old-layout line
                     "naiss_project = naiss2026-0-0000\n",
                     "wd_name       = pfretired\n",  # RETIRED-OK
                     "wharf_dir     = wharf\n"))  # RETIRED-OK
r6 <- run_in(H6, "src/preflight.R")

expect(grepl("sync.conf could not be read", r6$out, fixed = TRUE),
       paste("a retired key is reported as a FAIL, not thrown --", r6$out))
expect(grepl("uses the old per-host layout", r6$out, fixed = TRUE),
       paste("...and the screen carries the refusal, which names the fix --", r6$out))
expect(!grepl("Execution halted", r6$out, fixed = TRUE),
       paste("...and does not end in a raw R error --", r6$out))
expect(grepl("[0-9]+ pass, [0-9]+ warn", r6$out),
       paste("...and still reaches a tally, so the operator knows where it stopped --", r6$out))

## --- preflight finds the bash the suite finds ---------------------------------
# Two lookups exist: preflight.R's (the operator's) and helpers.R's find_bash()
# (the suite's). On 2026-11-25 they disagreed on a Windows workstation with Git
# for Windows installed per-user (%LOCALAPPDATA%\Programs\Git) and WSL present:
# Sys.which("bash") returns System32\bash.exe there, ahead of PATH, so preflight
# took the WSL launcher and FAILed bash, shell utilities, content identity and
# C-locale ordering -- while this suite, which already listed the per-user path,
# ran green on the same machine. Both pick the first candidate of the highest
# version, so if their lists agree they name the same file. Asserting that
# agreement, rather than the per-user path itself, pins the defect class: any
# future drift between the two lists fails here on whatever machine exposes it.
H5 <- pf_host("pf_bash", "project    = pfbash\ngate_mode  = review\nwharf_local = wharf\n")
r5 <- run_in(H5, "src/preflight.R")
B5 <- find_bash()
bl <- grep("^  [A-Z]{4}  bash {2,}", strsplit(r5$out, "\n", fixed = TRUE)[[1]], value = TRUE)
expect(length(bl) == 1L,
       paste("the readiness screen carries exactly one `bash` check line --", r5$out))
# GUARD-OK: environmental. With no bash 4+ anywhere the suite looks, there is no
# reference choice to agree with; the else branch announces the skip.
if (!is.null(B5) && length(bl) == 1L) {
  expect(grepl("^  PASS  bash ", bl),
         paste0("preflight's bash check PASSes on a host where the suite found bash 4+ at ",
                B5, " (got <", bl, ">)"))
  expect(grepl(B5, bl, fixed = TRUE),
         paste0("...and names the same bash the suite chose, ", B5, " (got <", bl, ">)"))
} else {
  cat("\n  !! NOTE -- preflight/suite bash agreement NOT checked: ",
      if (is.null(B5)) "the suite found no bash 4+" else "no single bash line on the screen",
      "\n", sep = "")
}
