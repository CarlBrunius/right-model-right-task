# test_hash_util.R — content identity: sha256 of raw bytes (spec §5, invariant I7).
# Run via: Rscript src/tests/run_tests.R   (cwd = project root)
source("src/hash_util.R")

td <- file.path(tempdir(), "hu")
if (dir.exists(td)) unlink(td, recursive = TRUE, force = TRUE)
dir.create(td, recursive = TRUE, showWarnings = FALSE)
w <- function(name, bytes) {
  p <- file.path(td, name)
  writeBin(if (is.raw(bytes)) bytes else charToRaw(bytes), p)
  p
}

## --- mode classification -----------------------------------------------------
expect_equal(hash_mode("analysis/a.R"), "text", "'.R' is text mode")
expect_equal(hash_mode("doc/report.MD"), "text", "extension match is case-insensitive")
expect_equal(hash_mode("results/p.png"), "binary", "'.png' is binary mode")
expect_equal(hash_mode("archive/x.docx"), "binary", "unknown extension defaults to binary (safe)")
expect_equal(hash_mode("Makefile"), "binary", "no extension defaults to binary (safe)")
expect_equal(hash_mode("doc/notes.hidden.md"), "text", "a multi-dot name uses the last segment")
expect_equal(hash_mode(c("a.R", "b.png")), c("text", "binary"), "hash_mode is vectorised")

# Pin the whole allowlist, not a sample of it. Dropping one entry (say ".sh" or
# ".tsv") makes those files hash as binary, and the first CRLF round trip then
# produces a permanent DIFFER — always fatal, no --strict needed.
expect_equal(hash_mode(paste0("d/f.", TEXT_EXT)), rep("text", length(TEXT_EXT)),
             "every TEXT_EXT entry classifies as text")
expect_equal(hash_mode(paste0("d/f.", toupper(TEXT_EXT))), rep("text", length(TEXT_EXT)),
             "...and each of them upper-cased")
expect(all(c("r", "rmd", "md", "txt", "tsv", "csv", "json", "sh", "yml", "yaml") %in% TEXT_EXT),
       "the allowlist still covers every text type this project transfers")
expect_equal(hash_mode(paste0("d/f.", c("png", "pdf", "rds", "RData", "docx", "xlsx", "qza", "biom"))),
             rep("binary", 8L), "data and binary types are never text")

## --- identity is RAW BYTES, one rule for both modes (changed 2026-09-02) -----
# These assertions are the inverse of what they said until 2026-09-02, and the
# inversion is the point. The old text identity was md5 of the bytes with every
# 0x0D removed, so a CRLF <-> LF conversion in flight was not a mismatch (I7). Two
# independent cross-model reviews showed that stripping EVERY CR is not line-ending
# normalisation: "A\rB" and "AB" became one identity, so a bare CR was invisible.
#
# The repair is not a smarter filter. GNU sed 4.9 on Git-for-Windows strips BOTH
# CRs from "x\r\r\n" -- the Windows build translates CR in the C runtime before the
# regex runs -- so no shell text filter agrees with R across the two hosts. Line
# endings are settled on disk instead (.gitattributes: * text=auto eol=lf), and
# pack_transfer refuses to ship a text payload containing a CR.
crlf <- w("crlf.R", "a\r\nb\r\n")
lf   <- w("lf.R",   "a\nb\n")
expect(content_hash(crlf) != content_hash(lf),
       "CRLF and LF are DIFFERENT content now -- equal hash means equal bytes, literally")
expect_equal(content_hash(crlf, mode = "text"), content_hash(crlf, mode = "binary"),
             "mode no longer selects a hashing rule: the same file hashes the same either way")

# The collision that ended the CR-stripping design.
bare <- w("bare.txt", "A\rB\n")
flat <- w("flat.txt", "AB\n")
expect(content_hash(bare) != content_hash(flat),
       "a bare CR is visible: 'A\\rB' and 'AB' are no longer one identity")

# A 0x0D in a binary was always content; it is now content everywhere.
a <- w("a.png", as.raw(c(1, 13, 2)))
b <- w("b.png", as.raw(c(1,  0, 2)))
expect_equal(hash_mode(a), "binary", "png is binary mode")
expect(content_hash(a) != content_hash(b), "a flipped 0x0D byte is a content difference")
expect(content_hash(a, mode = "text") != content_hash(w("c.png", as.raw(c(1, 2)))),
       "and text mode no longer strips it, so it cannot be masked by a mislabelled extension")

## --- has_cr(): the guard that replaces I7's tolerance ------------------------
expect(has_cr(crlf), "has_cr finds a CRLF")
expect(has_cr(bare), "has_cr finds a bare CR")
expect(!has_cr(lf), "and reports none in an LF file")
expect(!has_cr(w("empty2.txt", raw(0))), "an empty file has no CR (and is not an error)")

## --- hashes are tagged sha256 over the raw bytes -----------------------------
empty <- w("empty.txt", raw(0))
expect_equal(content_hash(empty),
             "sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
             "empty file hashes to the sha256 of nothing")
# The reference is the PUBLISHED sha256 of "abc" (NIST FIPS 180-2, D.1), not a
# value this R computes. Two reasons, and the second is why this line changed:
#   * a reference taken from tools::sha256sum() checks the implementation against
#     itself on any R where content_hash() also picks that implementation;
#   * tools::sha256sum() DOES NOT EXIST BELOW R 4.5, and the stated floor here is
#     R 3.6.0 -- Bianca's. Calling it aborted this whole file under 3.6.0 (found
#     2026-09-05 by running the suite there), losing every assertion after it
#     while the 4.x run stayed green. hash_util.R has always known this and falls
#     back to external sha256sum; the test that guarded it did not.
expect_equal(content_hash(w("bin.dat", charToRaw("abc"))),
             "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
             "content_hash == the published sha256 of the bytes, tagged")
expect(grepl("^sha256:[0-9a-f]{64}$", content_hash(crlf)), "hash is a tagged sha256")

## --- the algorithm tag fails CLOSED -----------------------------------------
# A baseline written under another algorithm must be refused, not compared against.
# Comparing across algorithms reports every file as different, which looks like
# catastrophic drift and invites exactly the wrong response.
expect(is_hash(paste0("sha256:", strrep("a", 64))), "a tagged sha256 is recognised")
expect(!is_hash(strrep("a", 32)), "a bare md5 is NOT a hash any more")
expect(!is_hash(strrep("a", 64)), "nor is an untagged sha256 -- the tag is required")
expect(!is_hash(paste0("md5:", strrep("a", 32))),
       "nor a tagged hash from another algorithm")
expect_equal(hash_hex(paste0("sha256:", strrep("a", 64))), strrep("a", 64),
             "hash_hex strips the tag")
expect_error(hash_hex(strrep("a", 32)), "hash_hex refuses an md5 rather than truncating it")
expect_error(hash_hex(paste0("md5:", strrep("a", 32))), "and refuses a foreign algorithm")

## --- hash_short(): the display form, and why it does NOT halt ----------------
# Three call sites had independently written substr(h, 1L, 8L) on a TAGGED hash,
# which is "sha256:" plus ONE hex digit -- the same string for every file, and
# useless as the pin a reviewer is asked to check. One of them announced "the
# decision was about different bytes" while printing two identical strings.
expect_equal(hash_short(paste0("sha256:", strrep("a", 64))), strrep("a", 8L),
             "hash_short strips the tag and gives 8 hex digits")
# Computed once and pinned, then asserted about. Written inline as
# `!grepl("sha256", hash_short(fake_hash("c")))` this was an absence claim over a
# value nothing else in the file constrained: a hash_short() that returned "" for
# everything satisfied it (T-33, 2026-09-10).
.hs_tagged <- hash_short(fake_hash("c"))
expect_equal(.hs_tagged, strrep("c", 8L),
             "hash_short returns the first 8 hex digits of the value, tag removed")
expect(!grepl("sha256", .hs_tagged, fixed = TRUE),
       "and never the tag itself, which was the whole defect")
expect_equal(hash_short(paste0("sha256:", strrep("a", 64)), 12L), strrep("a", 12L),
             "the length is adjustable for callers that want a longer stub")
# The deliberate DIFFERENCE from hash_hex, which the comment beside it records:
# this one is for prose, so it degrades. Aborting an outbound leg over a value
# that was only ever going to be printed would turn cosmetics into a refusal.
# Anything computing an IDENTITY -- a bundle_id, a payload filename -- uses
# hash_hex and takes the halt instead.
.hs_md5 <- hash_short(strrep("a", 32))
expect_equal(.hs_md5, "<not a tagged hash>",
             "hash_short marks an untagged value instead of returning part of it")
expect(!grepl("^a", .hs_md5),
       "hash_short DEGRADES on an md5 rather than truncating it into something plausible")
expect(is.character(hash_short(NA_character_)) && length(hash_short(NA_character_)) == 1L,
       "and on NA, rather than halting -- it is a display helper, not a gate")
expect_equal(hash_short(c(fake_hash("a"), "not-a-hash")),
             c(strrep("a", 8L), "<not a tagged hash>"),
             "it is vectorised, and marks the bad element instead of dropping it")

## --- the external sha256 path agrees with the base-R one --------------------
# Bianca's R_packages modules default to R 4.3.1, which has no tools::sha256sum
# (measured 2026-09-02), so hash_util falls back to the coreutils `sha256sum`
# command -- which means the RECEIVING host computes content identity with a
# different implementation from the sender. Invariant I8 does not survive those
# two disagreeing, and this host is the only place both can be run side by side.
#
# The fallback is forced by masking tools::sha256sum out of the ls() that the
# discovery block consults, which is less invasive than unloading the namespace
# and does not depend on the R version this suite happens to run under.
if (.HASH_IMPL$name == "tools::sha256sum" && nzchar(Sys.which("sha256sum"))) {
  .fb <- new.env(parent = globalenv())
  .fb$ls <- function(name, ...) {
    v <- base::ls(name, ...)
    if (identical(name, asNamespace("tools"))) setdiff(v, "sha256sum") else v
  }
  sys.source("src/hash_util.R", envir = .fb)
  expect(grepl("external", .fb$.HASH_IMPL$name, fixed = TRUE),
         paste("the fallback really is the external command -", .fb$.HASH_IMPL$name))
  # Every byte pattern a normalising or line-oriented implementation gets wrong,
  # plus the empty file and a name that makes coreutils escape its output line.
  .cases <- list(crlf = charToRaw("a\r\nb\r\n"), bare = charToRaw("A\rB\n"),
                 flat = charToRaw("AB\n"),      nonl = charToRaw("no final LF"),
                 high = as.raw(c(0x89, 0x50, 0x0d, 0x0a, 0x00, 0x0d, 0xff)),
                 empty = raw(0))
  .bad <- character(0)
  for (.n in names(.cases)) {
    .p <- w(paste0("fb_", .n, ".bin"), .cases[[.n]])
    .a <- content_hash(.p, "binary"); .b <- .fb$content_hash(.p, "binary")
    if (!identical(.a, .b)) .bad <- c(.bad, sprintf("%s: %s vs %s", .n, .a, .b))
  }
  expect(!length(.bad),
         paste("tools::sha256sum and the external sha256sum agree on every pattern -",
               paste(.bad, collapse = "; ")))
  # GNU coreutils escapes a filename containing a backslash and marks the line with
  # a leading backslash, which the parser has to strip. A tracked path may legally
  # contain one (assert_portable_paths permits printable ASCII), so this is not a
  # Windows-only concern -- and it is what broke the first version of the parser.
  # GUARD-OK: environmental. A backslash IS the separator on Windows, so the
  # fixture path cannot be created there at all; the branch says so at run time.
  if (.Platform$OS.type == "windows") {
    cat("     (the backslash-in-filename case cannot be built on Windows, where\n",
        "      a backslash IS the path separator -- it is NOT tested here.)\n", sep = "")
  } else {
    .bs <- w("fb_back\\slash.bin", charToRaw("x\n"))
    expect(identical(content_hash(.bs, "binary"), .fb$content_hash(.bs, "binary")),
           "...including a path containing a backslash, which coreutils escapes")
  }
} else {
  cat("\n  !! SKIPPED — this R has no tools::sha256sum, or no external sha256sum,\n",
      "     so the two implementations were NOT compared. Not a pass.\n", sep = "")
}

## --- T-45: the external hasher on a path with a SPACE ------------------------
# Found 2026-11-26 on Bianca (R < 4.5 loaded): postrun halted on a tracked doc
# whose name had spaces. system2() does not quote its arguments, so the path was
# split and sha256sum exited non-zero. Forced external here on EVERY R -- the
# block above runs only where tools::sha256sum exists -- so this runs under both
# R 4.6.1 and 3.6.0 and the gap between their counts stays exactly 2.
if (nzchar(Sys.which("sha256sum"))) {
  .fs <- new.env(parent = globalenv())
  .fs$ls <- function(name, ...) {
    v <- base::ls(name, ...)
    if (identical(name, asNamespace("tools"))) setdiff(v, "sha256sum") else v
  }
  sys.source("src/hash_util.R", envir = .fs)
  .sp <- w("fb space in name v2.docx", charToRaw("same bytes\n"))
  .ns <- w("fb_no_space.docx", charToRaw("same bytes\n"))
  expect(grepl("external", .fs$.HASH_IMPL$name, fixed = TRUE) &&
           identical(.fs$.sha256_file(.sp), .fs$.sha256_file(.ns)) &&
           !is.na(.fs$.sha256_file(.ns)),
         paste0("T-45: the EXTERNAL sha256 hashes a path containing spaces, to the same digest ",
                "as the same bytes elsewhere -- impl: ", .fs$.HASH_IMPL$name,
                "; got: ", .fs$.sha256_file(.sp)))
} else {
  cat("\n  !! SKIPPED — no external sha256sum on PATH, so T-45's space-in-path case\n",
      "     was NOT run. Not a pass.\n", sep = "")
}

## --- failure is loud ---------------------------------------------------------
expect_error(content_hash(file.path(td, "does_not_exist.R")), "hashing a missing file")
expect_error(content_hash(td), "hashing a directory")
expect_error(content_hash(crlf, mode = "raw"), "an unknown hash mode")
# tools::sha256sum() returns NA *without warning* for a file it cannot read, and
# file.exists() only tests F_OK -- so an existing but locked file used to be written
# into a baseline row as the literal "NA": a silently corrupted content-identity
# record. That guard is the one that has to survive, and it now covers every file
# rather than only binaries, because there is one branch.
.ch <- paste(deparse(body(content_hash)), collapse = " ")
expect(grepl("could not be read", .ch, fixed = TRUE),
       "content_hash fails loudly on an unreadable file rather than recording NA")
expect(grepl("is.na(h)", .ch, fixed = TRUE),
       "...by checking the NA that sha256sum returns silently")
# The old size/short-read guards belonged to the CR-stripping text branch, which
# read the file into R to filter it. There is no such branch now, so there is no
# size to misread -- recorded here so their absence is not read as a regression.
expect(!grepl("short read", .ch, fixed = TRUE),
       "and the old text branch's short-read guard is gone with the branch it guarded")

## --- C-locale ordering (host-independence of the manifest body hash) ---------
# The default collation is locale-dependent (this dev box is Swedish_Sweden.utf8,
# Bianca is a Linux locale). The manifest's content_hash is computed over rows in
# sorted order, so a locale-dependent sort gives the SAME content a DIFFERENT
# baseline hash on the two hosts — invariant I8 fails and Plan 2's A0 stale-baseline
# guard would HALT on every exchange. c_sort/c_order must be C-locale (radix).
expect_equal(c_sort(c("doc/a.md", "doc/A.md")), c("doc/A.md", "doc/a.md"),
             "c_sort orders by byte value, not by locale collation (I8)")
expect_equal(c_order(c("b", "A", "_")), c(2L, 3L, 1L),
             "c_order is byte order: 'A' (0x41) < '_' (0x5F) < 'b' (0x62)")
expect_equal(c_sort(character(0)), character(0), "c_sort tolerates an empty vector")
