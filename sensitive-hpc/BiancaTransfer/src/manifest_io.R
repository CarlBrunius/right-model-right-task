# =============================================================================
# src/manifest_io.R — the baseline manifest: one header line + a TSV body.
# Base R only. Spec §6 (baseline = the 3-way reference), invariants I8/I11.
#
# REQUIRES src/hash_util.R to be sourced first (hash_of_raw, is_hash, c_order).
#
# On-disk format:
#     # epoch=<int> content_hash=<sha256: of the canonical body>
#     path<TAB>mode<TAB>hash<TAB>size
#     analysis/a.R<TAB>text<TAB>sha256:<64 hex><TAB>123
#     ...
#
# - Rows are stored in C-locale path order, so the file is byte-comparable
#   across hosts regardless of either host's collation locale.
# - content_hash covers path+mode+hash ONLY. size is never authoritative (§5)
#   and never enters an equality test; it is carried for humans.
# - The header hash is computed over an in-memory canonical serialisation
#   (TAB-joined, LF-separated), NOT over the file bytes — so a line-ending
#   conversion in transit cannot change a manifest's identity.
# - The FILE is written as LF bytes, and read CR-tolerantly. Identity surviving a
#   CRLF conversion is not the same as the file still PARSING after one: R's
#   readLines() on Linux leaves the CR in place, which breaks the header and the
#   column names while leaving the body hash intact. This file is written on
#   Windows and read on Bianca, so both halves matter.
# =============================================================================

if (!exists("hash_of_raw") || !exists("c_order")) {
  stop("src/manifest_io.R requires src/hash_util.R — source('src/hash_util.R') first")
}

MANIFEST_COLS <- c("path", "mode", "hash", "size")

# Read the manifest as BYTES and split on LF ourselves, then drop a trailing CR.
#
# Not readLines(): that goes through a text connection, which behaves differently
# on the two hosts. On Windows it silently strips CRLF; on Linux it splits on LF
# alone and leaves the 0x0D on the end of every line, which makes content_hash stop
# looking like a hash and turns the column header into "size\r". Reading bytes makes
# the parse identical on both hosts BY CONSTRUCTION rather than by accident of which
# platform is doing it -- the same reason write_manifest emits raw LF.
#
# It also makes the CR-tolerance testable. Under readLines() a test for it passes on
# Windows whether the tolerance is there or not, so the test could not fail -- which
# a mutation run duly demonstrated, and which is precisely the blind spot that let
# the CRLF bug exist in the first place.
.manifest_lines <- function(path) {
  n <- file.info(path)$size
  if (is.na(n)) stop("manifest exists but its size is unreadable: ", path)
  if (n == 0L) return(character(0))
  b <- readBin(path, "raw", n)
  # Check the BYTES before making a string of them. rawToChar() on a file holding
  # one non-UTF-8 byte yields a string R calls "invalid in this locale"; strsplit
  # then returns garbage and the caller blames the HEADER -- which is pure ASCII
  # and perfectly intact ("unparseable epoch in manifest header: 'NA'").
  # read_manifest_header() then reports epoch NA, which is precisely the state
  # sc_write refuses to write over, so one stray byte bricks the baseline behind a
  # diagnosis pointing at the wrong part of the file. Found by the adversarial
  # audit, 2026-09-02, and reproduced.
  #
  # A manifest is ASCII by construction -- assert_portable_paths gates every path
  # at write time -- so a high byte here is corruption in transit, which is the
  # exact case this protocol exists to catch. Name it precisely.
  bad <- which(b > as.raw(127L))
  if (length(bad)) {
    stop("manifest contains ", length(bad), " non-ASCII byte(s), first at offset ", bad[1],
         ": ", path, " -- a manifest is written ASCII-only, so this is corruption in",
         " transit, not a formatting difference. The header itself may be intact, so do",
         " NOT re-issue blindly: re-copy from the host that owns the baseline and compare.")
  }
  sub("\r$", "", strsplit(rawToChar(b), "\n", fixed = TRUE)[[1]])
}

empty_manifest_rows <- function() {
  data.frame(path = character(0), mode = character(0), hash = character(0),
             size = integer(0), stringsAsFactors = FALSE)
}

# Paths are restricted to PRINTABLE ASCII. One definition, used both when listing the
# tree and when serialising it, so the two can never drift apart. Two distinct faults:
#   control characters — a TAB or LF is ASCII and legal in a POSIX filename, and it
#     breaks the format itself: a tab splits the row into extra fields, so a manifest
#     written from such a path cannot be read back at all.
#   non-ASCII — enc2utf8() resolves a string marked "unknown" using the READING host's
#     native encoding, so one filename could serialise to different bytes on the two
#     hosts: one tree, two baseline hashes, and I8 fails silently.
assert_portable_paths <- function(paths, what = "tracked path(s)") {
  if (!length(paths)) return(invisible(TRUE))
  ctrl <- paths[grepl("[\x01-\x1f\x7f]", paths, useBytes = TRUE)]
  if (length(ctrl)) {
    stop("control character(s) in ", what, ": ", paste(encodeString(ctrl), collapse = ", "),
         " — rename before syncing; a tab or newline in a path corrupts the manifest format")
  }
  bad <- paths[grepl("[^\x20-\x7e]", paths, useBytes = TRUE)]
  if (length(bad)) {
    stop("non-ASCII character(s) in ", what, ": ", paste(encodeString(bad), collapse = ", "),
         " — rename before syncing; such a name is not guaranteed to serialise to the same",
         " bytes on both hosts, which would give one tree two different baseline hashes (I8)")
  }
  invisible(TRUE)
}

# Paths that are DISTINCT on a case-sensitive filesystem and the SAME file on a
# case-insensitive one. The secure host is Linux; a local host is very often
# Windows or a default macOS install, where APFS is case-insensitive unless
# deliberately formatted otherwise. Advisory, not an error: a project whose hosts
# are all case-sensitive is entitled to such names, and the manifest itself is
# perfectly well-formed either way. Returns a list of the colliding groups, each
# in c_sort order, or an empty list.
case_collisions <- function(paths) {
  paths <- unique(paths)                 # the same path twice is not a collision
  if (!length(paths)) return(list())
  k <- tolower(paths)
  g <- lapply(unique(k[duplicated(k)]), function(d) c_sort(paths[k == d]))
  g[lengths(g) > 1L]                     # ...and neither is a group of one
}

manifest_body_hash <- function(rows) {
  if (!is.data.frame(rows) || !all(c("path", "mode", "hash") %in% names(rows))) {
    stop("manifest_body_hash: need a data.frame with path/mode/hash columns")
  }
  assert_portable_paths(rows$path, "manifest row path(s)")
  canon <- ""
  if (nrow(rows)) {
    o <- c_order(rows$path)
    canon <- paste(paste(rows$path[o], rows$mode[o], rows$hash[o], sep = "\t"), collapse = "\n")
  }
  hash_of_raw(charToRaw(enc2utf8(canon)))
}

# Parse ONLY the header, without validating the body. This is the lenient read that
# lets sc_write re-issue a manifest whose body is corrupt while still advancing the
# epoch monotonically — read_manifest() rightly refuses such a file, but refusing it
# to the one tool that can repair it would leave no way back. epoch is NA when the
# header itself is unusable, which callers must treat as fatal.
read_manifest_header <- function(path) {
  if (!file.exists(path)) return(list(epoch = 0L, content_hash = NA_character_))
  ln <- .manifest_lines(path)
  hdr <- ln[startsWith(ln, "# epoch=")]
  if (!length(hdr)) return(list(epoch = NA_integer_, content_hash = NA_character_))
  epoch <- suppressWarnings(as.integer(sub("^# epoch=([0-9]+).*$", "\\1", hdr[1])))
  chash <- sub("^.*content_hash=([^ ]*).*$", "\\1", hdr[1])
  list(epoch = epoch,
       content_hash = if (is_hash(chash)) chash else NA_character_)
}

# A missing manifest is the bootstrap state, not an error: epoch 0, zero rows.
# Anything that exists but is not a baseline manifest is fatal — a foreign or
# legacy file must never be silently accepted as the shared baseline.
read_manifest <- function(path) {
  if (!file.exists(path)) {
    return(list(epoch = 0L, content_hash = NA_character_, rows = empty_manifest_rows()))
  }
  ln <- .manifest_lines(path)

  hdr <- ln[startsWith(ln, "# epoch=")]
  if (!length(hdr)) {
    stop("not a baseline manifest (no '# epoch=' header line): ", path,
         " — a legacy or foreign manifest must not be read as a baseline")
  }
  # Exactly one. Taking the first silently picks a winner when two manifests have
  # been concatenated, which is a realistic outcome of a botched append or copy.
  if (length(hdr) > 1L) {
    stop("manifest has ", length(hdr), " '# epoch=' header lines: ", path,
         " — two manifests appear to have been concatenated; re-issue it")
  }
  hdr <- hdr[1]
  epoch <- suppressWarnings(as.integer(sub("^# epoch=([0-9]+).*$", "\\1", hdr)))
  if (is.na(epoch)) stop("unparseable epoch in manifest header: '", hdr, "' in ", path)
  chash <- sub("^.*content_hash=([^ ]*).*$", "\\1", hdr)
  if (!is_hash(chash)) {
    # Name the actual problem. A 32-hex value is not "unparseable" -- it is a
    # perfectly good md5 from before content identity moved to sha256, and saying
    # "unparseable" sends the reader to look for corruption in an intact file. The
    # 2026-09-02 audit already found one message that blamed an intact header.
    legacy <- grepl("^[0-9a-f]{32}$", chash)
    stop(if (legacy)
      paste0("this is a PRE-2026-09-02 baseline: its content_hash is an md5 (",
             chash, "), and content identity is now ", HASH_ALGO, ".
",
             "  The file is not corrupt -- the algorithm changed, and comparing across the
",
             "  two would report every file as different. Re-create the baseline on the host
",
             "  that owns it (`Rscript src/sync_check.R write`) and bring the new manifest to
",
             "  the other host before exchanging anything. In: ", path)
    else
      paste0("unparseable content_hash in manifest header: '", hdr, "' in ", path,
             " (expected ", HASH_ALGO, ":<64 hex>)"))
  }

  # Parse the body by hand rather than handing the file to read.table: with a
  # header-only body read.table returns logical(0) columns, and comment.char
  # stripping would mangle any path containing '#'.
  body_ln <- ln[!startsWith(ln, "#")]
  body_ln <- body_ln[nzchar(body_ln)]
  if (!length(body_ln)) stop("manifest has no column-header line: ", path)
  cols <- strsplit(body_ln[1], "\t", fixed = TRUE)[[1]]
  if (!identical(cols, MANIFEST_COLS)) {
    stop("unrecognised manifest schema in ", path, ": got [", paste(cols, collapse = ", "),
         "], expected [", paste(MANIFEST_COLS, collapse = ", "), "]")
  }
  if (length(body_ln) == 1L) {
    rows <- empty_manifest_rows()
  } else {
    rows <- read.table(text = body_ln, sep = "\t", header = TRUE, quote = "",
                       comment.char = "", colClasses = "character",
                       stringsAsFactors = FALSE)
    rows$size <- suppressWarnings(as.integer(rows$size))
  }

  # The header hash must cover the body it ships with. Without this check a
  # partially-transferred or hand-edited manifest parses cleanly, and verify then
  # reports the lost rows as UNTRACKED and exits 0 — a corrupt baseline passing as
  # a clean audit. It also keeps baseline_identity() honest: the (epoch,
  # content_hash) pair that I8 and Plan 2's A0 guard compare must describe these rows.
  # Scope note (considered, declined): the epoch is header text that nothing here
  # validates, so a hand-edited epoch over an intact body still reads clean. Covering
  # it would mean hashing the header, which contradicts §6's definition of
  # content_hash as covering the body. It is also self-surfacing: a corrupted epoch
  # makes the two hosts' (epoch, content_hash) pairs disagree, which is exactly what
  # A0 HALTs on. Deliberate tampering is out of scope — there is no signature here.
  actual <- manifest_body_hash(rows)
  if (!identical(actual, chash)) {
    stop("manifest is corrupt — header content_hash does not cover its body: ", path,
         " (header ", chash, ", body ", actual, ", ", nrow(rows),
         " rows) — re-issue it from the host that owns the baseline")
  }
  list(epoch = epoch, content_hash = chash, rows = rows)
}

write_manifest <- function(path, rows, prev_epoch) {
  if (!is.data.frame(rows) || !all(MANIFEST_COLS %in% names(rows))) {
    stop("write_manifest: rows must be a data.frame with columns [",
         paste(MANIFEST_COLS, collapse = ", "), "]")
  }
  if (length(prev_epoch) != 1L || is.na(suppressWarnings(as.integer(prev_epoch)))) {
    stop("write_manifest: prev_epoch must be a single non-NA integer")
  }
  rows <- rows[c_order(rows$path), MANIFEST_COLS, drop = FALSE]
  if (anyDuplicated(rows$path)) {
    stop("write_manifest: duplicate paths in rows: ",
         paste(unique(rows$path[duplicated(rows$path)]), collapse = ", "))
  }
  if (nrow(rows) && !all(rows$mode %in% c("text", "binary"))) {
    stop("write_manifest: mode must be 'text' or 'binary', got: ",
         paste(unique(setdiff(rows$mode, c("text", "binary"))), collapse = ", "))
  }
  if (nrow(rows) && !all(is_hash(rows$hash))) {
    stop("write_manifest: every hash must be ", HASH_ALGO, ":<64 hex>, got: ",
         paste(unique(rows$hash[!is_hash(rows$hash)]), collapse = ", "))
  }

  epoch <- suppressWarnings(as.integer(prev_epoch) + 1L)   # overflow handled explicitly below
  # A forged or corrupted header can carry an epoch at the integer ceiling; the
  # increment then silently becomes NA and sprintf("%d") writes the literal "NA".
  if (is.na(epoch) || epoch < 1L) {
    stop("write_manifest: epoch would overflow or is not positive (prev_epoch = ",
         prev_epoch, ") — the previous header is not trustworthy")
  }
  chash <- manifest_body_hash(rows)
  dir.create(dirname(path), showWarnings = FALSE, recursive = TRUE)

  # Write to a temp file in the DESTINATION's own directory, then rename over the
  # target: same filesystem, so the replacement is atomic and an interrupted write
  # can never leave a half-written baseline (spec §6). Base R has no fsync, so the
  # full §6 install — fsync + verified backup — belongs to Plan 2's install step;
  # this closes the truncation window that is reachable from here.
  # LF bytes, explicitly -- NOT a text connection. On Windows "wt" translates \n to
  # CRLF, and this exact file travels to Bianca as the bundle's MANIFEST_CANDIDATE
  # and is installed there as the baseline. R on Linux then cannot parse it: the
  # header's content_hash comes back with a CR attached and the column header reads
  # "size\r". The whole test suite missed it because both hosts in the harness are
  # R-on-Windows. Every other file the protocol emits (PLACEMENT.tsv, TOMBSTONES.tsv,
  # BUNDLE_META.tsv) already goes out as raw LF bytes; this one was the exception.
  # It also means one logical baseline now has ONE byte representation on both
  # hosts, which is what I8 is about.
  tmp <- tempfile(pattern = ".manifest.tmp", tmpdir = dirname(path))
  out <- c(sprintf("# epoch=%d content_hash=%s", epoch, chash),
           paste(MANIFEST_COLS, collapse = "\t"),
           if (nrow(rows)) paste(rows$path, rows$mode, rows$hash, rows$size, sep = "\t")
           else character(0))
  writeBin(charToRaw(paste0(paste(out, collapse = "\n"), "\n")), tmp)
  if (!file.rename(tmp, path)) {
    unlink(tmp)
    stop("write_manifest: could not install the manifest at ", path,
         " (the previous one, if any, is untouched)")
  }
  epoch
}

# The (epoch, content_hash) pair that identifies a baseline. Plan 2's A0 guard
# compares the incoming bundle's pair against the local one before classifying
# anything, and checks self-consistency with manifest_body_hash(m$rows).
baseline_identity <- function(x) {
  m <- if (is.character(x)) read_manifest(x) else x
  if (!is.list(m) || !all(c("epoch", "content_hash") %in% names(m))) {
    stop("baseline_identity: need a manifest path or a read_manifest() result")
  }
  list(epoch = as.integer(m$epoch), content_hash = as.character(m$content_hash))
}
