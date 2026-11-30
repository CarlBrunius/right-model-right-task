# test_manifest_io.R — baseline manifest: header (epoch, content_hash) + TSV body (spec §6).
# Run via: Rscript src/tests/run_tests.R   (cwd = project root)
source("src/hash_util.R")
source("src/manifest_io.R")

td <- file.path(tempdir(), "mio")
if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE)
dir.create(td, recursive = TRUE, showWarnings = FALSE)
mf <- file.path(td, "M.tsv")

rows <- data.frame(path = c("analysis/b.R", "analysis/a.R"),
                   mode = c("text", "text"),
                   hash = c(fake_hash("2"),
                            fake_hash("1")),
                   size = c(2L, 1L), stringsAsFactors = FALSE)

## --- epoch, round-trip, ordering --------------------------------------------
e1 <- write_manifest(mf, rows, prev_epoch = 4L)
expect_equal(e1, 5L, "epoch increments from prev_epoch")
m <- read_manifest(mf)
expect_equal(m$epoch, 5L, "epoch round-trips through the header")
expect_equal(m$rows$path, c("analysis/a.R", "analysis/b.R"), "rows are stored sorted by path")
expect_equal(m$rows$hash, c(fake_hash("1"),
                            fake_hash("2")), "hashes follow their paths")
expect_equal(m$rows$size, c(1L, 2L), "size round-trips as integer")
expect_equal(vapply(m$rows, function(z) class(z)[1], ""),
             c(path = "character", mode = "character", hash = "character", size = "integer"),
             "column types survive the round-trip")
expect_equal(m$content_hash, manifest_body_hash(rows), "header content_hash matches the body")
expect_equal(write_manifest(mf, rows, prev_epoch = m$epoch), 6L, "epoch is monotone across writes")

## --- the body hash covers content, not bookkeeping ---------------------------
rows2 <- rows; rows2$size <- rows2$size + 100L
expect_equal(manifest_body_hash(rows), manifest_body_hash(rows2),
             "body hash ignores size (size is never authoritative, §5)")
expect_equal(manifest_body_hash(rows), manifest_body_hash(rows[c(2, 1), ]),
             "body hash is independent of the input row order")
rows3 <- rows; rows3$mode[1] <- "binary"
expect(manifest_body_hash(rows) != manifest_body_hash(rows3), "body hash covers mode")
rows4 <- rows; rows4$path[1] <- "analysis/z.R"
expect(manifest_body_hash(rows) != manifest_body_hash(rows4), "body hash covers path")

# C-locale canonicalisation: the body hash must not depend on the host's collation.
mixed <- data.frame(path = c("doc/a.md", "doc/A.md"), mode = c("text", "text"),
                    hash = c(fake_hash("a"), fake_hash("b")),
                    size = c(1L, 1L), stringsAsFactors = FALSE)
canon <- paste(paste0("doc/A.md\ttext\t", fake_hash("b")),
               paste0("doc/a.md\ttext\t", fake_hash("a")), sep = "\n")
expect_equal(manifest_body_hash(mixed), hash_of_raw(charToRaw(canon)),
             "canonical body is C-locale ordered, TAB-joined, LF-separated (I8)")
mfx <- file.path(td, "Mx.tsv"); write_manifest(mfx, mixed, prev_epoch = 0L)
expect_equal(read_manifest(mfx)$rows$path, c("doc/A.md", "doc/a.md"),
             "written row order is C-locale too")

## --- empty manifests ---------------------------------------------------------
expect_equal(read_manifest(file.path(td, "none.tsv"))$epoch, 0L,
             "a missing manifest reads as epoch 0 (bootstrap)")
expect_equal(nrow(read_manifest(file.path(td, "none.tsv"))$rows), 0L, "...with zero rows")
expect_equal(read_manifest(file.path(td, "none.tsv"))$rows$path, character(0),
             "...and a character path column, not logical(0)")
mf0 <- file.path(td, "M0.tsv")
expect_equal(write_manifest(mf0, empty_manifest_rows(), prev_epoch = 0L), 1L, "an empty manifest may be written")
m0 <- read_manifest(mf0)
expect_equal(nrow(m0$rows), 0L, "an empty manifest reads back with zero rows")
expect_equal(m0$rows$path, character(0), "an empty body yields character(0), not logical(0)")
expect_equal(m0$content_hash, "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
             "an empty body hashes to the sha256 of nothing")

## --- baseline identity (consumed by the Plan-2 A0 stale-baseline guard) ------
bi <- baseline_identity(mf)
expect_equal(bi$epoch, 6L, "baseline_identity reports the epoch")
expect_equal(bi$content_hash, read_manifest(mf)$content_hash, "baseline_identity reports the content_hash")
expect_equal(baseline_identity(read_manifest(mf)), bi, "baseline_identity accepts a path or a parsed manifest")
expect_equal(baseline_identity(file.path(td, "none.tsv"))$epoch, 0L, "a missing baseline has identity epoch 0")
# A hand-edited body no longer matches its header — that is how a tampered/stale
# baseline is detected (the comparison itself is Plan 2's A0 guard).
# NEG-OK: a TAUTOLOGY, kept deliberately and labelled rather than deleted.
# read_manifest() computes exactly this comparison and stop()s unless it holds
# (manifest_io.R:223-228), so any pair of values this assertion can observe has
# already been forced equal; if they disagreed the file would abort with a
# different message instead. Proved 2026-09-10 by deleting that guard: this
# assertion still passed, and only the three expect_error() cases below fired --
# which is where the claim actually lives. It stays as documentation of the
# invariant, with its message rewritten so it no longer claims to test it.
expect(identical(manifest_body_hash(read_manifest(mf)$rows), read_manifest(mf)$content_hash),
       "read_manifest returns a self-consistent manifest by construction -- the DETECTION of an inconsistent one is asserted below, not here")

## --- foreign / malformed manifests HALT, they never parse as a baseline ------
# The donor project's manifest (archive/sync_subproject/FILE_MANIFEST.tsv) is
# path/size/md5 with no header line. Reading it as a baseline must be fatal.
legacy <- file.path(td, "legacy.tsv")
writeLines(c("path\tsize\tmd5", "analysis/a.R\t1\tdeadbeef"), legacy)
expect_error(read_manifest(legacy), "a legacy 3-column manifest (no header line)")
noheader <- file.path(td, "noheader.tsv")
writeLines(c("path\tmode\thash\tsize", "analysis/a.R\ttext\tdeadbeef\t1"), noheader)
expect_error(read_manifest(noheader), "a body with the right schema but no epoch header")
badhdr <- file.path(td, "badhdr.tsv")
writeLines(c("# epoch=2 content_hash=not-a-hash", "path\tmode\thash\tsize"), badhdr)
expect_error(read_manifest(badhdr), "an unparseable content_hash in the header")

# The three fixtures above all trip an EARLIER guard, so none of them reaches the
# column-schema check. This one carries a well-formed header over a foreign body,
# which is the only way to exercise that gate — without it, deleting the schema
# check would leave the suite green while a donor manifest verified as ours.
schema <- file.path(td, "schema.tsv")
writeLines(c(paste0("# epoch=1 content_hash=sha256:", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
             "path\tsize\tmd5", "analysis/a.R\t1\tdeadbeef"), schema)
expect_error(read_manifest(schema), "a well-formed header over a foreign 3-column body")
# ...and it must be diagnosed AS a schema problem. Without this the schema gate can be
# deleted and the fixture still errors, just further downstream with a message the
# runbook's troubleshooting table does not describe.
expect(grepl("unrecognised manifest schema",
             tryCatch(read_manifest(schema), error = conditionMessage), fixed = TRUE),
       "the foreign body is reported as a schema mismatch, not as a downstream symptom")

## --- the header must cover the body it ships with ----------------------------
# A partially transferred or hand-edited manifest used to parse cleanly, and verify
# then reported the lost rows as UNTRACKED and exited 0 — a corrupt baseline read as
# a clean audit.
tamper <- file.path(td, "tamper.tsv")
write_manifest(tamper, rows, prev_epoch = 0L)
tl <- readLines(tamper, warn = FALSE)
writeLines(tl[-length(tl)], tamper)                      # truncate one body row
expect_error(read_manifest(tamper), "a body that no longer matches its header hash")
writeLines(tl, tamper)
expect_equal(nrow(read_manifest(tamper)$rows), 2L, "...and the intact file still reads fine")
# The endpoint of a partial copy is a body with NO rows at all — header plus the
# column line. Pinning only the "lost the last row" shape leaves `nrow(rows) &&` a
# survivable mutation, and that shape reads back as a legitimately empty baseline.
writeLines(tl[1:2], tamper)
expect_error(read_manifest(tamper),
             "a body truncated to zero rows under a non-empty header hash")
# ...while a manifest that is genuinely empty still round-trips.
empt <- file.path(td, "genuinely_empty.tsv")
write_manifest(empt, empty_manifest_rows(), prev_epoch = 0L)
expect_equal(nrow(read_manifest(empt)$rows), 0L, "a real empty manifest is still valid")

## --- read_manifest_header: the lenient read that makes repair possible -------
hdr <- read_manifest_header(mf)
expect_equal(hdr$epoch, read_manifest(mf)$epoch, "the header read agrees with the full read")
writeLines(tl[-length(tl)], tamper)
expect_error(read_manifest(tamper), "the strict read still refuses a corrupt body")
expect_equal(read_manifest_header(tamper)$epoch, 1L,
             "...but the header read still recovers the epoch, so a re-issue stays monotone")
expect_equal(read_manifest_header(file.path(td, "none.tsv"))$epoch, 0L,
             "a missing manifest reads as epoch 0")
expect(is.na(read_manifest_header(noheader)$epoch),
       "a file with no header yields NA, which callers must treat as fatal")

## --- the baseline is installed atomically ------------------------------------
adir <- file.path(td, "atomic"); dir.create(adir, showWarnings = FALSE)
am <- file.path(adir, "M.tsv")
write_manifest(am, rows, prev_epoch = 0L)
expect_equal(list.files(adir, all.files = TRUE, no.. = TRUE), "M.tsv",
             "a successful write leaves no temp file behind (same-dir temp + rename)")
write_manifest(am, rows, prev_epoch = 1L)
expect_equal(list.files(adir, all.files = TRUE, no.. = TRUE), "M.tsv",
             "...and overwriting an existing manifest is still a single file")
expect_equal(read_manifest(am)$epoch, 2L, "...with the new epoch in place")
# A rejected write must not have touched the destination: validation and the whole
# serialisation happen before anything replaces the existing baseline.
intact <- readLines(am, warn = FALSE)
rejected <- rows; rejected$hash[1] <- "NA"
try(write_manifest(am, rejected, prev_epoch = 2L), silent = TRUE)
expect_equal(readLines(am, warn = FALSE), intact,
             "a rejected write leaves the existing manifest byte-identical")
expect_equal(list.files(adir, all.files = TRUE, no.. = TRUE), "M.tsv",
             "...and leaves no temp file behind either")
# True atomicity is not observable from a single-threaded test: both a direct write
# and a temp+rename end with one correct file on disk, so every assertion above is
# also satisfied by the pre-patch direct write. Pin the mechanism instead, or the
# truncation window §6 names silently reopens.
.wm <- paste(deparse(body(write_manifest)), collapse = " ")
expect(grepl("tempfile(", .wm, fixed = TRUE) && grepl("file.rename(", .wm, fixed = TRUE),
       "write_manifest installs via a temp file + rename, not by opening the destination")

# The second half of that claim used to be `!grepl('file(path, open = "wt")',
# .wm)` -- ONE historical spelling, matched literally. T-33, 2026-09-10: the
# whole temp+rename mechanism was replaced with `con <- file(path, "wb");
# writeBin(...); close(con)` and that assertion still passed, because the
# positional form deparses nowhere near the named one. Only the assertion above
# fired, so the claim "never opens the destination directly" was carried by
# nothing at all. Ask the question of the parse tree instead: does any write in
# the body reach `path`? file.rename(tmp, path) is the ONE legitimate mention,
# and it is not a write function.
.write_reaches <- function(f) {
  WFN <- c("file", "writeBin", "writeLines", "writeChar", "cat", "write.table",
           "write.csv", "saveRDS", "sink", "gzfile", "bzfile", "xzfile")
  found <- FALSE
  walk <- function(x) {
    if (!is.call(x)) return(invisible(NULL))
    fn <- if (is.name(x[[1]])) as.character(x[[1]]) else ""
    if (fn %in% WFN &&
        any(vapply(as.list(x)[-1], function(a) identical(a, quote(path)), logical(1))))
      found <<- TRUE
    for (i in seq_along(x)) {
      el <- tryCatch({ q <- x[[i]]; if (identical(q, quote(expr = ))) NULL else q },
                     error = function(...) NULL)
      if (!is.null(el) && is.call(el)) walk(el)
    }
  }
  walk(body(f))
  found
}
# POSITIVE CONTROL, first: a checker that cannot say TRUE proves nothing, which
# is the exact defect this replaces.
expect(.write_reaches(function(path, out) { con <- file(path, "wb"); writeBin(out, con); close(con) }),
       "POSITIVE CONTROL: the direct-write detector fires on a body that opens the destination positionally -- the spelling the old literal missed")
expect(.write_reaches(function(path, out) writeLines(out, path)),
       "...and on a plain writeLines to the destination")
expect(!.write_reaches(function(path, out) { tmp <- tempfile(); writeBin(out, tmp); file.rename(tmp, path) }),
       "NEGATIVE CONTROL: temp + rename is not a direct write -- file.rename() naming the destination is the whole point")
expect(!.write_reaches(write_manifest),
       "...and no write in write_manifest's body reaches the destination: only the temp file is opened")

## --- write-side validation ---------------------------------------------------
dup <- rows; dup$path <- c("analysis/a.R", "analysis/a.R")
expect_error(write_manifest(file.path(td, "dup.tsv"), dup, prev_epoch = 0L),
             "duplicate paths in the manifest")
badmode <- rows; badmode$mode[1] <- "guess"
expect_error(write_manifest(file.path(td, "badmode.tsv"), badmode, prev_epoch = 0L),
             "a mode outside {text,binary}")
badhash <- rows; badhash$hash[1] <- "NA"
expect_error(write_manifest(file.path(td, "badhash.tsv"), badhash, prev_epoch = 0L),
             "a hash that is not a 32-char md5 (the literal 'NA' is the one that matters)")
expect_error(write_manifest(file.path(td, "short.tsv"), rows[, c("path", "hash")], prev_epoch = 0L),
             "a rows frame missing required columns")
expect_error(write_manifest(file.path(td, "nae.tsv"), rows, prev_epoch = NA_integer_),
             "a missing prev_epoch")
# A forged or corrupted header can sit at the integer ceiling; the increment then
# becomes NA and sprintf("%d") would write the literal "NA" as the epoch.
expect_error(write_manifest(file.path(td, "ovf.tsv"), rows, prev_epoch = .Machine$integer.max),
             "an epoch that would overflow on increment")
expect_error(write_manifest(file.path(td, "neg.tsv"), rows, prev_epoch = -5L),
             "an epoch that is not positive after increment")

## --- exactly one header line -------------------------------------------------
# Two concatenated manifests: taking the first silently picks a winner.
twohdr <- file.path(td, "twohdr.tsv")
one <- readLines(mf, warn = FALSE)
writeLines(c(one, one), twohdr)
expect_error(read_manifest(twohdr), "a manifest carrying two '# epoch=' header lines")
# ...diagnosed as the duplicated header, not as whatever the doubled body trips next.
expect(grepl("header lines", tryCatch(read_manifest(twohdr), error = conditionMessage),
             fixed = TRUE),
       "...and reported as a concatenation, not as a downstream symptom")

## --- portable paths: one rule, shared by the lister and the serialiser -------
# Testable on every platform, unlike a fixture: Windows cannot create a file whose
# name contains a tab, so the filesystem-level test can only run on POSIX.
expect_error(assert_portable_paths("analysis/a\tb.R"), "a TAB in a path")
expect_error(assert_portable_paths("analysis/a\nb.R"), "a newline in a path")
expect_error(assert_portable_paths("analysis/a\x7fb.R"), "a DEL character in a path")
expect_error(assert_portable_paths("results/årsdata.tsv"), "a non-ASCII path")
expect(grepl("control character", tryCatch(assert_portable_paths("a\tb"), error = conditionMessage),
             fixed = TRUE),
       "a control character is named as such, not as a non-ASCII byte")
expect(grepl("non-ASCII", tryCatch(assert_portable_paths("å"), error = conditionMessage),
             fixed = TRUE),
       "...and a non-ASCII byte is named as such")
expect(isTRUE(assert_portable_paths(c("analysis/a.R", "doc/r-1_v2.md", "results/x y.tsv"))),
       "ordinary paths, including a space and punctuation, pass")
expect(isTRUE(assert_portable_paths(character(0))), "an empty path set passes")

# write_manifest creates its parent directory (Bianca bootstrap writes doc/ first).
deep <- file.path(td, "sub", "dir", "M.tsv")
expect_equal(write_manifest(deep, rows, prev_epoch = 0L), 1L, "write_manifest creates missing parent dirs")
expect(file.exists(deep), "...and the file lands there")

## --- line endings: one baseline, one byte representation, both hosts ---------
# Found by inspection, not by test, and the reason the suite could not see it is
# worth keeping in view: both "hosts" in the harness are R-on-Windows, so a file
# that only misparses under R-on-Linux is invisible here. These two assertions
# stand in for the platform the tests cannot run on.
crlf_rows <- data.frame(path = c("analysis/a.R", "doc/b.md"), mode = "text",
                        hash = c(fake_hash("a"), fake_hash("b")), size = c(1L, 2L),
                        stringsAsFactors = FALSE)
crlf_f <- file.path(tempdir(), "crlf_manifest.tsv")
write_manifest(crlf_f, crlf_rows, prev_epoch = 3L)
expect(!any(readBin(crlf_f, "raw", file.info(crlf_f)$size) == as.raw(13L)),
       "write_manifest emits LF only -- a CRLF baseline is unparseable by R on Linux")

# ...and a manifest that DID cross a CRLF-converting path must still read, because
# the transfer medium is exactly what invariant I7 assumes can do this.
crlf_b <- file.path(tempdir(), "crlf_manifest_crlf.tsv")
writeBin(charToRaw(gsub("\n", "\r\n", rawToChar(readBin(crlf_f, "raw", file.info(crlf_f)$size)),
                        fixed = TRUE)), crlf_b)
m_crlf <- read_manifest(crlf_b)
expect_equal(m_crlf$rows$path, crlf_rows$path, "a CRLF-converted manifest still parses")
expect_equal(m_crlf$epoch, 4L, "with its epoch intact")
expect(m_crlf$content_hash == manifest_body_hash(crlf_rows),
       "and its header hash still covers its body")

## --- case collisions: distinct on Linux, one file everywhere else --------------
# The secure host is Linux; a local host is very often Windows or a default macOS
# install, where the filesystem is case-insensitive. This cannot be tested against
# a real tree on those hosts -- creating the second file just overwrites the first,
# which IS the hazard -- so the rule is a function over a path vector and is tested
# as one.
expect(length(case_collisions(character(0))) == 0L, "no paths, no collisions")
expect(length(case_collisions(c("analysis/a.R", "doc/b.md"))) == 0L,
       "paths that differ by more than case do not collide")
cc1 <- case_collisions(c("doc/Notes.md", "analysis/a.R", "doc/notes.md"))
expect(length(cc1) == 1L, "two paths differing only in case are one collision group")
expect(identical(cc1[[1]], c_sort(c("doc/Notes.md", "doc/notes.md"))),
       "and the group lists both members, in the manifest's own ordering")
cc2 <- case_collisions(c("a/X", "a/x", "b/Y", "b/y", "c/z"))
expect(length(cc2) == 2L, "two independent groups are reported separately")
expect(!length(case_collisions(c("doc/notes.md", "analysis/notes.md"))),
       "the same basename in different directories is NOT a collision -- the full path differs")
cc3 <- case_collisions(c("a/f", "a/F", "a/f"))
expect(length(cc3) == 1L && length(cc3[[1]]) == 2L,
       "a duplicated path does not inflate the group -- members are unique")

