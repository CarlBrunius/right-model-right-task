#!/usr/bin/env Rscript
# =============================================================================
# src/name_gate.R — the spec sec 13 name gate (M1 identifier / M2 small count).
#
# A NAME can disclose even when the file it names is never bundled, because row
# paths appear in manifests, transfer journals and a wharf listing (the I5
# metadata extension). So every bundled AND listed path is gated here, component
# by component, before anything is copied.
#
# A name that fails is never opened or hashed beyond its name.
#
# USAGE
#   source("src/name_gate.R")
#   g <- name_gate(c("doc/report.md", "results/within_DR_V2_n3_lm.png"))
#   g$halt      # TRUE if anything failed
#   g$findings  # data.frame(path, component, rule, token, why)
#   Rscript src/name_gate.R [paths...]     # CLI; no args = scan the tracked tree
#
# THE TWO RULES ARE SEPARATE ON PURPOSE (spec sec 19, amended 2026-08-26). An
# earlier single rule conflated them and could not judge a new filename: one is
# an absolute prohibition, the other is a threshold test, and merging them makes
# both wrong.
# =============================================================================

# --- configuration ------------------------------------------------------------
# small_cell and the M1 shapes are project facts, not code. They come from
# sync.conf and doc/identifiers.tsv so that a second project can use this gate
# without editing it -- editing a shared security rule per project is how one
# project's exception becomes everyone's hole.
#
# hash_util.R is loaded on the same terms, and for a reason that took a day to
# surface (T-35): content_gate() calls hash_mode() to decide whether a file's
# bytes can be scanned at all. Until 2026-09-09 only config.R was brought in, so
# a bare source("src/name_gate.R") gave a working name_gate() and a content_gate()
# that died on its first call. Nothing caught it because every caller happened to
# load hash_util.R first for its own reasons -- and assert_name_gate() below says
# in as many words that "the gate must stay usable alone". Both entry points now
# are. Sourced under its own exists() guard, so the callers that DO load it first
# (postrun.R, pack_transfer.R, sync_check.R, and their tests) load it once, and a
# module whose sourcing has side effects -- hash_util.R picks its digest
# implementation at source time -- is not re-run behind their backs.
if (!exists("read_config") || !exists("hash_mode")) {
  .ng_dir <- NULL
  .ng_cand <- c(dirname(sub("^--file=", "",
                 c(grep("^--file=", commandArgs(FALSE), value = TRUE), "x")[1])), "src", ".")
  for (i in rev(seq_len(sys.nframe()))) {
    of <- tryCatch(get("ofile", envir = sys.frame(i), inherits = FALSE), error = function(e) NULL)
    if (is.character(of) && length(of) == 1L && nzchar(of)) { .ng_cand <- c(dirname(of), .ng_cand); break }
  }
  for (d in .ng_cand)
    if (is.null(.ng_dir) && file.exists(file.path(d, "config.R"))) .ng_dir <- d
  if (is.null(.ng_dir)) stop("name_gate.R needs config.R beside it and cannot find it")
  if (!exists("read_config")) source(file.path(.ng_dir, "config.R"))
  if (!exists("hash_mode"))   source(file.path(.ng_dir, "hash_util.R"))
}
.NG_CFG <- read_config()

# The SAME constant analysis/03_extract_clinical.R:43 applies to dictionary
# CONTENTS (rendering sub-5 category counts as "<5"). One number, now three
# surfaces -- dictionary contents, names, and file contents -- so they cannot
# disagree about what is disclosive.
SMALL_CELL <- .NG_CFG$small_cell

# --- M1: identifier shapes. Unconditional HALT: no threshold, no force. ------
# Read from doc/identifiers.tsv (see that file's header for the contract). Kept
# as a NAMED list rather than one alternation so a finding can say WHICH shape
# matched -- "it looks like an ID" is not actionable when someone has to decide
# whether to rename a file.
#
# THREE STATES, and the difference between the first two is the whole point:
#   absent          M1 is UNCONFIGURED. M1 cannot fire. Callers must check
#                   name_gate_configured() -- postrun refuses to run, the packer
#                   warns, because inbound is not a disclosure.
#   present, empty  a deliberate "this project has no ID shapes". On the record.
#   present, rows   those shapes, and only those.
IDENTIFIERS_FILE <- .NG_CFG$identifiers

.read_identifiers <- function(path = IDENTIFIERS_FILE) {
  if (!file.exists(path)) return(NULL)              # NULL means UNCONFIGURED
  n <- file.info(path)$size
  if (is.na(n) || n == 0L) return(list())
  ln <- sub("\r$", "", strsplit(rawToChar(readBin(path, "raw", n)), "\n", fixed = TRUE)[[1]])
  ln <- ln[nzchar(trimws(ln)) & !startsWith(trimws(ln), "#")]
  if (!length(ln)) return(list())
  cols <- strsplit(ln[1], "\t", fixed = TRUE)[[1]]
  if (!identical(cols[1:2], c("name", "pattern")))
    stop(path, ": expected columns name<TAB>pattern[<TAB>note], got: ",
         paste(cols, collapse = ", "))
  if (length(ln) == 1L) return(list())
  out <- list()
  for (i in 2:length(ln)) {
    f <- strsplit(ln[i], "\t", fixed = TRUE)[[1]]
    if (length(f) < 2L || !nzchar(trimws(f[1])) || !nzchar(trimws(f[2])))
      stop(path, ": row ", i, " needs a name and a pattern")
    # A pattern that does not compile would otherwise fail later, one path at a
    # time, inside a gate whose job is to be trusted.
    ok <- tryCatch({ grepl(f[2], "probe", perl = TRUE); TRUE }, error = function(e) FALSE)
    if (!ok) stop(path, ": row ", i, " ('", trimws(f[1]), "') is not a valid PCRE: ", f[2])
    out[[trimws(f[1])]] <- f[2]
  }
  out
}

.M1_RAW   <- .read_identifiers()
M1_SHAPES <- if (is.null(.M1_RAW)) list() else .M1_RAW

# Callers that can disclose MUST check this. It is a function rather than a flag
# so it reads as a question at the call site.
name_gate_configured <- function() !is.null(.M1_RAW)
name_gate_config_note <- function() {
  if (is.null(.M1_RAW))
    paste0(IDENTIFIERS_FILE, " is absent: M1 is UNCONFIGURED, so no identifier shape can ",
           "ever fire. Create it (see its header) before anything leaves this host.")
  else if (!length(.M1_RAW))
    paste0(IDENTIFIERS_FILE, " is present but empty: this project declares it has no ",
           "identifier shapes. M2 and the content scan still apply.")
  else paste0(length(.M1_RAW), " identifier shape(s) from ", IDENTIFIERS_FILE)
}

# --- M2: count-in-name, below the small-cell threshold. ----------------------
# Matches only COUNT-SHAPED tokens, never every digit. An incidental number is
# not a disclosure -- under the naive "any number < 5" reading, 10 of this
# project's own files HALT, including every 01_/02_/03_ script, which makes the
# gate unusable and therefore ignored.
#
# Lookarounds are non-alphanumeric classes, NOT \b: "_" is a word character, so
# \b fails to find the boundary inside "_n3" and the token is missed entirely.
# That was a real defect caught in test (spec sec 18).
M2_MARKED  <- "(^|[^A-Za-z0-9])n[=_]?([0-9]{1,3})([^0-9]|$)"
M2_TRAILING <- "(^|[^A-Za-z0-9])([0-9]{1,3})[-_ ]?(case|subject|sample|control|patient)s?([^A-Za-z]|$)"

# --- exemptions ---------------------------------------------------------------
# EMPTY, deliberately, and the machinery is kept so an exemption can be added by
# PATH if one is ever ruled -- never by shape, because the next file of the same
# shape has not been ruled on.
#
# A CATEGORY ERROR WORTH RECORDING, from the project this tool grew out of. A file
# whose NAME was clean but whose CONTENTS carried subject ids was very nearly
# exempted here. It would have been an inert comment claiming a protection that
# does not exist: this gate reads names, and no name gate can see inside a file.
#
# Content is a different gate's job. An exact-path exception for content belongs
# in the overrides file, carrying the hash of the bytes that were reviewed --
# because the ruling was about specific CONTENT, and if the producing script
# regenerates the file the pin stops matching and it is re-reviewed rather than
# silently inheriting a ruling made about other bytes.
NAME_GATE_EXEMPT <- character(0)

# The CONTENT gate's exemptions are a different list, and unlike the one above it
# is deliberately NOT empty. See D22 (2026-09-08).
#
# These three files are where this project's policy lives, and their contents are
# a description of what the content scan looks for -- so they match it by
# construction:
#
#   identifiers.tsv            the M1 shapes themselves, and any worked example
#                              a maintainer writes into a comment
#   allowlist.tsv              rules written ABOUT classes of disclosive file
#   sensitivity_overrides.tsv  a reviewed row recording that a count of 2 in some
#                              file is a false positive -- and that row contains
#                              the string the rule matches
#
# The last one is why this is definitional and not a convenience. Scan it and the
# file that records reviewed exceptions is itself withheld, for carrying the
# string it exempts; the only thing that could release it is another row in the
# file being held. There is no configuration of the gate in which that
# terminates, so an exemption is not a softening of the rule here -- it is the
# rule being coherent.
#
# By CONFIGURED PATH, not by basename, and the distinction is load-bearing:
# scenario/iris/reference/identifiers.tsv is the tutorial's answer key and must
# still be judged like any other file. Same rule .githooks/pre-commit settled on,
# for the same reason (HANDOVER item 5a).
CONTENT_GATE_EXEMPT <- c(.NG_CFG$identifiers, .NG_CFG$allowlist, .NG_CFG$overrides)

.mg_row <- function(path, component, rule, token, why)
  data.frame(path = path, component = component, rule = rule, token = token,
             why = why, stringsAsFactors = FALSE)

.mg_empty <- function() .mg_row(character(0), character(0), character(0),
                                character(0), character(0))

# The per-match frame content_gate() returns as `matches`: one row per match that
# produced a finding, carrying the line of the match. CONSOLE-ONLY (T-38) -- a
# line number is a pointer to the disclosure, exactly as the token is, so it must
# never enter a bundle or a journal (I5). stringsAsFactors = FALSE explicit: on
# the R 3.6.0 floor the default is TRUE and rule/token would come back as factors.
.mm_row <- function(rule, token, line)
  data.frame(rule = rule, token = token, line = line, stringsAsFactors = FALSE)

.mm_empty <- function() .mm_row(character(0), character(0), integer(0))

# Check ONE path component against both rules. Returns 0+ finding rows.
.gate_component <- function(path, comp) {
  out <- .mg_empty()

  for (nm in names(M1_SHAPES)) {
    m <- regmatches(comp, regexpr(M1_SHAPES[[nm]], comp, perl = TRUE))
    if (length(m) && nzchar(m[1])) {
      out <- rbind(out, .mg_row(path, comp, paste0("M1:", nm), trimws(m[1]),
                                "identifier shape in a name - unconditional HALT"))
    }
  }

  # M2 needs the captured NUMBER, not just a match, so gregexpr + capture groups.
  for (pat in c(M2_MARKED, M2_TRAILING)) {
    g <- gregexpr(pat, comp, perl = TRUE)[[1]]
    if (g[1] == -1L) next
    starts <- attr(g, "capture.start"); lens <- attr(g, "capture.length")
    for (i in seq_len(nrow(starts))) {
      # the numeric capture group is the one that parses as a number
      nums <- substring(comp, starts[i, ], starts[i, ] + lens[i, ] - 1L)
      nums <- suppressWarnings(as.integer(nums))
      k <- which(!is.na(nums))
      if (!length(k)) next
      v <- nums[k[1]]
      if (v < SMALL_CELL) {
        out <- rbind(out, .mg_row(path, comp, "M2:small_count", as.character(v),
                                  sprintf("count of %d in a name, below small_cell = %d",
                                          v, SMALL_CELL)))
      }
    }
  }
  out
}

#' Gate a vector of paths.
#'
#' Every component of every path is checked, because a directory name discloses
#' exactly as well as a file name does.
# --- the same two rules, applied to what is INSIDE a file --------------------
#
# The name gate reads names. Nothing in the protocol read contents, which meant a
# subject id or a sub-5 cell count sitting inside an otherwise innocuously-named
# file left the secure environment the moment something allowlisted the name. That
# is not hypothetical. In the project this tool grew out of, a spreadsheet export
# carried a SHEET NAME stating a sub-threshold subgroup -- a clean path, an
# allowlisted extension, and a disclosure in a place nobody had thought to look.
# It was found by a hand review, not by any tool, which is why this gate exists.
#
# Measured before being added, because a content gate that flags everything gets
# switched off: on that project's real outputs it flagged 2 files out of 17, and
# both were true positives. Measure yours the same way before trusting it.
#
# LIMITS, STATED RATHER THAN IMPLIED
#   * binary files cannot be scanned at all -- a figure is the obvious case, and
#     it is why the outbound allowlist's "[.]png$" rule admits on extension alone.
#   * a file above CONTENT_SCAN_MAX bytes is not scanned; it reports `scanned =
#     FALSE` so a caller can refuse rather than assume.
#   * a regex over text catches SHAPES. It does not catch a subject id that does
#     not look like one, or a small cell expressed in prose.
CONTENT_SCAN_MAX <- .NG_CFG$content_scan_max

# How much of a file with an unlisted extension to look at before deciding it is
# really binary (T-04). 8 KiB is git's heuristic and one short read on Lustre. A
# file whose first 8 KiB hold no NUL and whose remainder does is called text and
# still not scanned -- the label is wrong, the behaviour is not, and reading whole
# binaries to write one console line is not worth it.
.NG_SNIFF_BYTES <- 8192L

# Does this probe look like text a regex could have read? NUL alone is git's
# heuristic and it is not enough here: the suite's own 4-byte PNG stub (0x89 P N
# G) holds no NUL, and calling that "text" would be the same false claim in the
# other direction. So: no NUL, AND the bytes decode as UTF-8.
#
# `truncated` matters. An 8 KiB window through a longer file can end mid-character,
# and a legitimately UTF-8 file would then fail validUTF8() and be called binary --
# a false "binary" on every text file over 8 KiB whose window happens to split a
# character. Trimming a trailing run of high bytes removes any partial sequence;
# four is enough because no UTF-8 character is longer.
#
# It errs toward "binary", which is the safe direction: that label sends the
# operator to LOOK at the file, where "text, unread" invites adding an extension
# to a list. Base R only -- validUTF8() has been there since 3.3.0.
.ng_looks_text <- function(probe, truncated) {
  if (!length(probe)) return(TRUE)
  if (any(probe == as.raw(0L))) return(FALSE)
  if (truncated) {
    k <- length(probe); drop <- 0L
    while (k > 0L && drop < 4L && as.integer(probe[k]) >= 128L) { k <- k - 1L; drop <- drop + 1L }
    probe <- if (k > 0L) probe[seq_len(k)] else raw(0)
    if (!length(probe)) return(FALSE)
  }
  isTRUE(validUTF8(rawToChar(probe)))
}

# Match offsets to 1-based line numbers, by counting the LFs before each.
# Vectorized over ALL the offsets one scan produces, at once.
#
# ONE UNIT FOR BOTH. `lf` must be the "\n" positions of the SAME string, in the
# SAME unit as the match offsets `o`; mixing characters with bytes is wrong from
# the first multi-byte character on, with no error. Since T-44 content_gate()
# marks its string "bytes", so every gregexpr() there -- the LF one included --
# returns byte offsets. (Before T-44 both were character offsets; what mattered
# then and now is that they agree, which test_name_gate.R's T-44 block pins.)
#
# SENTINEL-FREE. gregexpr() returns the single value -1 when it finds nothing,
# so a file with no line breaks at all (a cat() with no trailing "\n" is the
# common case) must have its sentinel removed BEFORE this counts, or every match
# in such a file is named one line late. The filter lives at the computation
# site, and this helper assumes lf holds only real positions.
#
# NEWLINE-BOUNDARY CORRECTION. The M1 shapes anchor with (^|[^A-Za-z0-9]), so
# the MATCH START of an identifier at the beginning of a line is the newline
# that ends the previous line; without the adjustment every start-of-line
# identifier is named one line early -- the common case, not an edge. A match
# start sits on a newline if and only if its offset is one of lf's positions,
# so the test is membership in lf, with no per-match look at the characters.
# M2's offsets are numeric-capture starts and never sit on a boundary, so the
# correction is a no-op for them.
#
# findInterval(o - 1, lf) + 1 is the count of LFs strictly before o. The
# vectorized form is what keeps this O(matches log lines) instead of O(file
# size per match): the per-offset alternative (nchar, substring and sum for
# every hit) walks the whole string once per match, which is fatal on a
# multi-byte file with thousands of hits.
.ng_lines_of <- function(lf, o) {
  ln <- findInterval(o - 1L, lf) + 1L
  on_lf <- match(o, lf, nomatch = 0L) > 0L
  ln[on_lf] <- ln[on_lf] + 1L
  ln
}

# THE SCOPE IS UNIFORM, AND A NARROWING WAS TRIED AND REVERSED. See D24.
#
# Between 2026-09-08 and 2026-09-09 M2 did not read the contents of the tool's
# own files. Two independent reviews and six verification runs took the premise
# apart, and the decisive fact is structural rather than a matter of taste:
# gate 4 is only ever called on files AHEAD of the baseline, so the exemption
# could only fire on a tool file CREATED OR EDITED ON THE SECURE HOST -- exactly
# the population for which "it arrived inbound, so it is not a data artefact" is
# false by construction. An unchanged tool file is never scanned because it is
# never in the bundle at all.
#
# Two holes were also reproduced: a data table written into a real tool filename
# travelled with M2 off, and planting a marker file could make the gate resolve
# the "tool directory" to the operator's own source tree. And the ONS Secure
# Research Service says, in terms, that code comments "must not be disclosive in
# any way - for example, result returns 5" -- which is precisely the class M2
# catches in a comment.
#
# `rules_applied` survives the reversal, and is not decoration: it states which
# families read the bytes on every surface an operator or the receiving host
# reads. test_name_gate.R asserts it is always both families, so re-introducing
# a narrowing without saying so in the report fails a test.
content_gate <- function(path, exempt = CONTENT_GATE_EXEMPT) {
  # The exemption is checked HERE rather than by the caller, so that a second
  # caller cannot quietly get a different policy by forgetting it -- the same
  # reasoning postrun.R's `cleared()` helper is built on. `exempt` is reported
  # separately from `scanned` because "nobody read this by rule" and "nobody
  # could read this" send an operator to different places.
  # `rules_applied` is on EVERY branch, including the four that never open the
  # file, and it names the rule families that actually read the bytes. It exists
  # so that D24's narrowing cannot be silent: the packer prints it, so a reviewer
  # sees "scanned for M1 only" rather than a bare "scanned and nothing matched"
  # that is true of a full scan and of a narrowed one alike. That distinction is
  # the T-03 defect class -- a report claiming a check it had not done.
  #
  # character(0) on the unread branches, never NULL: NULL is what a misspelled
  # field name returns, so an absent family and a typo would look the same.
  #
  # `matches` follows the same rule on EVERY branch: an empty frame, never an
  # absent field. It carries the per-match line numbers for the console ONLY
  # (T-38) -- a line number is a pointer to the disclosure, so it never enters
  # a bundle or a journal (I5). The console is the one caller that reads it.
  none <- character(0)
  mrow <- .mm_empty()
  if (path %in% exempt)
    return(list(halt = FALSE, scanned = FALSE, exempt = TRUE, reason = "exempt",
                why = "a policy file: it describes what this scan looks for (D22)",
                rules_applied = none, findings = .mg_empty(), matches = mrow))
  if (!file.exists(path) || dir.exists(path))
    return(list(halt = FALSE, scanned = FALSE, exempt = FALSE, reason = "unreadable",
                why = "not a readable file",
                rules_applied = none, findings = .mg_empty(), matches = mrow))
  # T-04. hash_mode() answers from the EXTENSION and never opens the file, so
  # "not text" bundles two situations that want different words and different
  # remedies: a PNG a text scan genuinely cannot read, and a .svg, .py, .qmd or
  # .html it could read in full and simply is not configured to. The old label
  # said "contents cannot be scanned" of both, which is false of the second and
  # is the T-03 defect class inverted -- a report describing a check it did not
  # do. One look at the bytes separates them: a NUL in the first 8 KiB is the
  # standard heuristic and costs one short read.
  #
  # T-37 (D28, 2026-11-26): a file the sniff calls TEXT is no longer only
  # labelled -- it falls through and is SCANNED, whatever its extension. So the
  # sniff now decides what is read, not just what the operator is told, and
  # `unlisted-ext` is gone as a reason. TEXT_EXT is untouched: it still sets the
  # manifest `mode` (hash_mode()), and growing it would re-send every existing
  # .svg/.py and HALT the packer on any with CR bytes (D28). The sniff sees only
  # 8 KiB; whatever lies past it is made safe to read by T-44 below.
  if (hash_mode(path) != "text") {
    sz    <- file.info(path)$size
    probe <- if (is.na(sz) || sz == 0) raw(0) else
             readBin(path, "raw", min(.NG_SNIFF_BYTES, sz))
    if (!.ng_looks_text(probe, !is.na(sz) && sz > .NG_SNIFF_BYTES))
      return(list(halt = FALSE, scanned = FALSE, exempt = FALSE, reason = "binary",
                  why = "binary bytes -- a text scan has nothing here it could read",
                  rules_applied = none, findings = .mg_empty(), matches = mrow))
  }
  n <- file.info(path)$size
  if (is.na(n) || n > CONTENT_SCAN_MAX)
    return(list(halt = FALSE, scanned = FALSE, exempt = FALSE, reason = "too-large",
                why = paste0("larger than CONTENT_SCAN_MAX (", CONTENT_SCAN_MAX,
                             " bytes) -- the scan would read this file and declined on size"),
                rules_applied = none, findings = .mg_empty(), matches = mrow))
  # T-44. The file is read as BYTES, never as text in the session's encoding.
  # Until 2026-11-25 rawToChar() gave a string in that encoding, and under a
  # UTF-8 locale (R 4.6.1) one latin-1 byte -- a Windows-1252 CSV from Excel --
  # made it invalid: every gregexpr() below matched nothing with only a warning,
  # and the file came back "scanned, 0 findings". Marking it "bytes" makes every
  # regex and substring() below work byte-wise, so no byte value can blind them.
  # NULs are DELETED first, because rawToChar() refuses an embedded NUL with an R
  # error rather than a HALT. Deleted, not turned into spaces: UTF-16 text (Excel's
  # "Unicode Text", PowerShell 5.1's Out-File) has a NUL after every ASCII
  # character, and only deletion gives back `n=3` from `n\0=\03\0` -- a space
  # reads it as `n = 3`, which M2 does not match, and the file would pass clean.
  # The price: a lone NUL between two tokens no longer separates them. Measured on
  # R 4.6.1 and 3.6.0: \b and \w in an M1 shape are ASCII on both in this mode
  # (3.6.0 had treated a UTF-8 letter as a word character).
  bytes <- readBin(path, "raw", n)
  txt <- rawToChar(bytes[bytes != as.raw(0L)])
  Encoding(txt) <- "bytes"
  # Once per scanned file, not per match: the LF offsets in the SAME byte unit
  # as the gregexpr() calls below, sentinel-free (see .ng_lines_of).
  lf <- gregexpr("\n", txt, fixed = TRUE)[[1]]
  lf <- lf[lf > 0L]
  out <- .mg_empty()
  for (nm in names(M1_SHAPES)) {
    g <- gregexpr(M1_SHAPES[[nm]], txt, perl = TRUE)[[1]]
    if (g[1] == -1L) next
    out <- rbind(out, .mg_row(path, "<contents>", paste0("content:M1:", nm),
                              sprintf("x%d", length(g)),
                              "identifier shape in the file's CONTENTS"))
    mrow <- rbind(mrow, .mm_row(rep(paste0("content:M1:", nm), length(g)),
                                rep(sprintf("x%d", length(g)), length(g)),
                                .ng_lines_of(lf, g)))
  }
  for (pat in c(M2_MARKED, M2_TRAILING)) {
    g <- gregexpr(pat, txt, perl = TRUE)[[1]]
    if (g[1] == -1L) next
    st <- attr(g, "capture.start"); le <- attr(g, "capture.length")
    for (i in seq_len(nrow(st))) {
      # the numeric capture group is the one that is all digits. Tested in bytes
      # BEFORE converting: the leading group can capture one non-ASCII byte, and
      # as.integer() on that is an R error, not an NA (T-44).
      s <- substring(txt, st[i, ], st[i, ] + le[i, ] - 1L)
      v <- rep(NA_integer_, length(s))
      d <- grepl("^[0-9]+$", s, useBytes = TRUE)
      v[d] <- as.integer(s[d])
      k <- which(!is.na(v))
      if (length(k) && v[k[1]] < SMALL_CELL) {
        out <- rbind(out, .mg_row(path, "<contents>", "content:M2:small_count",
                                  as.character(v[k[1]]),
                                  sprintf("count of %d in the CONTENTS, below small_cell = %d",
                                          v[k[1]], SMALL_CELL)))
        mrow <- rbind(mrow, .mm_row("content:M2:small_count", as.character(v[k[1]]),
                                    .ng_lines_of(lf, st[i, k[1]])))
      }
    }
  }
  out <- unique(out)
  list(halt = nrow(out) > 0L, scanned = TRUE, exempt = FALSE, reason = "scanned",
       why = "scanned",
       rules_applied = c("M1", "M2"), findings = out, matches = mrow)
}

name_gate <- function(paths, exempt = NAME_GATE_EXEMPT) {
  paths <- as.character(paths)
  f <- .mg_empty()
  for (p in paths) {
    if (p %in% exempt) next
    comps <- strsplit(p, "/", fixed = TRUE)[[1]]
    comps <- comps[nzchar(comps)]
    for (cp in comps) f <- rbind(f, .gate_component(p, cp))
  }
  f <- unique(f)
  list(halt = nrow(f) > 0L, findings = f,
       checked = length(paths), exempted = sum(paths %in% exempt))
}

#' Halt if any path fails. Used by the packer and by postrun before copying.
assert_name_gate <- function(paths, what = "bundle", exempt = NAME_GATE_EXEMPT) {
  g <- name_gate(paths, exempt = exempt)
  if (!g$halt) return(invisible(g))
  msg <- paste(sprintf("  %-52s %-16s %s", g$findings$path, g$findings$rule,
                       g$findings$why), collapse = "\n")
  # overrides.R is deliberately not a dependency of the gate -- the gate must stay
  # usable alone, and it sources only config.R and hash_util.R -- the two it needs
  # to answer at all, neither a policy file. When the caller HAS loaded it
  # (the packer and postrun both do) the operator gets the row to paste rather than
  # a schema to go and look up.
  sugg <- if (exists("suggest_override_block"))
    paste0("\n\n", suggest_override_block(g$findings$path, g$findings$rule)) else ""
  stop("name gate (spec sec 13) HALT on ", nrow(g$findings), " finding(s) in the ",
       what, ":\n", msg,
       "\nA name discloses through manifests, journals and a wharf listing even when",
       "\nthe file is not bundled. Rename the file, or route it out of the tracked tree.",
       "\nM2 passes at a count of ", SMALL_CELL, " or more. An M1 shape is released ",
       "only by a reviewed, hash-pinned row in doc/sensitivity_overrides.tsv -- never ",
       "by a flag, and never by shape.", sugg,
       call. = FALSE)
}

# --- CLI ---------------------------------------------------------------------
if (sys.nframe() == 0L) {
  a <- commandArgs(trailingOnly = TRUE)
  if (!length(a)) {
    stopifnot(dir.exists("analysis"), dir.exists("src"))
    a <- character(0)
    for (d in c("analysis", "src", "doc", "results"))
      if (dir.exists(d)) a <- c(a, list.files(d, recursive = TRUE, full.names = TRUE))
  }
  g <- name_gate(a)
  cat("name gate: ", g$checked, " path(s) checked, ", g$exempted, " exempt, ",
      nrow(g$findings), " finding(s)\n", sep = "")
  if (g$halt) {
    for (i in seq_len(nrow(g$findings)))
      cat(sprintf("  %-50s %-16s %s\n", g$findings$path[i], g$findings$rule[i],
                  g$findings$why[i]))
    cat("\nFAIL\n"); quit(save = "no", status = 1L)
  }
  cat("OK - no name discloses an identifier or a sub-", SMALL_CELL, " count\n", sep = "")
}
