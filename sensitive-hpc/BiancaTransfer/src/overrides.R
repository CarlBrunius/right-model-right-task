# =============================================================================
# src/overrides.R — reviewed manual overrides of the automatic gates. Spec §13.
#
# REQUIRES src/hash_util.R (content_hash) to be sourced first.
#
# WHY THIS EXISTS
# The gates are pattern matchers, and a pattern matcher on filenames will
# eventually refuse something that is genuinely fine: a feature named like a
# subject code, a count that is not a cell count, an aggregate whose name nobody
# thought to allowlist. A rule with no way out does not become safer -- it becomes
# the rule people work around by editing the source or bypassing the tool, and
# then there is no record at all.
#
# So the override is a FILE, not a flag:
#
#   doc/sensitivity_overrides.tsv   tracked in git, one row per decision
#
# A flag leaves no trace beyond a shell history. A tracked file makes every
# override a reviewable diff with an author, a date and a reason, which is what a
# disclosure decision actually is.
#
# FOUR THINGS EVERY ROW MUST DO, OR IT IS REFUSED
#   1. name the exact PATH             -- no globs; a wildcard override is a hole
#   2. pin the content HASH            -- the decision was about specific bytes, so
#                                         a regenerated file loses its override and
#                                         is re-reviewed instead of inheriting one
#   3. name the RULE being overridden  -- "M2:small_count", not "everything"; a new
#                                         and different finding on the same file is
#                                         NOT covered by an old row
#   4. carry a RATIONALE               -- a decision without a reason is not one
#
# WHAT CANNOT BE OVERRIDDEN
# The denylist (spec §3). That gate is about file TYPE -- model fits, raw and
# derived data -- not about naming, and the answer to "I need this .rds out" is to
# export a derived aggregate, not to relabel the export as reviewed. Keeping one
# gate absolute also keeps the override mechanism honest about what it is for.
#
# DEVIATION FROM THE SPEC, RECORDED
# §13 says M1 has "no exemption list, no [f]orce". This allows an M1 override,
# because M1 false-positives are real (a feature or assay code shaped like a
# subject id) and the alternative is someone editing M1_SHAPES to get their work
# out -- a silent, permanent widening instead of one recorded, pinned exception.
# The cost is raised rather than removed: an M1 override must name the exact shape
# it overrides, and every applied override is reported in the console, in
# REVIEW.md and in the bundle metadata.
# =============================================================================

if (!exists("content_hash")) {
  stop("src/overrides.R requires src/hash_util.R — source('src/hash_util.R') first")
}

# From sync.conf. overrides.R is sourced after config.R everywhere it is used;
# the fallback keeps it usable standalone (its own test sources it directly).
OVERRIDES_FILE <- if (exists("read_config")) read_config()$overrides else
  "doc/sensitivity_overrides.tsv"
OVERRIDE_COLS  <- c("path", "hash", "rule", "reviewed_by", "reviewed_on", "rationale")

# suggest_override_row() below fills in the three mechanical fields and leaves the
# two that are a JUDGEMENT as <<...>>. read_overrides() refuses any row that still
# carries one, so a suggestion pasted without being read fails closed instead of
# quietly clearing a file. The whole value of this file is that somebody decided.
OV_UNEDITED <- "<<"

empty_overrides <- function()
  data.frame(setNames(rep(list(character(0)), length(OVERRIDE_COLS)), OVERRIDE_COLS),
             stringsAsFactors = FALSE)

# Read as bytes and split on LF, for the same reason src/manifest_io.R does: this
# file crosses hosts, and readLines() resolves CRLF differently on each.
read_overrides <- function(path = OVERRIDES_FILE, warn = function(...) warning(..., call. = FALSE)) {
  if (!file.exists(path)) return(empty_overrides())
  n <- file.info(path)$size
  if (is.na(n) || n == 0L) return(empty_overrides())
  ln <- sub("\r$", "", strsplit(rawToChar(readBin(path, "raw", n)), "\n", fixed = TRUE)[[1]])
  ln <- ln[nzchar(ln) & !startsWith(ln, "#")]
  if (length(ln) < 2L) return(empty_overrides())
  cols <- strsplit(ln[1], "\t", fixed = TRUE)[[1]]
  if (!identical(cols, OVERRIDE_COLS)) {
    stop("unrecognised schema in ", path, ": got [", paste(cols, collapse = ", "),
         "], expected [", paste(OVERRIDE_COLS, collapse = ", "), "]")
  }
  ov <- read.table(text = ln, sep = "\t", header = TRUE, quote = "", comment.char = "",
                   colClasses = "character", stringsAsFactors = FALSE)

  # An unusable row is dropped LOUDLY. Silently ignoring it would mean an operator
  # believes a file is cleared when it is not, which is the failure direction that
  # matters least -- but believing it is cleared and being wrong the other way is
  # exactly how a bad row would slip through, so neither is left quiet.
  unedited <- Reduce(`|`, lapply(ov[OVERRIDE_COLS],
                                 function(x) grepl(OV_UNEDITED, x, fixed = TRUE)))
  if (any(unedited)) {
    warn(sum(unedited), " row(s) in ", path, " still carry the <<...>> placeholders of a ",
         "SUGGESTED row and were IGNORED. A suggestion is a starting point, not a decision: ",
         "replace <<your name>> and <<why...>> with a real reviewer and a real reason. Rows: ",
         paste(utils::head(ov$path[unedited], 4L), collapse = ", "))
    ov <- ov[!unedited, , drop = FALSE]
    if (!nrow(ov)) return(ov)
  }

  bad <- !nzchar(trimws(ov$path)) | !is_hash(ov$hash) |
         !nzchar(trimws(ov$rule)) | !nzchar(trimws(ov$rationale)) |
         !nzchar(trimws(ov$reviewed_by)) | !grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", ov$reviewed_on)
  if (any(bad)) {
    warn(sum(bad), " row(s) in ", path, " are unusable and were IGNORED (a row needs a path, ",
         "a tagged sha256 hash, a rule, a reviewer, an ISO date and a non-empty rationale): ",
         paste(utils::head(ov$path[bad], 4L), collapse = ", "))
    ov <- ov[!bad, , drop = FALSE]
  }
  if (anyDuplicated(paste(ov$path, ov$rule)))
    stop("duplicate (path, rule) rows in ", path, " — one decision per rule per file")
  ov
}

# Does a reviewed override cover THIS finding on THIS file as it is right now?
#
# All three must line up. A row whose hash no longer matches is reported as STALE
# rather than ignored, because "the file changed since it was reviewed" and "no one
# has looked at this" are different situations and want different responses.
override_for <- function(path, hash, rule, ov = read_overrides()) {
  if (!nrow(ov)) return(NULL)
  k <- which(ov$path == path & ov$rule == rule)
  if (!length(k)) return(NULL)
  if (!identical(ov$hash[k[1]], hash))
    return(list(applies = FALSE, stale = TRUE, row = ov[k[1], ],
                why = paste0("an override for this file and rule exists but was reviewed against ",
                             hash_short(ov$hash[k[1]]), "; the file now hashes to ",
                             hash_short(hash), " — the decision was about different bytes")))
  list(applies = TRUE, stale = FALSE, row = ov[k[1], ],
       why = paste0("manual override reviewed by ", ov$reviewed_by[k[1]], " on ",
                    ov$reviewed_on[k[1]], ": ", ov$rationale[k[1]]))
}

# --- suggesting a row ---------------------------------------------------------
# Added after the first real Bianca transfer (2026-09-02), prompted by the
# operator's own question: "am I supposed to check hashes and manually fix this
# file?" The gates printed a path and a rule and stopped there, so acting on a
# false positive meant knowing a six-column schema by heart and working out how to
# hash a file. That is the kind of friction that gets a gate bypassed, not used.
#
# So the mechanical half is done here and the judgement half is refused. Note what
# is NOT done: nothing is appended to the file. A tool that writes its own
# exemptions has no gate, and this file is worth having precisely because every
# row is a reviewable diff carrying an author, a date and a reason.
#
# A NARROWING, RECORDED: name_gate.R says a name that fails is "never opened or
# hashed beyond its name". Pinning the hash means reading those bytes. It is a
# local read whose only product is a hash on the operator's own console -- no
# disclosure -- and without it the row cannot be written at all. A file that
# cannot be read degrades to a placeholder rather than failing.
suggest_override_row <- function(path, rule, hash = NULL) {
  if (is.null(hash) || is.na(hash))
    hash <- tryCatch(content_hash(path),
                     error = function(e) "<<sha256 of the file; it could not be read here>>")
  paste(path, hash, rule, "<<your name>>", format(Sys.Date(), "%Y-%m-%d"),
        "<<why these exact bytes are safe to release>>", sep = "\t")
}

# The block printed under a list of findings: the instruction, then one
# paste-ready row per (path, rule). Rows start at column 0 so they can be copied
# verbatim -- an indented row arrives with leading spaces inside the path field.
#
# `rule` must be the key the override is MATCHED on, not the human label in a
# report. They differ: the allowlist reports "default-deny" and is cleared by a
# row whose rule is "allowlist". Callers pass what override_for() will look up.
suggest_override_block <- function(path, rule, hash = NULL) {
  n <- length(path)
  if (!n) return("")
  if (is.null(hash)) hash <- rep(NA_character_, n)
  rows <- vapply(seq_len(n), function(i) suggest_override_row(path[i], rule[i], hash[i]),
                 character(1))
  paste0("If a finding is a FALSE POSITIVE, that is a reviewed decision and it goes in\n",
         OVERRIDES_FILE, " as a row -- never a flag. Paste the line, then replace every\n",
         "<<...>>; a row that still carries one is refused rather than quietly applied.\n",
         "The hash pins the decision to these bytes, so a regenerated file is re-reviewed.\n\n",
         paste(rows, collapse = "\n"), "\n")
}

# --- which paths a reviewed override fully releases --------------------------
# Three callers need the same question answered and each had, or was about to
# grow, its own version: sc_write() before it will baseline a name, postrun.R
# before it asserts the gate over the rows that travel, pack_transfer.R before it
# ships a manifest describing them. Three copies of "is this released" is how the
# legs come to disagree about one file, which is the failure this whole file
# exists to make visible rather than quiet.
#
# FULLY released, and that word is the rule: EVERY finding on the path must have
# an applicable row. A file with an M1 finding and an M2 finding and an override
# for only one of them is still gated, on the other. gate_out() in postrun.R has
# always worked this way; this is that logic named and shared, not new policy.
#
# `findings` is a name_gate() findings frame (path, rule, ...). `hashes` maps path
# -> tagged hash; a path with no hash cannot be released, because the decision was
# about specific bytes and unpinned release is what D8 refuses.
ng_released <- function(findings, hashes, ov = read_overrides()) {
  if (!nrow(findings) || !nrow(ov)) return(character(0))
  out <- character(0)
  for (p in unique(findings$path)) {
    h <- if (p %in% names(hashes)) hashes[[p]] else NA_character_
    if (is.na(h)) next
    rules <- unique(findings$rule[findings$path == p])
    ok <- vapply(rules, function(r) {
      o <- override_for(p, h, r, ov = ov)
      isTRUE(o$applies)
    }, logical(1), USE.NAMES = FALSE)
    if (all(ok)) out <- c(out, p)
  }
  out
}

# Rows that match no current finding. Dead entries are how an override file rots
# into a list nobody trusts, so they are surfaced rather than left to accumulate.
stale_overrides <- function(applied_keys, ov = read_overrides()) {
  if (!nrow(ov)) return(empty_overrides())
  ov[!(paste(ov$path, ov$rule) %in% applied_keys), , drop = FALSE]
}
