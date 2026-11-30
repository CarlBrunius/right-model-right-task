# =============================================================================
# src/hash_util.R — content identity. Base R only (tools::sha256sum).
# Spec §5 (per-row hash mode; size is never authoritative), invariant I7.
#
# Sourced by src/manifest_io.R and src/sync_check.R, and by their tests.
#
# CONTENT IDENTITY IS THE SHA-256 OF THE FILE'S RAW BYTES. No normalisation, no
# filter, no per-mode branch. Two consequences, both deliberate:
#
#   * equal hash means equal bytes, literally, so `sha256sum -c` and `cmp` agree
#     with the manifest and no custom wrapper is needed to check a tree
#   * the two hosts must therefore HOLD the same bytes, which is what
#     `* text=auto eol=lf` in .gitattributes is for
#
# WHY THERE IS NO LONGER A CR-STRIPPING TEXT MODE (changed 2026-09-02)
# The old text identity was md5 of the bytes with every 0x0D removed, so that a
# CRLF <-> LF conversion in flight was not a mismatch (I7). Two independent
# cross-model reviews pointed out that stripping EVERY CR is not line-ending
# normalisation: it made "A\rB" and "AB" one identity, so a bare CR anywhere in a
# text file was invisible to the protocol.
#
# The obvious repair -- strip CR only before LF -- does not survive contact with
# the platforms. GNU sed 4.9 on Git-for-Windows strips BOTH carriage returns from
# "x\r\r\n", because the Windows build translates CR in the C runtime before the
# regex ever runs. So no shell TEXT filter can be trusted to agree with R across
# the two hosts, and any filter in the pipeline is a place where they can diverge.
# `tr -d '\r'` was byte-oriented and safe, which is why the original design chose
# it; it was the STRIPPING that was wrong, not the tool.
#
# Removing the filter removes the class of problem. Line endings are now settled
# once, on disk, by git -- and src/pack_transfer.R refuses to ship a text payload
# containing a CR, so a stray one is caught on the sender where it is fixable
# rather than on the receiver after the transfer is spent.
#
# ALGORITHM TAGGING
# Every hash written down carries its algorithm: "sha256:<64 hex>". A manifest is
# therefore self-describing, and a host handed one written under a different
# algorithm fails closed instead of comparing across algorithms and concluding
# that every file differs. This migration is the argument for it.
# =============================================================================

HASH_ALGO <- "sha256"
.HASH_RE  <- "^sha256:[0-9a-f]{64}$"

# --- where the digest comes from ------------------------------------------------
# tools::sha256sum() is NOT in every R this has to run on. Measured on Bianca
# 2026-09-02: the R_packages module family there defaults to R 4.3.1, which has
# tools::md5sum but no tools::sha256sum, and the stated floor for this project is
# base R 3.6. So the digest is taken from tools::sha256sum() where it exists and
# from the coreutils `sha256sum` command where it does not.
#
# Both hosts must agree about content identity (I8), so this is decided ONCE at
# source time and the choice is REPORTED by src/preflight.R -- a silent switch
# between two implementations of "same content" is exactly what I8 cannot survive.
# preflight also compares the two against each other on a fixture of awkward byte
# patterns, which is what makes the fallback trustworthy rather than merely present.
.HASH_IMPL <- new.env(parent = emptyenv())

local({
  if ("sha256sum" %in% ls(asNamespace("tools"))) {
    .HASH_IMPL$name <- "tools::sha256sum"
    .HASH_IMPL$fn   <- function(path) unname(tools::sha256sum(path))
    return(invisible(NULL))
  }
  # Ordered by how little parsing they need. All three print the digest first
  # except openssl, which prefixes it with "SHA2-256(<file>)= ".
  for (cand in c("sha256sum", "shasum", "openssl")) {
    exe <- unname(Sys.which(cand))
    if (!nzchar(exe)) next
    args <- switch(cand,
                   sha256sum = character(0),
                   shasum    = c("-a", "256"),
                   openssl   = c("dgst", "-sha256"))
    .HASH_IMPL$name <- paste0(cand, " (external; this R has no tools::sha256sum)")
    .HASH_IMPL$fn <- function(path) {
      # Forward slashes: a mixed "C:\...\x/y" path makes coreutils decide the name
      # needs escaping (see below), and it costs nothing on a POSIX host.
      pth <- normalizePath(path, winslash = "/", mustWork = FALSE)
      # QUOTED (T-45). system2() quotes the command but not its arguments, so a
      # path with a space reached sha256sum as several arguments and the digest
      # came back NA -- a HALT on Bianca for any tracked name with a space. The
      # quote type follows the OS: shQuote() defaults to POSIX single quotes even
      # on Windows. `args` are fixed flags with no spaces.
      qp  <- shQuote(pth, type = if (.Platform$OS.type == "windows") "cmd" else "sh")
      out <- suppressWarnings(system2(exe, c(args, qp), stdout = TRUE, stderr = FALSE))
      st  <- attr(out, "status")
      if (!is.null(st) && st != 0L) return(NA_character_)
      if (!length(out)) return(NA_character_)
      line <- out[1]
      # GNU coreutils ESCAPES a filename containing a backslash or a newline, and
      # marks such a line with a leading backslash. This is NOT a Windows quirk: a
      # tracked path may legally contain a backslash (assert_portable_paths permits
      # printable ASCII), and without this the digest reads as "\<hex>" and is
      # rejected -- failing closed, but for the wrong reason.
      if (substring(line, 1L, 1L) == "\\") line <- substring(line, 2L)
      # "<hex> *<file>" for sha256sum/shasum; "SHA2-256(<file>)= <hex>" for openssl.
      h <- if (grepl("= ", line, fixed = TRUE)) sub("^.*= *", "", line)
           else sub("[ \t].*$", "", line)
      h <- tolower(trimws(h))
      if (!grepl("^[0-9a-f]{64}$", h)) return(NA_character_)
      h
    }
    return(invisible(NULL))
  }
  # No implementation at all. Fail at source time rather than returning NA later:
  # an NA hash written into a baseline row is a silently corrupted identity record.
  stop("no sha256 implementation: this R has no tools::sha256sum (needs R >= 4.5) ",
       "and none of sha256sum, shasum or openssl is on PATH. Content identity ",
       "cannot be computed, so nothing may be exchanged from this host.")
})

# The digest of one file, as 64 lowercase hex characters, or NA if unreadable.
.sha256_file <- function(path) .HASH_IMPL$fn(path)

# `mode` no longer affects identity. It is retained because it still records which
# files are TEXT -- which the name gate, the content scan and the line-ending
# policy all care about -- and because the manifest's column is part of the format.
TEXT_EXT <- c("r", "rmd", "md", "txt", "tsv", "csv", "json", "sh", "yml", "yaml")

# Vectorised. A leading dot is not an extension separator (".Rprofile" has no
# extension); the last dot-segment decides ("notes.hidden.md" -> "md"). "" when
# there is none.
#
# Split out of hash_mode() on 2026-09-09 (T-04) rather than copied into
# name_gate.R: the content gate has to TELL THE OPERATOR which extension it
# declined to read, and a second copy of this parsing is exactly the drift this
# repo pays to avoid elsewhere. One rule, two callers.
hash_ext <- function(path) {
  nm <- sub("^[.]+", "", basename(path))
  tolower(ifelse(grepl(".", nm, fixed = TRUE), sub(".*[.]", "", nm), ""))
}

# NOTE WHAT THIS DOES NOT DO: it never opens the file. "binary" here means "the
# extension is not one of the ten above", which is not the same claim, and a
# caller that reports it to a human as "cannot be read" is asserting something
# this function did not check -- see content_gate()'s sniff (T-04).
hash_mode <- function(path) ifelse(hash_ext(path) %in% TEXT_EXT, "text", "binary")

is_hash <- function(h) !is.na(h) & grepl(.HASH_RE, h)

# Tagged -> bare hex, validating the algorithm. Anything that needs raw hex (a
# bundle_id, a short display form) goes through here, so an untagged or
# foreign-algorithm value cannot be silently truncated into something plausible.
hash_hex <- function(h) {
  bad <- !is_hash(h)
  if (any(bad)) {
    stop("not a ", HASH_ALGO, " hash: ", paste(unique(h[bad]), collapse = ", "),
         ".\n  A baseline or bundle written under a different hash algorithm cannot be",
         "\n  compared with this one. If this is a pre-2026-09-02 (md5) baseline, re-create",
         "\n  it with `Rscript src/sync_check.R write` on the host that owns it, and bring",
         "\n  the new manifest to the other host before exchanging anything.")
  }
  sub("^[^:]+:", "", h)
}

# The SHORT DISPLAY form: 8 bare hex digits, for a message a human reads.
#
# It exists because three call sites independently wrote substr(h, 1L, 8L) on a
# TAGGED hash, which is the seven characters "sha256:" plus ONE hex digit -- the
# same string for every file in a bundle, and useless as the pin a reviewer is
# being asked to check. One of them said "the decision was about different bytes"
# while displaying two identical strings one time in sixteen.
#
# It DEGRADES rather than halting, which is the opposite of hash_hex()'s contract
# and deliberate: this is for prose. Aborting an outbound leg because a value that
# was only ever going to be printed looks wrong would turn a cosmetic problem into
# a refusal. Anything that computes an IDENTITY -- a bundle_id, a payload filename
# -- must go through hash_hex() instead and take the halt.
hash_short <- function(h, n = 8L) {
  ifelse(is_hash(h), substr(sub("^[^:]+:", "", h), 1L, n), "<not a tagged hash>")
}

hash_of_raw <- function(bytes) {
  tf <- tempfile()
  on.exit(unlink(tf), add = TRUE)
  writeBin(bytes, tf)
  h <- .sha256_file(tf)
  if (is.na(h)) stop("hash_of_raw: could not hash a temporary file -- ",
                     "the sha256 implementation (", .HASH_IMPL$name, ") failed")
  paste0(HASH_ALGO, ":", h)
}

# The single definition of "same content". Scalar: one path, one mode.
content_hash <- function(path, mode = hash_mode(path)) {
  if (length(path) != 1L || length(mode) != 1L) {
    stop("content_hash() is scalar: got ", length(path), " path(s), ", length(mode), " mode(s)")
  }
  # Still validated even though it no longer selects a branch: callers pass it, and
  # a typo there means the caller is confused about something.
  if (!(mode %in% c("text", "binary"))) stop("unknown hash mode: '", mode, "'")
  if (dir.exists(path) || !file.exists(path)) stop("content_hash: not a readable file: ", path)
  # tools::sha256sum() returns NA *without warning* for a file it cannot read — an
  # existing but locked or unreadable file (file.exists() only tests F_OK). Left
  # unchecked that NA is written into a baseline row as the literal "NA", i.e. a
  # silently corrupted content-identity record. The external path is made to
  # return NA in the same situations, so this one guard covers both.
  h <- .sha256_file(path)
  if (is.na(h)) {
    stop("content_hash: file exists but could not be read (", .HASH_IMPL$name,
         " gave no digest): ", path)
  }
  paste0(HASH_ALGO, ":", h)
}

# Does a file typed as text contain a CR? With raw-byte identity a CR is a genuine
# content difference, so one that arrives through a line-ending-converting medium
# is a real mismatch rather than the tolerated no-op it used to be. Callers use
# this to fail on the SENDER, where it is fixable.
has_cr <- function(path) {
  n <- file.info(path)$size
  if (is.na(n)) stop("has_cr: file exists but its size is unreadable: ", path)
  if (n == 0) return(FALSE)
  any(readBin(path, what = "raw", n = n) == as.raw(13L))
}

# Host-independent (C-locale) ordering.
#
# Default collation is locale-dependent — this dev box reports Swedish_Sweden.utf8,
# Bianca is a Linux locale — and sort() there disagrees with sort() here (e.g. "a.md"
# vs "A.md"). The manifest's content_hash is computed over rows IN SORTED ORDER, so a
# locale-dependent sort would give byte-identical trees two different baseline hashes
# on the two hosts: invariant I8 fails, and the Plan-2 stale-baseline guard (A0) would
# HALT on every exchange. method = "radix" sorts character data in the C locale.
c_order <- function(x) order(x, method = "radix")
c_sort  <- function(x) sort(x, method = "radix")
