# test_sync_check.R — tracked-tree parity: write/verify semantics (spec §12, §14).
# Run via: Rscript src/tests/run_tests.R   (cwd = project root)
#
# Sourcing sync_check.R must NOT execute its CLI block: if it did, this file would
# abort here on "manifest not found" in the real project root. Reaching the first
# assertion is that guarantee.
source("src/hash_util.R")
source("src/manifest_io.R")
source("src/sync_check.R")

proj <- getwd()
MF <- "doc/FILE_MANIFEST.tsv"
# sc_write() reports to stdout; swallow it so a real "x FAIL" line cannot hide in
# a wall of "Wrote ..." lines. The returned epoch is still the value under test.
sc_write <- local({
  real <- sc_write
  function(...) {
    out <- NULL
    .TEST_STATE$last_write <- capture.output(out <- real(...))
    invisible(out)
  }
})
tree <- function(tag, files) {
  setwd(proj)
  r <- make_fake_tree(file.path(tempdir(), paste0("sc_", tag)), files)
  setwd(r)
  invisible(r)
}
# Every tracked subtree carries a file. A fixture that leaves one empty is not a
# neutral simplification: sc_write now refuses a baseline blind to a subtree, and it
# was exactly such a fixture that previously let the suite bless a blind baseline.
BASE <- list("analysis/a.R" = "x", "src/tool.R" = "t", "doc/r.md" = "y",
             "results/summary.txt" = "z")

## --- 1. bootstrap write, then a clean verify ---------------------------------
tree("clean", BASE)
expect_equal(sc_write(MF), 1L, "bootstrap write creates epoch 1")
expect(file.exists(MF), "the manifest lands at doc/FILE_MANIFEST.tsv")
man <- read_manifest(MF)
expect_equal(man$rows$path, c("analysis/a.R", "doc/r.md", "results/summary.txt", "src/tool.R"),
             "every tracked subtree is captured, C-locale ordered")
expect(!(MF %in% man$rows$path), "the manifest never tracks itself (EXCLUDE)")
expect_equal(man$rows$mode, rep("text", 4L), "each row records its hash mode")
expect_equal(sort(unique(sub("/.*$", "", man$rows$path))),
             c("analysis", "doc", "results", "src"),
             "all four tracked subtrees contribute a row — no subtree is blind")
expect_equal(man$rows$hash[1], content_hash("analysis/a.R"), "rows carry the content hash")

v <- sc_verify(MF, strict = TRUE)
expect_equal(length(v$diff), 0L, "clean tree: no DIFFER")
expect_equal(length(v$miss), 0L, "clean tree: no MISSING")
expect_equal(length(v$extra), 0L, "clean tree: no UNTRACKED (the manifest is excluded)")
expect_equal(sc_exit_code(v, strict = TRUE), 0L, "clean tree: exit 0 even under --strict")
expect_equal(sc_write(MF), 2L, "epoch is monotone across writes")

## --- 2. content drift is always fatal ----------------------------------------
tree("drift", BASE)
sc_write(MF)
writeBin(charToRaw("CHANGED"), "analysis/a.R")
v2 <- sc_verify(MF, strict = TRUE)
expect(("analysis/a.R" %in% v2$diff), "an edited file shows as DIFFER")
expect_equal(sc_exit_code(v2, strict = TRUE), 1L, "DIFFER -> exit 1 (strict)")
expect_equal(sc_exit_code(sc_verify(MF, strict = FALSE), strict = FALSE), 1L,
             "DIFFER -> exit 1 (non-strict too: content drift is never advisory)")

## --- 3. a CRLF<->LF conversion IS drift now (I7 restated, end to end) -------
# Inverted 2026-09-02. Content identity was md5 of the CR-stripped bytes, so a
# text file re-lined in transit verified clean; it is now sha256 of the raw bytes,
# so it does not. That is the point: equal hash means equal bytes, and the two
# hosts are kept in step by holding LF on disk (.gitattributes) rather than by a
# hash that forgives the difference. A filter in the hash pipeline was itself the
# hazard -- GNU sed on Windows strips both CRs from "x\r\r\n".
tree("crlf", list("analysis/a.R" = "one\ntwo\n", "src/tool.R" = "t", "doc/r.md" = "y",
                  "results/s.txt" = "z"))
sc_write(MF)
writeBin(charToRaw("one\r\ntwo\r\n"), "analysis/a.R")          # as if pushed to Windows
v3 <- sc_verify(MF, strict = TRUE)
expect(("analysis/a.R" %in% v3$diff),
       "a text file re-lined to CRLF IS a DIFFER -- it is genuinely different bytes")
expect_equal(sc_exit_code(v3, strict = TRUE), 1L,
             "...and the run exits 1, so the divergence cannot be missed")
# Restoring the LF bytes restores agreement: this is a byte comparison, not a
# one-way trap.
writeBin(charToRaw("one\ntwo\n"), "analysis/a.R")
expect_equal(length(sc_verify(MF, strict = TRUE)$diff), 0L,
             "and putting the LF bytes back clears it")
# A flipped 0x0D inside a binary was always drift, and still is.
tree("crlf_bin", list("analysis/a.R" = "x", "src/tool.R" = "t", "doc/r.md" = "y",
                      "results/p.png" = as.raw(c(1, 13, 2))))
sc_write(MF)
writeBin(as.raw(c(1, 10, 2)), "results/p.png")
expect(("results/p.png" %in% sc_verify(MF)$diff), "a flipped 0x0D inside a binary IS a DIFFER")

## --- 4. absent subtree = the DIRECTORY is gone, not merely empty -------------
# "Not pulled yet" (§12, results/ is Bianca-owned) is a dir that is not there. A dir
# that is present but empty is a LOSS, and must stay fatal — keyed on row count
# instead, an analysis/ whose files were all destroyed would report exit 0.
tree("absent", BASE)
sc_write(MF)
unlink("results/summary.txt")                                   # dir present, no files
v4 <- sc_verify(MF, strict = TRUE)
expect_equal(v4$absent_subtrees, character(0),
             "an existing but empty results/ is NOT an absent subtree")
expect(("results/summary.txt" %in% v4$miss), "...its row is MISSING")
expect_equal(sc_exit_code(v4, strict = TRUE), 1L,
             "...and that MISSING is fatal: an emptied subtree is a loss, not 'not pulled'")

unlink("results", recursive = TRUE)                             # dir gone entirely
v4b <- sc_verify(MF, strict = TRUE)
expect(("results" %in% v4b$absent_subtrees), "a removed results/ IS a wholly-absent subtree")
expect_equal(sc_exit_code(v4b, strict = TRUE), 0L,
             "...so its MISSING is INFO -> exit 0 (the normal local pre-review-back state)")

# The same rule protects the bidirectional subtrees from a silent catastrophic loss.
tree("wipe", c(BASE, list("analysis/b.R" = "x2")))
sc_write(MF)
file.remove(list.files("analysis", full.names = TRUE))          # dir stays, files gone
v4c <- sc_verify(MF, strict = TRUE)
expect_equal(v4c$absent_subtrees, character(0), "an emptied analysis/ is not 'absent'")
expect_equal(length(v4c$miss), 2L, "both analysis/ files are MISSING")
expect_equal(sc_exit_code(v4c, strict = TRUE), 1L,
             "losing every file in analysis/ is fatal, never INFO")

## --- 5. a PARTLY present subtree missing a file IS fatal ---------------------
tree("partial", c(BASE, list("results/other.txt" = "q")))
sc_write(MF)
unlink("results/summary.txt")                                   # one of two results files
v5 <- sc_verify(MF, strict = TRUE)
expect_equal(v5$absent_subtrees, character(0), "results/ is only partly missing, so not 'absent'")
expect(("results/summary.txt" %in% v5$miss), "the deleted file is MISSING")
expect_equal(sc_exit_code(v5, strict = TRUE), 1L,
             "MISSING inside a partly present subtree is fatal (partial sync) -> exit 1")

## --- 6. UNTRACKED is fatal only under --strict -------------------------------
tree("untracked", BASE)
sc_write(MF)
writeBin(charToRaw("s"), "analysis/stray.R")
v6 <- sc_verify(MF, strict = FALSE)
expect(("analysis/stray.R" %in% v6$extra), "a new local file is UNTRACKED")
expect_equal(sc_exit_code(v6, strict = FALSE), 0L,
             "UNTRACKED alone is advisory without --strict -> exit 0")
expect_equal(sc_exit_code(v6, strict = TRUE), 1L,
             "--strict makes UNTRACKED fatal (§12, set by move.sh B10) -> exit 1")

## --- 7. a recorded mode this host disagrees with is drift, not a silent pass --
tree("modeskew", BASE)
sc_write(MF)
mm <- read_manifest(MF)
mm$rows$mode[mm$rows$path == "analysis/a.R"] <- "binary"
write_manifest(MF, mm$rows, prev_epoch = mm$epoch)   # header recomputed, as the other host would
v7 <- sc_verify(MF, strict = TRUE)
expect(("analysis/a.R" %in% v7$diff),
       "a row whose recorded mode differs from this host's classification is DIFFER (§5 tooling skew)")

## --- 8. `write` refuses to truncate the baseline (Bianca/bootstrap only) -----
tree("guard", BASE)
sc_write(MF)                                                    # baseline now has results/ rows
unlink("results", recursive = TRUE)
expect_error(sc_write(MF), "write with a tracked dir from the prior manifest absent")
expect_equal(read_manifest(MF)$epoch, 1L, "...and the old baseline is left intact")
expect(("results/summary.txt" %in% read_manifest(MF)$rows$path), "...results/ rows survive the refusal")

# The dir-level guard cannot see a PARTIAL loss (local results/ holds a subset of
# Bianca's), so that case warns loudly instead of passing in silence.
tree("guard2", c(BASE, list("results/other.txt" = "q")))
sc_write(MF)
unlink("results/other.txt")
warned <- NULL
withCallingHandlers(sc_write(MF),
                    warning = function(w) { warned <<- conditionMessage(w); invokeRestart("muffleWarning") })
expect(!is.null(warned) && grepl("drop", warned),
       "dropping baseline rows from a still-present subtree raises a warning")

# ...and the full-dir assertion must bite at BOOTSTRAP too, which is the only write
# Phase 0 performs. Guarding solely on the prior manifest is inert there: a Bianca
# whose results/ is unmounted would install an authoritative epoch-1 baseline with
# zero results/ rows, and the audit would read clean exactly where it is blind.
tree("bootstrap_gap", BASE)
unlink("results", recursive = TRUE)
expect(!file.exists(MF), "no prior manifest here: this is a bootstrap write")
expect_error(sc_write(MF), "a bootstrap write with results/ absent (§12 full-dir assertion)")
expect(!file.exists(MF), "...and no baseline was created")
# An ABSENT dir and an EMPTY dir are different faults and must be reported as such:
# the blind-subtree guard below would otherwise tell the operator that a directory
# which is not there "exists but contributes no file".
expect(grepl("absent on this host", tryCatch(sc_write(MF), error = conditionMessage), fixed = TRUE),
       "...and a missing dir is diagnosed as absent, not as an empty one")

## --- 8c. a subtree that EXISTS but is empty must not produce a blind baseline -
# dir.exists() is only F_OK: an unmounted results/ leaves the mountpoint behind as an
# empty dir, and an aborted copy looks identical. Writing then yields an authoritative
# baseline with zero results/ rows, and the audit downstream reads clean.
tree("blind", list("analysis/a.R" = "x", "src/tool.R" = "t", "doc/r.md" = "y"))
expect(dir.exists("results"), "results/ exists in this fixture")
expect_equal(length(list.files("results")), 0L, "...but holds no file")
expect_error(sc_write(MF), "a FIRST write with an empty tracked dir (no history to judge it by)")
expect(grepl("no history to compare against",
             tryCatch(sc_write(MF), error = conditionMessage), fixed = TRUE),
       "...diagnosed as an unjudgeable first baseline, not as a fault in the tree")
expect(!file.exists(MF), "...and no baseline was created")
# the escape hatch is explicit, never a silent default — and needed only once
expect_equal(sc_write(MF, allow_empty = "results"), 1L,
             "--allow-empty names the subtree deliberately and permits the first write")
expect_equal(sum(startsWith(read_manifest(MF)$rows$path, "results/")), 0L,
             "...and that baseline legitimately has no results/ rows")

## --- 8c2. a young project: empty dirs stay legal once a baseline exists ------
# Real workflow: analysis/ has code, src/ has the tooling, doc/ is still empty
# because nothing has been written there yet, results/ fills in after the first run.
# The operator must not have to re-declare doc/ empty on every write forever.
tree("young", list("analysis/a.R" = "x", "src/tool.R" = "t"))
expect_equal(sc_write(MF, allow_empty = c("doc", "results")), 1L,
             "first write: the two empty dirs are declared once")
writeBin(charToRaw("out"), "results/run1.tsv")          # the analysis has now been run
expect_equal(sc_write(MF), 2L,
             "second write needs NO flag: doc/ was empty before and is empty now — no change")
expect_equal(sum(startsWith(read_manifest(MF)$rows$path, "doc/")), 0L, "...doc/ still empty")
writeBin(charToRaw("note"), "doc/notes.md")             # doc/ finally gets content
expect_equal(sc_write(MF), 3L, "third write: doc/ now has content, still no flag needed")

# ...but once a subtree HAS been populated, losing it is always the alarm.
unlink("results/run1.tsv")
expect_error(sc_write(MF), "a subtree that the baseline populated going empty")
expect(grepl("would be dropped", tryCatch(sc_write(MF), error = conditionMessage), fixed = TRUE),
       "...reported as rows that would be dropped")
expect_error(sc_write(MF, allow_empty = "results"),
             "...and --allow-empty cannot wave that through: it is a deletion")

# the success line reports per-subtree composition, so a blind baseline cannot print
# a line indistinguishable from a good one
tree("composition", BASE)
sc_write(MF)
expect(any(grepl("analysis 1, src 1, doc 1, results 1", .TEST_STATE$last_write, fixed = TRUE)),
       "the write reports how many files each tracked subtree contributed")

## --- 8d. a corrupt manifest can still be re-issued by the tool that writes it -
# read_manifest() rightly HALTs on a header/body mismatch, but sc_write is the only
# thing that can produce a good replacement, so it must not be locked out — and the
# epoch must keep advancing, because A0 compares it.
tree("reissue", BASE)
sc_write(MF)
ln <- readLines(MF, warn = FALSE); writeLines(ln[-length(ln)], MF)   # corrupt the body
expect_error(read_manifest(MF), "reading a corrupt manifest is still fatal")
# Collect ALL warnings, not the last one: sc_write legitimately emits more than
# one (the write-side name gate warns when M1 is unconfigured, as it is in this
# fixture), and a test that keeps only the last asserts on whichever happens to
# come second.
warned2 <- character(0)
ep <- withCallingHandlers(sc_write(MF, repair = TRUE),
        warning = function(w) { warned2 <<- c(warned2, conditionMessage(w)); invokeRestart("muffleWarning") })
expect_equal(ep, 2L, "--repair re-issues the corrupt manifest and advances the epoch")
expect(any(grepl("unreadable", warned2, fixed = TRUE)), "...warning loudly that it did so")
expect_equal(read_manifest(MF)$epoch, 2L, "...and the replacement reads cleanly")

## --- 8d2. an unreadable prior manifest must not read as "no prior rows" ------
# Cross-model review, confirmed by reproduction: substituting empty rows made
# setdiff() see nothing dropped, so a corrupt manifest plus a partial tree published
# a valid baseline that had silently forgotten files.
tree("continuity", c(BASE, list("results/r2.txt" = "2", "results/r3.txt" = "3")))
sc_write(MF)
before <- read_manifest(MF)$rows$path
ln2 <- readLines(MF, warn = FALSE); writeLines(ln2[-length(ln2)], MF)   # corrupt
unlink(c("results/r2.txt", "results/r3.txt"))                          # and lose files
expect_error(sc_write(MF), "an ordinary write over an unreadable manifest")
expect(grepl("continuity cannot be checked",
             tryCatch(sc_write(MF), error = conditionMessage), fixed = TRUE),
       "...refused because membership continuity is unknown, not because parsing failed")

warned3 <- character(0)
ep3 <- withCallingHandlers(sc_write(MF, repair = TRUE),
         warning = function(w) { warned3 <<- c(warned3, conditionMessage(w)); invokeRestart("muffleWarning") })
expect_equal(ep3, 2L, "--repair re-issues it and advances the epoch")
expect(any(grepl("continuity is UNKNOWN", warned3, fixed = TRUE)),
       "...saying plainly that lost rows cannot be detected")
expect(file.exists(file.path("doc", ".FILE_MANIFEST.tsv.corrupt")),
       "...and keeping the corrupt file for recovery")
# Computed once, and its non-emptiness asserted here. The absence claim below
# was previously licensed by an `expect_equal(..., list_tracked())` sixty-seven
# lines further down -- past a `tree("listing", ...)` that rebuilds the whole
# tracked tree, so the "pin" says nothing about the value read at THIS point.
# `list_tracked()` returns whatever is on disk when it is called. T-33,
# 2026-09-10.
.tr <- list_tracked()
expect(length(.tr) > 0L,
       "fixture: the tracked set is non-empty, or the absence claim below is satisfied by an empty listing")
expect(!any(grepl("[.]corrupt$", .tr)),
       "...where it does not join the tracked set")
expect_equal(length(setdiff(before, read_manifest(MF)$rows$path)), 2L,
             "the rows really were lost — the point is that this can no longer happen silently")
expect_error(sc_write(MF, repair = TRUE), "--repair on a manifest that reads cleanly")

## --- 8d3. --allow-empty cannot declare away a populated subtree --------------
tree("waive", BASE)
sc_write(MF)
unlink("results/summary.txt")
expect_error(sc_write(MF, allow_empty = "results"),
             "waiving a subtree the prior baseline populated")
expect(grepl("a deletion, not an empty subtree",
             tryCatch(sc_write(MF, allow_empty = "results"), error = conditionMessage), fixed = TRUE),
       "...named as a deletion rather than an empty subtree")

## --- 8e. a non-ASCII tracked path is refused, never hashed -------------------
# enc2utf8() resolves an "unknown"-encoding string using the READING host's native
# encoding, so such a name could serialise to different bytes on the two hosts and
# give one tree two baseline hashes (I8) — silently and permanently.
tree("nonascii", c(BASE, list("results/årsdata.tsv" = "q")))
expect_error(list_tracked(), "a non-ASCII tracked path")
expect_error(sc_write(MF), "...so no baseline can be built over it")
expect_error(manifest_body_hash(data.frame(path = "results/å.tsv", mode = "text",
                                           hash = fake_hash("a"), size = 1L,
                                           stringsAsFactors = FALSE)),
             "manifest_body_hash refuses it too (defence in depth)")

# A TAB is ASCII and legal in a POSIX filename, so the non-ASCII rule let it past —
# and it splits the TSV row, producing a manifest that cannot be read back at all.
expect_error(manifest_body_hash(data.frame(path = "analysis/a\tb.R", mode = "text",
                                           hash = fake_hash("a"), size = 1L,
                                           stringsAsFactors = FALSE)),
             "a TAB in a path (it would corrupt the row format)")
expect_error(manifest_body_hash(data.frame(path = "analysis/a\nb.R", mode = "text",
                                           hash = fake_hash("a"), size = 1L,
                                           stringsAsFactors = FALSE)),
             "a newline in a path")
# GUARD-OK: environmental. Windows forbids a TAB in a filename outright, so the
# fixture cannot be built there; the assertion is load-bearing on Bianca.
if (.Platform$OS.type != "windows") {          # Windows forbids these names outright
  tree("ctrlchar", BASE)
  writeBin(charToRaw("x"), "analysis/a\tb.R")
  expect_error(list_tracked(), "a control character in a tracked filename")
}

## --- 9. loud failures --------------------------------------------------------
tree("loud", BASE)
expect_error(sc_verify(MF), "verify with no manifest at all (never a silent pass)")
sc_write(MF)
setwd("analysis")
expect_error(sc_verify(file.path("..", MF)), "running from the wrong cwd (§14 root assert)")
expect_error(sc_write(file.path("..", MF)), "writing from the wrong cwd")
setwd(proj)

## --- 10. list_tracked: recursion, exclusion, ordering ------------------------
# "doc/Z.md" before "doc/a.md" is byte order; Swedish collation (this host's default)
# puts "a" first. NB the pair must not differ only in case — NTFS is case-insensitive,
# so "A.md"/"a.md" would silently collapse into one file.
tree("listing", list("analysis/deep/nested/z.R" = "1", "analysis/a.R" = "2",
                     "doc/Z.md" = "3", "doc/a.md" = "4", "src/hash_util.R" = "5",
                     "results/out.tsv" = "6"))
sc_write(MF)
expect_equal(list_tracked(),
             c("analysis/a.R", "analysis/deep/nested/z.R", "doc/Z.md", "doc/a.md",
               "results/out.tsv", "src/hash_util.R"),
             "list_tracked recurses, spans every tracked dir, and is C-locale ordered")
expect_equal(read_manifest(MF)$rows$path, list_tracked(),
             "the manifest stores that same C-locale order on disk (I8)")
expect(!(MF %in% list_tracked()), "list_tracked excludes the manifest itself")
rws <- snapshot_rows()
# NEG-OK: this compares snapshot_rows()'s mode column with the expression that
# produced it (sync_check.R:247), so it is a TAUTOLOGY and cannot fail -- kept
# only as a shape check on the column's length and names. The claim it appears
# to make is carried by section 10c below, which asserts the classification
# against literals on a fixture holding both kinds. See T-33, 2026-09-10.
expect_equal(rws$mode, vapply(rws$path, hash_mode, "", USE.NAMES = FALSE),
             "snapshot_rows returns one mode per row, in row order")

# A baseline built where results/ EXISTS, then verified from a host where it does
# not, is the §12 case. Building and verifying in the same tree conflated the two.
setwd(proj)
away <- make_fake_tree(file.path(tempdir(), "sc_listing_away"),
                       list("analysis/a.R" = "2", "analysis/deep/nested/z.R" = "1",
                            "doc/Z.md" = "3", "doc/a.md" = "4", "src/hash_util.R" = "5"))
file.copy(file.path(tempdir(), "sc_listing", MF), file.path(away, MF), overwrite = TRUE)
setwd(away)
unlink("results", recursive = TRUE)
expect_equal(sc_exit_code(sc_verify(MF, strict = TRUE), strict = TRUE), 0L,
             "a host without results/ verifies clean against a baseline that has it")

## --- 10b. hidden files never enter the tracked set ---------------------------
# .Rhistory / .Rproj.user / .RData are host and editor state. If they entered the
# manifest, its path column — which travels Bianca->local and is the §13/I5
# disclosure surface — would carry them too.
tree("hidden", c(BASE, list("analysis/.Rhistory" = "h", "doc/.Rproj.user" = "s")))
expect_equal(list_tracked(), c("analysis/a.R", "doc/r.md", "results/summary.txt", "src/tool.R"),
             "dotfiles are excluded from the tracked set")
sc_write(MF)
expect(!any(grepl("(^|/)[.]", read_manifest(MF)$rows$path)), "...so no manifest row is a dotfile")

## --- 10c. the mode column is a DECISION, not a copy of itself ----------------
# T-33, 2026-09-10. Section 10's mode assertion re-computed
# `vapply(rws$path, hash_mode, ...)` -- character for character the expression
# that produced the column it was checking (sync_check.R:247). Both sides move
# together under any change to hash_mode(), and the listing fixture is all-text
# anyway, so both sides were rep("text", 6) under any classification rule
# whatsoever. Replacing snapshot_rows()'s hash_mode() call with
# `rep("text", length(files))` left that whole file green -- 173 passed, 0
# failed. The FULL suite did notice, but only by collateral damage: a CR-byte
# check tripped on a PNG that was suddenly being hashed as text, in a different
# file, with a message about line endings. Nothing anywhere said "the mode
# column is wrong", which is exactly the hole D23 would transfer to the port.
tree("modes", c(BASE, list("results/fig.png" = as.raw(c(0x89, 0x50, 0x4e, 0x47)),
                           "results/notes.txt" = "plain text")))
mrw <- snapshot_rows()
expect(setequal(unique(mrw$mode), c("text", "binary")),
       "fixture: this tree exercises BOTH classifications, or neither assertion below can fail")
expect_equal(mrw$mode[mrw$path == "results/fig.png"], "binary",
             "a PNG is recorded as binary, asserted against a literal and not against hash_mode()")
expect_equal(mrw$mode[mrw$path == "results/notes.txt"], "text",
             "...and a .txt as text, so a constant mode column cannot satisfy both")
sc_write(MF)
expect_equal(read_manifest(MF)$rows$mode[read_manifest(MF)$rows$path == "results/fig.png"],
             "binary",
             "and the binary mode survives serialisation into the baseline on disk")

## --- 11. the operator-facing report ------------------------------------------
# The Phase-0 runbook reads this output, so its shape is part of the contract.
tree("report", BASE)
sc_write(MF)
expect(any(grepl("^OK: every tracked file matches", capture.output(.report(sc_verify(MF), TRUE)))),
       "a clean tree reports OK")
writeBin(charToRaw("CHANGED"), "analysis/a.R")
unlink("results", recursive = TRUE)          # the whole subtree: INFO, not fatal
writeBin(charToRaw("s"), "analysis/stray.R")
rep <- capture.output(.report(sc_verify(MF), TRUE))
expect(any(grepl("DIFFER: 1", rep, fixed = TRUE)), "the report counts DIFFER")
expect(any(grepl("MISSING: 1 (0 fatal)", rep, fixed = TRUE)),
       "the report separates fatal MISSING from an absent subtree")
expect(any(grepl("INFO: tracked subtree(s) wholly absent", rep, fixed = TRUE)),
       "the report names the absent subtree as INFO")
expect(any(grepl("+ UNTRACKED analysis/stray.R", rep, fixed = TRUE)), "the report lists UNTRACKED paths")
expect(!any(grepl("^OK:", rep)), "a drifted tree does not report OK")

## --- 12. the Rscript entry point: the exit status IS the contract ------------
# Everything above calls the functions directly, which never executes .sc_source_utils()
# or .sc_cli(). Plan 2's move.sh B10 gate reads ONLY the process exit status, so it is
# tested as a process. R resolves its own Rscript, so this runs on Bianca unchanged.
RSCRIPT <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
SC <- file.path(proj, "src", "sync_check.R")
run_cli <- function(...) system2(RSCRIPT, c(shQuote(SC), ...), stdout = FALSE, stderr = FALSE)

tree("cli", BASE)
expect(file.exists(RSCRIPT), "Rscript is resolvable from inside R (R.home)")
expect_equal(run_cli("write"), 0L, "CLI write exits 0")
expect(file.exists(MF), "CLI write created the manifest")
expect_equal(read_manifest(MF)$epoch, 1L, "CLI write bootstrapped at epoch 1")
expect_equal(run_cli("verify"), 0L, "CLI clean verify exits 0")
expect_equal(run_cli("verify", "--strict"), 0L, "CLI clean verify --strict exits 0")
writeBin(charToRaw("s"), "analysis/stray.R")
expect_equal(run_cli("verify"), 0L, "CLI: UNTRACKED alone is not fatal")
expect_equal(run_cli("verify", "--strict"), 1L, "CLI: --strict makes UNTRACKED fatal")
writeBin(charToRaw("CHANGED"), "analysis/a.R")
expect_equal(run_cli("verify"), 1L, "CLI: DIFFER is fatal without --strict")
expect_equal(run_cli(), 1L, "CLI: no argument defaults to verify")
# An unknown mode must be tested where verify would SUCCEED, otherwise any exit 1
# satisfies the assertion — including one from the very branch it claims to avoid.
tree("cli_clean", BASE)
expect_equal(run_cli("write"), 0L, "CLI: write on the clean tree exits 0")
expect_equal(run_cli("verify", "--strict"), 0L, "CLI: this tree verifies clean...")
expect_equal(run_cli("frobnicate"), 1L,
             "...so exit 1 here can only come from the unknown-mode branch")
expect_equal(run_cli("wrote"), 1L, "CLI: a near-miss typo of 'write' fails, never runs verify")
# The locator is exercised by every run_cli() call above: the script is invoked by
# absolute path from a cwd whose own src/ holds no tooling, so a broken locator
# would make even the clean verify above fail to start.
expect(!file.exists("src/hash_util.R") && !file.exists("src/manifest_io.R"),
       "this fixture's src/ holds no tooling, so the locator cannot be resolving from cwd")

setwd(proj)

## --- manifest archiving: the baseline's own history --------------------------
# The manifest is gitignored, so git holds no record of what was ever IN a
# baseline. Epoch 1 of this project was lost exactly that way -- overwritten by
# the epoch-2 write -- which is why write() now preserves the outgoing copy.
tree("archive", BASE)
ARCH <- "doc/manifest_archive"

expect_equal(sc_write(MF), 1L, "bootstrap write creates epoch 1")
expect(!dir.exists(ARCH), "the FIRST write archives nothing (there is no prior baseline)")

e1_bytes <- content_hash(MF)
e1_rows  <- read_manifest(MF)$rows$path
writeBin(charToRaw("second"), "analysis/b.R")
expect_equal(sc_write(MF), 2L, "second write advances to epoch 2")

a1 <- file.path(ARCH, "FILE_MANIFEST_epoch1.tsv")
expect(file.exists(a1), "the outgoing epoch-1 manifest is archived before being replaced")
expect_equal(content_hash(a1), e1_bytes, "the archive is byte-identical to what was replaced")
expect_equal(read_manifest(a1)$rows$path, e1_rows, "the archived epoch-1 row set is intact")
expect_equal(read_manifest(a1)$epoch, 1L, "the archive keeps its own epoch header")

writeBin(charToRaw("third"), "analysis/c.R")
expect_equal(sc_write(MF), 3L, "third write advances to epoch 3")

# doc/ is a TRACK_DIR, so without a prefix exclusion each exchange would grow the
# tracked set by the record of the previous exchange, and the baseline would never
# converge between hosts. Assert this on the epoch-3 manifest, not epoch 2: rows are
# snapshotted BEFORE archive_manifest() runs, so epoch 2 predates its own archive and
# an assertion there passes even with the exclusion removed.
m3 <- read_manifest(MF)
expect(!any(startsWith(m3$rows$path, "doc/manifest_archive")),
       "the archive is NOT tracked (prefix exclusion, not an exact-path list)")
expect_equal(sum(startsWith(m3$rows$path, "doc/")), 1L,
             "doc/ still holds exactly its one real file once archives exist")
expect(file.exists(file.path(ARCH, "FILE_MANIFEST_epoch2.tsv")), "epoch 2 archived in turn")
expect_equal(content_hash(a1), e1_bytes, "the epoch-1 archive is not disturbed by later writes")
expect_equal(length(list.files(ARCH)), 2L, "one archive per superseded epoch, no duplicates")

# An archive that already exists for this epoch but differs means the counter was
# reset or a manifest was hand-edited. The FIRST one is what other hosts may
# already have synced against, so it must win.
writeBin(charToRaw(paste0("# epoch=3 content_hash=", fake_hash("0"), "\n")),
         file.path(ARCH, "FILE_MANIFEST_epoch3.tsv"))
decoy <- content_hash(file.path(ARCH, "FILE_MANIFEST_epoch3.tsv"))
writeBin(charToRaw("fourth"), "analysis/d.R")
w <- NULL
expect_equal(withCallingHandlers(sc_write(MF), warning = function(cnd) {
               w <<- conditionMessage(cnd); invokeRestart("muffleWarning") }), 4L,
             "a colliding archive does not stop the write")
expect(!is.null(w) && grepl("DIFFERS", w), "the collision is warned about, not silent")
expect_equal(content_hash(file.path(ARCH, "FILE_MANIFEST_epoch3.tsv")), decoy,
             "the pre-existing archive is kept, not overwritten")

# history is derived from the archives, never from a separate ledger that could drift.
h <- capture.output(sc_history())
expect_equal(length(h), 4L, "history lists three archived epochs plus the current one")
expect(any(grepl("epoch 1 ", h)) && any(grepl("<- current", h)),
       "history marks which manifest is live")
# Assert the composition too: a history that prints plausible-looking but wrong
# per-subtree counts is worse than no history at all.
expect(any(grepl("analysis 4, src 1, doc 1, results 1", h, fixed = TRUE)),
       "history reports each epoch's real per-subtree composition")
expect(any(grepl("UNREADABLE", h)),
       "an unparseable archive is reported as such, not silently skipped")

# archive_manifest()'s epoch guard cannot be reached through sc_write -- the
# file.exists() check short-circuits first -- so exercise it directly. Last, because
# it leaves MF holding junk.
expect(is.null(archive_manifest(MF, 0L)), "epoch 0 is never archived")
expect(is.null(archive_manifest(MF, NA_integer_)), "an unreadable epoch is never archived")
expect(is.null(archive_manifest(MF, -1L)), "a negative epoch is never archived")
expect(!file.exists(file.path(ARCH, "FILE_MANIFEST_epoch0.tsv")),
       "no epoch-0 archive is ever created")
setwd(proj)

## --- spec sec 3 denylist: no model/data artefact may enter the tracked tree ---
# Deliberately added AFTER the GDPR routing. Before it, results/ held 206 model
# fits and this gate would have refused every write, blocking Phase 0 outright.
tree("deny_ok", BASE)
expect_equal(sc_write(MF), 1L, "a tree with no denylisted extension still writes")

deny_case <- function(tag, rel) {
  tree(tag, c(BASE, setNames(list("payload"), rel)))
  er <- try(sc_write(MF), silent = TRUE)
  expect(inherits(er, "try-error"), paste0("write REFUSES ", rel))
  expect(!file.exists(MF), paste0("no manifest is written when ", rel, " is present"))
  if (inherits(er, "try-error")) conditionMessage(attr(er, "condition")) else ""
}
m1 <- deny_case("deny_rds",   "results/models/fecal_V2_RF.rds")
deny_case("deny_rdata",       "results/model_results.RData")   # case-insensitive
deny_case("deny_gz",          "results/reads.fastq.gz")        # compression suffix
deny_case("deny_xlsx",        "doc/cohort.xlsx")               # any tracked dir, not just results/
expect(grepl(FIXTURE_SENS, m1, fixed = TRUE),
       "the refusal names the CONFIGURED sensitive tree, not a hardcoded convention")
expect(grepl("fecal_V2_RF.rds", m1, fixed = TRUE),
       "the refusal names the offending file")

# Anchored on the basename: a name that merely contains a denylisted token is fine.
tree("deny_nofalsepos", c(BASE, list("analysis/read_rds_helper.R" = "code",
                                     "results/notes.rdsx" = "text",
                                     "doc/xlsx_notes.md" = "text")))
expect_equal(sc_write(MF), 1L, "look-alike names are not denylisted (anchored match)")

# verify is the second half of the gate. write() refuses to CREATE such a baseline,
# but a fit dropped into the tree afterwards is only UNTRACKED, which is non-fatal
# without --strict -- so without this check it would verify clean and reach a bundle.
tree("deny_verify", BASE)
sc_write(MF)
writeBin(charToRaw("fit"), "results/sneaky.rds")
v <- sc_verify(MF)
expect_equal(v$deny, "results/sneaky.rds", "verify reports a denylisted file in the tree")
expect_equal(sc_exit_code(v), 1L, "DENYLIST alone is fatal for verify (UNTRACKED is not)")
expect_equal(sc_exit_code(v, strict = FALSE), 1L, "and it is fatal without --strict")

# A baseline written before this gate existed, or edited by hand, must also be caught.
tree("deny_inmanifest", BASE)
sc_write(MF)
m <- read_manifest(MF)
write_manifest(MF, rbind(m$rows, data.frame(path = "results/legacy_fit.rds", mode = "binary",
                                            hash = fake_hash("a"), size = 1,
                                            stringsAsFactors = FALSE)),
               prev_epoch = m$epoch)
v <- sc_verify(MF)
expect("results/legacy_fit.rds" %in% v$deny,
       "verify flags a denylisted row recorded in the MANIFEST, not just on disk")
expect_equal(sc_exit_code(v), 1L, "a denylisted manifest row is fatal")
setwd(proj)

## --- only the sensitive-tree owner may author a baseline (I11) ---------------
# The epoch is a single counter over a SHARED identity. If both hosts write, both
# produce an "epoch N" with different content and every later exchange compares
# against a fiction. Bianca authors; local verifies.
tree("author_ok", BASE)
expect_equal(sc_write(MF), 1L, "the host holding a non-empty sensitive tree may write")

# local: no sensitive tree, so no authorship.
tree("author_local", BASE)
demote_to_consumer()
er <- try(sc_write(MF), silent = TRUE)
expect(inherits(er, "try-error"), "a host with NO non-empty sensitive tree is refused")
expect(!file.exists(MF), "and no manifest is left behind")
msg <- if (inherits(er, "try-error")) conditionMessage(attr(er, "condition")) else ""
expect(grepl("verify", msg, fixed = TRUE), "the refusal points at `verify` as the thing to run")
expect(grepl("--bootstrap", msg, fixed = TRUE), "and names the escape hatch")

# Merely CREATING the directory must not confer authorship: an analysis script
# that calls dir.create() on a subdirectory of the sensitive tree would otherwise
# be enough to make the host that ran it the baseline author.
tree("author_empty", BASE)
demote_to_consumer()
dir.create(file.path(FIXTURE_SENS, "export"), recursive = TRUE)
expect(inherits(try(sc_write(MF), silent = TRUE), "try-error"),
       "an EMPTY sensitive tree does not confer authorship")
expect(!file.exists(MF), "still no manifest")

# The escape hatch exists for a genuine first baseline on a new sensitive host.
expect_equal(sc_write(MF, bootstrap = TRUE), 1L, "--bootstrap overrides the guard")

# verify is unaffected: it is what local is supposed to run.
tree("author_verify", BASE)
sc_write(MF)
demote_to_consumer()
v <- sc_verify(MF)
expect_equal(sc_exit_code(v), 0L, "verify still works on a host that may not write")
setwd(proj)

# The CLI is how this is actually invoked, so the guard must hold THERE, not just
# in sc_write(). Mutation-driven: rewiring the CLI to pass bootstrap = TRUE left
# every other assertion green while disabling the guard from the command line.
tree("author_cli", BASE)
demote_to_consumer()
expect(inherits(try(quiet_cli <- capture.output(.sc_cli(c("write"))), silent = TRUE), "try-error"),
       "the CLI refuses `write` on a non-author host")
expect(!file.exists(MF), "CLI write leaves no manifest behind either")
invisible(capture.output(.sc_cli(c("write", "--bootstrap"))))
expect(file.exists(MF), "the CLI honours --bootstrap")
expect_equal(read_manifest(MF)$epoch, 1L, "and writes a real epoch-1 baseline")
setwd(proj)

## --- the write gate: an M1 name must never enter the baseline ----------------
# Demonstrated 2026-09-04: write had no name gate, so a path failing M1 entered
# the manifest -- and from there it bricked BOTH legs. postrun.R asserts the gate
# over base$rows$path, where an override cannot reach it because it is no longer
# ahead of the baseline; pack_transfer.R asserts over the baseline's non-push
# subtrees with no exempt argument at all, so it aborts on local, naming a path
# whose file is not even there. The tool's own suggested override row does not
# fix either, and gets reported as STALE for good measure.
#
# The manifest is the thing that crosses (MANIFEST_BIANCA.tsv travels inside the
# review bundle), so a disclosive name in it is exactly the I5 metadata leak the
# gate exists to prevent. Refusing at write is refusing at the moment the name is
# first written down.
setwd(proj)
NG_IDS <- paste0("name\tpattern\tnote\n",
                 "spec\t(^|[^A-Za-z0-9])SPEC[0-9]{4}([^0-9]|$)\tprobe shape, invented\n")
ng_ovr <- function(path, rule) {
  h <- content_hash(path, hash_mode(path))
  writeBin(charToRaw(paste0(
    "path\thash\trule\treviewed_by\treviewed_on\trationale\n",
    path, "\t", h, "\t", rule, "\tProbe Reviewer\t2026-09-05\t",
    "probe: a reviewed false positive, pinned to these bytes\n")),
    "doc/sensitivity_overrides.tsv")
  invisible(h)
}

tree("ng_write", c(BASE, list("doc/identifiers.tsv" = NG_IDS)))
writeBin(charToRaw("a figure"), "results/SPEC0042_outlier.png")
er <- try(sc_write(MF), silent = TRUE)
expect(inherits(er, "try-error"), "write REFUSES a tracked path whose NAME fails M1")
expect(!file.exists(MF), "and leaves no manifest, so the brick cannot form")
ngm <- if (inherits(er, "try-error")) conditionMessage(attr(er, "condition")) else ""
expect(grepl("SPEC0042_outlier.png", ngm, fixed = TRUE),
       "the refusal names the offending path -- it is on the operator's own console")
expect(grepl("rename", ngm, ignore.case = TRUE),
       paste("and leads with renaming, which is the remedy that actually works -", ngm))

# M2 in a name is the same gate and must be refused the same way.
tree("ng_write_m2", c(BASE, list("doc/identifiers.tsv" = NG_IDS)))
writeBin(charToRaw("a table"), "results/site_C_n3_summary.tsv")
expect(inherits(try(sc_write(MF), silent = TRUE), "try-error"),
       "write refuses an M2 count in a name too, not only an M1 shape")

# UNCONFIGURED M1 must WARN, not refuse: every new project starts in that state
# and has to be able to author its first baseline. Same posture as pack_transfer.R.
tree("ng_write_unconf", BASE)                      # no doc/identifiers.tsv at all
writeBin(charToRaw("a figure"), "results/SPEC0042_outlier.png")
ngw <- NULL
ep <- withCallingHandlers(sc_write(MF),
        warning = function(cond) { ngw <<- c(ngw, conditionMessage(cond))
                                   invokeRestart("muffleWarning") })
expect_equal(ep, 1L, "with M1 UNCONFIGURED write PROCEEDS -- a new project must be able to baseline")
expect(any(grepl("UNCONFIGURED", ngw, fixed = TRUE)),
       paste("...but says so, because a gate that cannot fire and stays silent reads clean -",
             paste(ngw, collapse = " | ")))

# A reviewed, hash-pinned override releases the name. Without this, write would be
# STRICTER than the gate the project documents, and a legitimately reviewed false
# positive would leave the baseline unable to advance at all.
tree("ng_write_ovr", c(BASE, list("doc/identifiers.tsv" = NG_IDS)))
writeBin(charToRaw("a figure"), "results/SPEC0042_outlier.png")
ng_ovr("results/SPEC0042_outlier.png", "M1:spec")
expect_equal(sc_write(MF), 1L,
             "a reviewed override for the exact path, rule and bytes lets the name be baselined")
expect(any(grepl("SPEC0042_outlier.png", read_manifest(MF)$rows$path, fixed = TRUE)),
       "and the row really is in the manifest")

# The pin is the point: different bytes, different decision.
writeBin(charToRaw("a DIFFERENT figure"), "results/SPEC0042_outlier.png")
expect(inherits(try(sc_write(MF), silent = TRUE), "try-error"),
       "regenerating the file loses the override -- the decision was about other bytes")

# An override for the WRONG rule releases nothing.
tree("ng_write_wrongrule", c(BASE, list("doc/identifiers.tsv" = NG_IDS)))
writeBin(charToRaw("a figure"), "results/SPEC0042_outlier.png")
ng_ovr("results/SPEC0042_outlier.png", "M2:small_count")
expect(inherits(try(sc_write(MF), silent = TRUE), "try-error"),
       "an override naming a different rule does not release an M1 finding")

## --- T-11: the denylist check runs BEFORE any hashing ------------------------
# Carl chose branch B: the denylist is a basename pattern and needs no hash, so
# its check moved before snapshot_rows() (per-byte work on big files, HANDOVER
# 7e). The comment always promised "fail before hashing"; now the code does it.
tree("t11_order", c(BASE, list("results/models/fecal_V2_RF.rds" = "payload")))
nhash <- 0L
orig_ch11 <- content_hash
assign("content_hash", function(path, ...) { nhash <<- nhash + 1L; orig_ch11(path, ...) },
       envir = globalenv())
er11 <- try(sc_write(MF), silent = TRUE)
m11 <- if (inherits(er11, "try-error")) conditionMessage(attr(er11, "condition")) else ""
assign("content_hash", orig_ch11, envir = globalenv())
expect(inherits(er11, "try-error"), "the denylisted file still refuses the write")
expect(grepl("denylisted extension", m11, fixed = TRUE),
       "on the denylist rule, not some other gate that fired first")
expect_equal(nhash, 0L,
             "and NOTHING was hashed before the refusal -- fail before hashing, as the comment has always promised (T-11)")

## --- T-11: a tree with BOTH problems is refused on the DENYLIST first --------
# The new order: denylist before the snapshot, name gate after it. Before the
# fix the name gate (sync_check.R:482) fired first on a two-problem tree.
# The .rds is passed INTO the tree (as deny_case does, test_sync_check.R:556),
# because make_fake_tree creates results/models/ only for a handed-in file
# (helpers.R:131-152); writeBin'ing it into a missing folder would abort the
# test file. The png goes in by writeBin (results/ always exists).
tree("t11_namealone", c(BASE, list("doc/identifiers.tsv" = NG_IDS)))
writeBin(charToRaw("a figure"), "results/SPEC0042_outlier.png")
erng <- try(sc_write(MF), silent = TRUE)
mng <- if (inherits(erng, "try-error")) conditionMessage(attr(erng, "condition")) else ""
expect(inherits(erng, "try-error") && grepl("sec 13 name gate", mng, fixed = TRUE),
       "PRECONDITION: the name check ALONE refuses the M1 name in this fixture (it would not, if M1 were unconfigured) -- the compound refusal below is not passing for the wrong reason")

tree("t11_both", c(BASE, list("doc/identifiers.tsv" = NG_IDS,
                              "results/models/fecal_V2_RF.rds" = "payload")))
writeBin(charToRaw("a figure"), "results/SPEC0042_outlier.png")
er11b <- try(sc_write(MF), silent = TRUE)
m11b <- if (inherits(er11b, "try-error")) conditionMessage(attr(er11b, "condition")) else ""
expect(inherits(er11b, "try-error"), "a tree with BOTH a denylisted file and an M1 name refuses")
expect(grepl("denylisted extension", m11b, fixed = TRUE),
       "and the refusal names the DENYLIST -- the new order (T-11: denylist before the snapshot, name gate after it)")
expect(!grepl("sec 13 name gate", m11b, fixed = TRUE),
       "...and does NOT name the name gate, the gate that refused first before the fix")
setwd(proj)

# verify must be untouched: it is what a consumer host runs, and it has no
# business depending on doc/identifiers.tsv being present or parseable.
tree("ng_verify", c(BASE, list("doc/identifiers.tsv" = NG_IDS)))
sc_write(MF)
writeBin(charToRaw("a figure"), "results/SPEC0042_outlier.png")
expect_equal(sc_exit_code(sc_verify(MF)), 0L,
             "verify still passes with an M1-named file in the tree -- UNTRACKED is not fatal")
setwd(proj)
