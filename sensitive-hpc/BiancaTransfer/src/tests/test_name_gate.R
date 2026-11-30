# =============================================================================
# src/tests/test_name_gate.R — spec sec 13 M1/M2.
#
# Weighted towards the two failure modes the spec records as REAL defects found
# in test, because both are the kind that pass a casual reading:
#
#   1. \b as the M2 lookaround. "_" is a word character, so \b never fires inside
#      "_n3" and the token is missed -- the gate silently passes the exact file
#      it exists to stop.
#   2. "any number below 5" as the M2 rule. That HALTs 10 of this project's own
#      files, including every 01_/02_/03_ script. A gate that cries wolf on the
#      source tree gets switched off, so a false positive here is a real defect,
#      not a conservative default.
# =============================================================================
# ONE source() line, and that is the assertion. content_gate() calls hash_mode(),
# which lives in hash_util.R; until T-35 this file had to source that itself,
# because name_gate.R brought in config.R for itself and nothing else. It no
# longer does -- see the T-35 block at the foot of this file, which is what
# actually holds the line, since by the time this file runs hash_mode() is in the
# global environment anyway (test_hash_util.R sorts earlier).
source("src/name_gate.R")

# The shapes come from the FIXTURE, replacing whatever this project configured.
# Two reasons, both learned when the tooling was lifted into a reusable template:
# a fresh project's doc/identifiers.tsv is legitimately EMPTY, so a suite that
# depends on it cannot run on the template it ships as; and real shapes describe a
# live cohort's ID format, which is disclosive in a way a public test suite must
# not be. name_gate.R looks M1_SHAPES up in the global environment at call time,
# which is what makes this substitution possible at all.
.fix <- .read_identifiers(file.path("src", "tests", "fixtures", "identifiers.tsv"))
stopifnot(!is.null(.fix), length(.fix) > 0L)
assign("M1_SHAPES", .fix, envir = globalenv())
assign(".M1_RAW",   .fix, envir = globalenv())

pass <- function(p) !name_gate(p)$halt
rules <- function(p) paste(sort(name_gate(p)$findings$rule), collapse = ",")

## --- M1: identifier shapes, unconditional ------------------------------------
expect(!pass("results/PCA_outlier_SUBJ0423.png"), "a bare subject code halts")
expect(!pass("results/ACME-BLH-CASE-004.tsv"),  "a site/group/number code halts")
expect(!pass("results/P90210_101.rds"),         "an external platform's sample id halts")
expect(!pass("out/CASE304_delta.csv"),          "group+number halts")
expect(!pass("out/GUT_CASE_summary.tsv"),       "a compartment/group token with no digits halts")
expect_equal(rules("results/P90210_101.rds"), "M1:seq_sample",
             "the finding names WHICH shape matched")

# A directory component discloses exactly as well as a filename does.
expect(!pass("results/SUBJ0423/fig.png"), "an identifier in a DIRECTORY component halts")
expect_equal(name_gate("results/SUBJ0423/fig.png")$findings$component, "SUBJ0423",
             "and the finding points at the offending component, not the whole path")

# The bare-list shape added 2026-08-28.
expect(!pass("notes/subjects: 304, 315.txt"), "a bare id list after a count marker halts")

## --- M1 has no override ------------------------------------------------------
# M2 is a threshold; M1 is a prohibition. Conflating them was the defect that
# prompted splitting the rules in the first place (spec sec 19).
expect(!pass("results/SUBJ0423_n99.png"),
       "a large count does not rescue a name that also carries an identifier")

## --- M2: only count-SHAPED tokens, and only below the threshold --------------
expect(!pass("results/within_DR_V2_n3_lm.png"), "n3 halts (spec's worked example)")
expect( pass("results/within_DR_V2_n5_lm.png"), "n5 passes -- 5 is the threshold, not below it")
expect(!pass("results/fig_n=4.png"),            "n=4 halts")
expect(!pass("results/fig_n_2.png"),            "n_2 halts")
expect(!pass("results/cohort_3subjects.csv"),   "3subjects halts")
expect(!pass("results/tab_2_cases.tsv"),        "2 cases halts")
expect( pass("results/tab_19_cases.tsv"),       "19 cases passes")
expect( pass("results/summary_n12_subjects.txt"), "n12 passes")

# THE \b TRAP. "_n3" has no word boundary before the n, so a \b-based rule reads
# this as clean. If this test ever passes with a \b implementation, the gate is
# not doing its job.
expect(!pass("results/within_DR_V2_n3_lm.png"), "underscore-prefixed _n3 is FOUND (not a \\b boundary)")
expect(!pass("a_n1_b.png"),  "_n1_ between underscores is found")
expect(!pass("x-n2-y.png"),  "-n2- between hyphens is found")

## --- M2 must not fire on incidental numbers ----------------------------------
# Every one of these HALTs under the naive "any number < 5" reading.
# Ordinary names from a real analysis tree. The numbers in them -- step numbers,
# a version, an amplicon region, a report revision -- are every bit as "a digit
# below 5" as a cell count is, which is why the naive rule HALTed all of them.
tracked_like <- c("analysis/01_wrangling_16S.R", "analysis/02_export.R",
                  "analysis/03_extract_clinical.R", "analysis/05_model_v2.R",
                  "analysis/05b_permutation_tests.R", "analysis/06_LinDA_CLR-lmer.R",
                  "src/hash_util.R", "doc/technical_report_v6.md",
                  "results/export/SYN_feature-table.tsv",
                  "results/summary_top_variables.txt")
for (p in tracked_like) expect(pass(p), paste0("no false positive on ", basename(p)))

# Cohort-level group sizes are in the protocol and the report already, and clear
# the threshold on the rule alone (spec sec 13 scope rule).
expect(pass("doc/DR-TB baseline 19 cases.md"), "a cohort-level group size passes")

## --- the real tracked tree: zero false positives -----------------------------
# The regression target the spec states outright. If this fails, the gate is
# unusable in practice regardless of how correct it looks in isolation.
real <- character(0)
for (d in c("analysis", "src", "doc", "results"))
  if (dir.exists(d)) real <- c(real, list.files(d, recursive = TRUE, full.names = TRUE))
g <- name_gate(real)
# A guard against a VACUOUS pass: zero findings over zero paths proves nothing.
# The bound is deliberately loose -- it asserts "a real tree was walked", not the
# size of any particular project's.
expect(length(real) > 20L,
       paste("the tracked tree was actually scanned (", length(real), "paths )"))
expect_equal(nrow(g$findings), 0L,
             sprintf("ZERO false positives across %d real tracked paths", length(real)))

## --- assert_name_gate() is the thing callers use -----------------------------
expect(inherits(try(assert_name_gate("results/SUBJ0423.png"), silent = TRUE), "try-error"),
       "assert_name_gate() halts on a failing name")
msg <- tryCatch({ assert_name_gate("results/SUBJ0423.png"); "" },
                error = function(e) conditionMessage(e))
expect(grepl("M1:subject_code", msg, fixed = TRUE), "the halt says which rule fired")
# The message used to say "M1 has no override", which stopped being true when
# doc/sensitivity_overrides.tsv was added and postrun learned to honour it. A halt
# that denies the only mechanism for resolving it sends the operator to edit
# M1_SHAPES instead -- a silent, permanent widening in place of one pinned row.
expect(grepl("sensitivity_overrides.tsv", msg, fixed = TRUE),
       "and points at the reviewed-override file, which is the only way to release an M1 hit")
expect(!grepl("no override", msg, fixed = TRUE),
       "and no longer claims M1 cannot be overridden, which has been false since that file existed")
expect(is.list(suppressWarnings(assert_name_gate(c("doc/a.md", "src/b.R")))),
       "and returns quietly when every name is clean")

## --- exemptions are by path and are currently empty --------------------------
expect_equal(length(NAME_GATE_EXEMPT), 0L,
             "no exemption is in force (the cohort-flow case below is a CONTENT case, not a name case)")
expect(pass("results/cohort_flow.txt"),
       "a cohort-flow record passes on its NAME -- ids like these live in CONTENTS")
expect(name_gate("results/SUBJ0423.png", exempt = character(0))$halt,
       "with no exemption the identifier halts")
expect(!name_gate("results/SUBJ0423.png", exempt = "results/SUBJ0423.png")$halt,
       "an exemption, when given, suppresses that exact path")

## --- the CONTENT-scan exemption list, and how it matches ---------------------
# T-33, 2026-09-10. `NAME_GATE_EXEMPT`'s length is pinned four lines above;
# `CONTENT_GATE_EXEMPT`'s was pinned by nothing, and the D24 tripwire below
# cannot see it -- that loop records a file only when `cg$scanned` is TRUE, and
# an exempted file never gets scanned, so it never enters the set the tripwire
# reads. Appending "src/config.R" to the list in name_gate.R left this whole file
# at 63 passed, 0 failed: the D24 narrowing, reintroduced through the other door.
#
# CLAUDE.md is explicit that nothing may join this list without a DECISIONS.md
# entry, and the reason is not tidiness: these three files are exempt because
# their CONTENT is a description of what the scan looks for, which is true of
# nothing else. So the list is pinned exactly.
expect_equal(sort(CONTENT_GATE_EXEMPT),
             sort(c("doc/identifiers.tsv", "doc/allowlist.tsv",
                    "doc/sensitivity_overrides.tsv")),
             "the content-scan exemption is EXACTLY the three policy files -- a fourth needs a DECISIONS.md entry, and nothing else in this suite would notice one")

# ...and it matches by CONFIGURED PATH, not by basename. name_gate() has this
# negative test (the line above); content_gate() had none, because every fixture
# in the suite puts its policy files at their configured paths, where the two
# rules are observationally identical. Changing `path %in% exempt` to
# `basename(path) %in% basename(exempt)` also left this file at 63 passed, 0
# failed -- and would let any file named identifiers.tsv, anywhere in a tracked
# tree, out past the content scan unread. Invariant 1, and name_gate.R:170 says
# in as many words that the distinction is load-bearing.
expect(isTRUE(content_gate("doc/identifiers.tsv")$exempt),
       "the configured policy path IS exempt from the content scan")
expect(!isTRUE(content_gate("analysis/identifiers.tsv")$exempt),
       "...but the same BASENAME somewhere else is NOT -- the tutorial's answer key at scenario/iris/reference/identifiers.tsv must be judged like any other file")
expect(name_gate("results/SUBJ0423.png", exempt = "results/other.png")$halt,
       "and an exemption for a DIFFERENT path does not suppress it")

## --- D24, AS REVERSED 2026-09-09: the content scan's scope is UNIFORM --------
## For one day M2 did not read the contents of the tool's own files. D24 records
## why that was tried and why it was reversed; the assertions here pin the state
## it was reversed TO, and one of them exists to make a future re-narrowing fail.
##
## The decisive argument was structural, not aesthetic: gate 4 is only ever
## called on files AHEAD of the baseline, so the exemption could only fire on a
## tool file created or edited ON THE SECURE HOST -- precisely the population for
## which "it arrived inbound, so it is not a data artefact" is false. An
## unchanged tool file is never scanned because it is never in a bundle at all.

# THE GATE WITHHOLDS ITS OWN SOURCE, and that is now the accepted, documented
# cost rather than a defect. This file's contents carry an M2 token in the
# comment that documents the M2 rule (the `_n3` example above).
expect(content_gate("src/name_gate.R")$halt,
       "the content scan reads the tool's own source like anything else -- it withholds THIS file, on the token in the comment that documents the rule")
expect(isTRUE(content_gate("src/name_gate.R")$scanned),
       "PRECONDITION: the bytes really were read, so the halt above is a finding and not an unreadable file")
expect_equal(content_gate("doc/DECISIONS.md")$rules_applied, c("M1", "M2"),
             "a doc/ file is scanned for both families")
expect_equal(content_gate("src/name_gate.R")$rules_applied, c("M1", "M2"),
             "...and so is the tool's own source: the scope is uniform")

# THE RE-NARROWING TRIPWIRE. This is the assertion that would have to be deleted
# to reintroduce an exemption, which is the point: `rules_applied` is the report
# a reviewer reads, so a narrowing that did not update it would be silent. Swept
# over the real tracked tree rather than one file, and guarded against a vacuous
# pass over an empty set.
.scanned <- list()
for (d in c("analysis", "src", "doc", "results")) {
  if (!dir.exists(d)) next
  for (f in list.files(d, recursive = TRUE, full.names = TRUE)) {
    cg <- content_gate(f)
    if (isTRUE(cg$scanned)) .scanned[[f]] <- paste(cg$rules_applied, collapse = "+")
  }
}
expect(length(.scanned) > 10L,
       paste("PRECONDITION: a real tree was scanned (", length(.scanned), "files read )"))
expect(all(unlist(.scanned) == "M1+M2"),
       paste("TRIPWIRE: every file whose bytes were read reports BOTH families --",
             "a narrowing that did not say so in the report would fail here.",
             "Offenders:", paste(names(.scanned)[unlist(.scanned) != "M1+M2"], collapse = ", ")))

# The four branches that never read a byte report NO rule family, and the field
# is present on every one of them. identical(), not expect_equal, because NULL
# and character(0) both render as an empty vector and the message would teach
# the next reader nothing.
expect(identical(content_gate(CONTENT_GATE_EXEMPT[1])$rules_applied, character(0)),
       "an exempt policy file reports character(0) rule families -- nothing read it, and NULL would be indistinguishable from a misspelled field name")
expect(identical(content_gate("src/no_such_file_at_all.R")$rules_applied, character(0)),
       "and so does an absent file: the field is present on every branch, including the ones that never open the file")

expect(name_gate("src/within_DR_V2_n3_lm.R")$halt,
       "GATE 2 IS UNTOUCHED by any of this: the same token in a PATH halts, because a name discloses through a listing (I5)")

# CONTENT-M1 HAD NO POSITIVE CONTROL IN THIS FILE, and until 2026-09-09 that was
# true of the whole file: deleting the M1 loop inside content_gate() left all 57
# assertions green. Found by the vacuity sweep; the mutation is recorded in D24.
.m1probe <- tempfile(fileext = ".R")
writeBin(charToRaw('subject_id <- "SUBJ0423"\n'), .m1probe)
expect(any(grepl("^content:M1", content_gate(.m1probe)$findings$rule)),
       "POSITIVE CONTROL: content-M1 fires at all -- without this, every !halt assertion here is blind to the M1 loop being deleted")
expect(content_gate(.m1probe)$halt,
       "...and an identifier in a file's CONTENTS halts, wherever that file lives")
unlink(.m1probe)

## --- T-35: the gate must load ALONE ------------------------------------------
## assert_name_gate()'s own comment says "the gate must stay usable alone", and
## until 2026-09-09 one of the module's two entry points was not: name_gate.R
## sourced config.R for itself but NOT hash_util.R, and content_gate() calls
## hash_mode(). Every caller -- postrun.R, this file, test_postrun.R,
## test_iris_scenario.R -- happened to load hash_util.R first for its own
## reasons, so a bare source("src/name_gate.R") died on the first content_gate()
## call and nothing here could see it.
##
## IT CANNOT BE TESTED IN THIS PROCESS. test_hash_util.R sorts earlier and leaves
## hash_mode() in the global environment, so by the time this file runs the
## function is present whatever name_gate.R does or does not source. A fresh
## Rscript sourcing ONLY name_gate.R is the smallest thing that can tell the two
## apart -- which is also why the defect survived a full suite for a day.
##
## scanned=TRUE, not merely "no error": it is the branch that CALLS hash_mode()
## and acts on its answer, so an assertion on the error alone would still pass
## against a stub that returned nothing useful.
RSCRIPT <- file.path(R.home("bin"),
                     if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
# Forward slashes: the path is interpolated into an Rscript -e string, where a
# Windows backslash reads as an invalid escape (the same note as test_config.R).
.alone_probe <- gsub("\\\\", "/", tempfile(fileext = ".txt"))
writeBin(charToRaw("a plain text file, nothing disclosive\n"), .alone_probe)
.alone <- suppressWarnings(system2(RSCRIPT,
  shQuote(c("-e", paste0("source('src/name_gate.R'); ",
                         "cat('probe:scanned=', isTRUE(content_gate('", .alone_probe,
                         "')$scanned), '\\n', sep = '')"))),
  stdout = TRUE, stderr = TRUE))
.alone <- paste(.alone, collapse = " | ")
unlink(.alone_probe)
expect(grepl("probe:scanned=TRUE", .alone, fixed = TRUE),
       paste0("source('src/name_gate.R') ALONE is enough to call content_gate() -- ",
              "the module carries its own hash_util.R (T-35). Subprocess said: ", .alone))

## --- T-04: WHY the contents were not read, and the label that says so --------
## Until 2026-09-09 content_gate() had one word for three situations, and for one
## of them the word was FALSE. hash_mode() (hash_util.R) decides on the EXTENSION
## alone against a fixed ten-item TEXT_EXT and never opens the file, so `.svg`,
## `.py`, `.qmd`, `.sql`, `.html` and every extensionless file were reported as
## "binary -- contents cannot be scanned". A .svg is plain text: it holds one
## coordinate pair per point and whatever label was put on it, and the tool could
## have read every byte. Saying "cannot be scanned" of it is a claim about a file
## nobody opened -- the T-03 defect class inverted, a report describing a check it
## did not do rather than one it did.
##
## The remedy is a label that says only what the tool knows, so `reason` now
## separates: cannot read it (binary bytes), did not read it (extension not on
## the list), would not read it (over the size cap). NOTHING ABOUT WHAT TRAVELS
## CHANGES HERE -- the verdict vocabulary is untouched, deliberately, because the
## bundle selects rows by verdict EQUALITY in three places and a fourth verdict
## none of them consumed would yield a file in no CONTENTS.tsv, no WITHHELD.tsv
## and no REVIEW.md. Whether an unread file should still travel is the open half
## of T-04 and is not decided here.
##
## T-37 (D28, 2026-11-26) took the middle situation away: a file with an unlisted
## extension whose bytes sniff as text is now READ, so `unlisted-ext` is no
## longer a reason content_gate() gives. Two remain: binary, and too-large.
.t04 <- function(bytes, ext) {
  p <- tempfile(fileext = ext)
  writeBin(bytes, p)
  on.exit(unlink(p), add = TRUE)
  content_gate(p)
}

# THE ONE THAT MOTIVATED THIS -- and since T-37 (D28) it is READ, not just
# labelled. A file whose extension is not in TEXT_EXT but whose first 8 KiB sniff
# as text (no NUL, valid UTF-8) falls through to the scan. The `unlisted-ext`
# reason is gone: what it described no longer happens. A point label in a figure
# is the case: an identifier written beside a point must be a finding.
.svg <- .t04(charToRaw("<svg><text x='1' y='2'>SUBJ0423</text></svg>\n"), ".svg")
expect_equal(.svg$reason, "scanned",
             "T-37: a .svg whose bytes look like text is scanned, though svg is not in TEXT_EXT")
expect(.svg$halt && any(grepl("^content:M1", .svg$findings$rule)),
       "T-37: ...and an identifier used as a point label is a content:M1 finding")
expect_equal(hash_mode("results/fig.svg"), "binary",
             "T-37: ...and TEXT_EXT is untouched, so the manifest `mode` of every existing .svg stays as it was (D28)")

# Not only unlisted extensions: a name with no extension at all is read the same way.
.noext <- .t04(charToRaw("stratum B n=3\n"), "")
expect(.noext$halt && "content:M2:small_count" %in% .noext$findings$rule,
       "T-37: an extensionless text file is scanned, and `n=3` in it is a finding")

# The sniff sees 8 KiB. A NUL past that window used to be T-44's R error; after
# T-44 the reading path deletes it, so the file is scanned in full.
.late <- .t04(c(charToRaw(strrep("a", 9000)), as.raw(0L), charToRaw(" n=3\n")), ".svg")
expect(.late$halt && "content:M2:small_count" %in% .late$findings$rule,
       "T-37: a NUL after the sniff window neither errors nor blinds the scan of an unlisted-ext file")

# THE BOUNDARY OF THE SNIFF, pinned so that a change to it is a decision: a
# latin-1 byte in the first 8 KiB is not valid UTF-8, so an unlisted-ext file
# carrying one is called binary and goes unread. It errs toward "binary", which
# sends the operator to LOOK (D25); a .txt with the same byte IS read (T-44).
.lat1 <- .t04(c(charToRaw("a"), as.raw(0xE5), charToRaw(" n=3\n")), ".svg")
expect_equal(.lat1$reason, "binary",
             "T-37: an unlisted-ext file with a non-UTF-8 byte in its first 8 KiB is reported binary, unread")

# The negative control: a real binary is still called binary. Without this, the
# fix could have relabelled EVERYTHING as text and both assertions above pass.
.png <- .t04(as.raw(c(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x00, 0x00, 0x0a)), ".png")
expect_equal(.png$reason, "binary",
             "a NUL byte in the first bytes still reads as binary -- the label narrows, it does not vanish")

# Over the cap: the scan would have read it and declined on size. Its remedy is
# different from binary's -- raise the cap, or split the file -- which is why it
# needs its own word. Since T-37 that holds for a text file of ANY extension.
.big <- .t04(charToRaw(paste(rep("x", CONTENT_SCAN_MAX + 1L), collapse = "")), ".tsv")
expect_equal(.big$reason, "too-large",
             "an over-cap file on the extension list is too-large, not binary")
.bigsvg <- .t04(charToRaw(paste(rep("x", CONTENT_SCAN_MAX + 1L), collapse = "")), ".svg")
expect_equal(.bigsvg$reason, "too-large",
             "T-37: ...and so is an over-cap text file whose extension is not on the list")

# And the ordinary case still says so, so `reason` is populated on every branch
# rather than only the ones that skip -- an absent field and a scanned file must
# not look the same to a caller that switches on it.
.ok <- .t04(charToRaw("plain\n"), ".txt")
expect_equal(.ok$reason, "scanned",
             "a file that WAS read reports so in the same field")

## --- T-44: a byte the locale cannot decode must not blind the scan -----------
## Measured 2026-11-25. Under R 4.6.1 in a UTF-8 locale, ONE latin-1 byte (0xE5,
## a Windows-1252 `å` -- what Excel on Swedish Windows writes) made rawToChar()
## yield a string invalid in the session encoding, every gregexpr() over it
## matched nothing with only a warning, and the file came back "scanned, 0
## findings": reported clean, and it travels. A NUL byte instead aborted the run
## with R's `embedded nul in string` -- fail-safe, but not a HALT. Under R 3.6.0 in
## a Windows code-page locale the latin-1 case happens to pass, so the failing-first
## run is R 4.6.1's. The fixture is the measured one: 9000 bytes, the extra byte,
## then ` n=3`. A .txt, so these exercise the reading path, not the extension list.
.t44 <- function(bytes) {
  p <- tempfile(fileext = ".txt")
  writeBin(bytes, p)
  on.exit(unlink(p), add = TRUE)
  w <- character(0)
  r <- withCallingHandlers(
    tryCatch(content_gate(p), error = function(e) e),
    warning = function(wn) { w <<- c(w, conditionMessage(wn)); invokeRestart("muffleWarning") })
  list(res = r, warnings = w)
}
.t44_body <- function(extra) c(charToRaw(strrep("a", 9000)), extra, charToRaw(" n=3\n"))
.t44_hit  <- function(x) !inherits(x$res, "error") &&
  "content:M2:small_count" %in% x$res$findings$rule

# Positive control: the fixture without the odd byte is a finding, so a failure
# below is the byte's doing and not the fixture's.
expect(.t44_hit(.t44(.t44_body(raw(0)))),
       "T-44 CONTROL: the fixture with no odd byte yields content:M2:small_count")

.lat <- .t44(.t44_body(as.raw(0xE5)))
expect(.t44_hit(.lat),
       "T-44: a latin-1 byte does not blind the scan -- `n=3` after it is still a finding")
expect_equal(.lat$warnings, character(0),
             "T-44: ...and reading it raises no 'invalid UTF-8' warning")

.nul <- .t44(.t44_body(as.raw(0x00)))
expect(!inherits(.nul$res, "error"),
       paste0("T-44: a NUL byte is not an R error in content_gate() -- got: ",
              if (inherits(.nul$res, "error")) substr(conditionMessage(.nul$res), 1, 60) else "no error"))
expect(.t44_hit(.nul),
       "T-44: ...and `n=3` after the NUL is a finding")

# UTF-16. Excel's "Unicode Text" export and PowerShell 5.1's Out-File write it: a
# NUL after every ASCII character, so `n=3` is `n\0=\03\0`. Turning each NUL into
# a SPACE (the first T-44 proposal) reads that as `n = 3`, M2 misses it, and a
# file that used to abort postrun -- fail-safe -- comes back "scanned, clean" and
# travels. Deleting the NULs gives back `n=3`.
.u16 <- .t44(c(as.raw(c(0xFF, 0xFE)),
               as.vector(rbind(charToRaw("stratum B: n=3\n"), as.raw(0L)))))
expect(.t44_hit(.u16),
       "T-44: a UTF-16LE text file is read through its NULs -- `n=3` in it is a finding")

# The odd byte IMMEDIATELY before the token, with no space. M2's leading group
# `(^|[^A-Za-z0-9])` then captures that byte (or one half of a UTF-8 `§`), and the
# first byte-mode build of this fix died converting that capture with as.integer():
# `invalid multibyte string`, on src/sync_check.R in the tree sweep above.
for (.adj in list(latin1 = as.raw(0xE5), utf8_section = as.raw(c(0xC2, 0xA7)))) {
  .a <- .t44(c(charToRaw("x"), .adj, charToRaw("n=3\n")))
  expect(.t44_hit(.a),
         paste0("T-44: a non-ASCII byte directly before `n=3` is a boundary, not an error -- got: ",
                if (inherits(.a$res, "error")) substr(conditionMessage(.a$res), 1, 60) else "no error"))
}

# The line number survives the change of unit. A latin-1 byte on line 1 and a
# UTF-8 `å` (two bytes) on line 2 put byte and character offsets out of step;
# the hit on line 3 must still be named line 3 (T-38 pins the console form).
.ln <- .t44(c(as.raw(0xE5), charToRaw("\n"), as.raw(c(0xC3, 0xA5)), charToRaw("\nx n=3\n")))
expect_equal(.ln$res$matches$line, 3L,
             "T-44: line numbers count LFs in the same unit as the match offsets")
