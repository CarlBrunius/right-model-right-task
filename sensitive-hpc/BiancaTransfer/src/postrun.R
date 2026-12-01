#!/usr/bin/env Rscript
# =============================================================================
# src/postrun.R — the OUTBOUND bundler (review-back: Bianca -> local). Spec §10, §13.
#
# Runs ON BIANCA. Diffs the tracked tree against the agreed baseline, applies the
# default-deny sensitivity gate, and emits ONE review bundle under
# wharf/from_bianca/<bundle_id>/ for local to STAGE — never to place.
#
# USAGE (from the PROJECT ROOT on Bianca):
#   Rscript src/postrun.R              # DRY RUN: classify and report, write nothing
#   Rscript src/postrun.R --pack       # write the bundle
#
# WHAT THE GATES ARE, AND WHAT THEY ARE NOT (read this before trusting them)
# They match FILENAMES AND RAW BYTES against configured identifier shapes and small
# counts. They cannot read the point labels in a ggplot PDF, decode base64,
# decompress an archive, canonicalise a PDF text layer, OCR an image, or notice that
# a table of quasi-identifiers -- clinic, month, rare diagnosis, age -- singles out
# one person when no single column is an identifier. They cannot notice that a
# reported SD and SE give away n = 2. None of that needs a bad actor; it is what
# "label the outliers so I can debug them" looks like on the way out.
#
# So a file that travels has been SCREENED, NOT CLEARED. The human who reads
# REVIEW.md is the release decision. This tool makes that decision better informed
# and stops the obvious cases. It is not the boundary. See doc/THREAT_MODEL.md.
#
# THIS IS THE LEG WHERE DISCLOSURE IS POSSIBLE, AND IT IS THE ONLY ONE.
# The inbound leg carries code INTO a secure environment, which is not a
# disclosure. This leg carries content OUT. Everything here is therefore
# default-deny: a file leaves only if a rule ADMITS it, never because no rule
# forbade it. "Everything in results/ minus a denylist" is the design this
# deliberately is not -- a denylist can only refuse the sensitive things someone
# already thought of.
#
# THREE GATES, IN ORDER, AND A FILE MUST CLEAR ALL THREE
#   1. denylist (§3)      — model fits and raw/derived data, by extension.
#   2. name gate (§13)    — M1 identifier shapes, M2 sub-threshold counts. Applied
#                           to every path that is WRITTEN DOWN, not just bundled:
#                           a name leaks through a listing even when the file does
#                           not travel (I5 extension). A path that fails M1 is not
#                           even NAMED in the bundle -- see .redact_withheld().
#   3. allowlist (§13)    — results/ only, and default-deny: a pattern rule with a
#                           stated rationale, or a reviewed exact-path exception
#                           pinned to a known-good hash.
#   4. content scan       — THE WHOLE TRACKED TREE since D22 (2026-09-08); it was
#                           results/ only until then. M1/M2 applied to what is
#                           INSIDE the file, not just its name. Added 2026-09-01
#                           after a hand review found a sub-5 cell count inside a
#                           file whose path is clean and which an allowlist rule
#                           would have released. Binary files cannot be scanned,
#                           which is stated in the report rather than assumed
#                           away. The three policy files are exempt -- see
#                           CONTENT_GATE_EXEMPT in name_gate.R.
#
# analysis/ src/ doc/ are code and documentation, not data, so they face gates 1,
# 2 and 4 but not 3. A Bianca-side edit to them is unusual (local authors those) and
# is reported prominently rather than quietly bundled.
#
# THE BASELINE IS NOT ADVANCED HERE (§6/I11). Nothing has been agreed until local
# has actually received and reviewed this bundle.
# =============================================================================

# Where do my siblings live? Resolve it rather than assuming "src/": this tool is
# meant to drop into projects that do not necessarily call that directory src/,
# and hardcoding it is the same class of assumption the config file exists to
# remove. Order: the dir of the script Rscript was given, then this file's own dir
# when source()d, then the conventional locations.
.tool_dir <- function(marker = "hash_util.R") {
  cand <- character(0)
  fa <- grep("^--file=", commandArgs(FALSE), value = TRUE)
  if (length(fa)) cand <- c(cand, dirname(sub("^--file=", "", fa[1])))
  for (i in rev(seq_len(sys.nframe()))) {
    of <- tryCatch(get("ofile", envir = sys.frame(i), inherits = FALSE),
                   error = function(e) NULL)
    if (is.character(of) && length(of) == 1L && nzchar(of)) { cand <- c(cand, dirname(of)); break }
  }
  cand <- c(cand, "src", ".")
  for (d in cand) if (file.exists(file.path(d, marker))) return(d)
  stop("cannot locate the transfer tooling (looked for ", marker, " in: ",
       paste(unique(cand), collapse = ", "), ")")
}
.TOOL <- .tool_dir()
source(file.path(.TOOL, "sync_check.R"))   # hash_util + manifest_io + tracked-set rules
source(file.path(.TOOL, "bundle_util.R"))
source(file.path(.TOOL, "name_gate.R"))
source(file.path(.TOOL, "overrides.R"))    # reviewed manual exceptions to the gates below
CFG <- read_config()        # src/config.R, brought in by name_gate.R

# Root check AFTER the config is loaded: the tracked layout is configurable,
# so "is this a project root" is a question only sync.conf can answer.
.miss <- CFG$push_dirs[!vapply(CFG$push_dirs, dir.exists, logical(1))]
if (length(.miss))
  stop("not at the project root: missing ", paste(.miss, collapse = ", "),
       " (cwd = ", getwd(), "). Configured push dirs: ",
       paste(CFG$push_dirs, collapse = " "), " -- from ", CFG$.source)

args <- commandArgs(trailingOnly = TRUE)
bad  <- setdiff(args, c("--pack"))
if (length(bad)) stop("unknown argument(s): ", paste(bad, collapse = " "))
PACK <- "--pack" %in% args

WHARF_OUT <- file.path(CFG$wharf_bianca, "from_bianca")

halt <- function(...) {
  cat("\nHALT: ", ..., "\n", "Nothing was packed.\n", sep = "")
  if (!interactive()) quit(save = "no", status = 1L)
  stop("postrun halted", call. = FALSE)
}

# postrun is the BIANCA-side tool, and the discriminator is the same one sc_write
# uses: ownership of the sensitive tree. Not a hostname (brittle) and not a marker
# file (it would be copied by the very bulk transfer it is meant to distinguish) --
# results_sensitive/ is precisely the thing that never leaves Bianca, so "holds the
# sensitive tree" tracks the real role and cannot travel by accident.
#
# A "from_bianca" bundle built on local would assert that content had passed the
# outbound gate on the secure host when it never went near it. The DRY RUN is
# allowed anywhere, because reading the classification is how you learn the tool
# and how the hackathon demo shows the gate without needing Bianca.
# sensitive_dir is a LIST, so ANY of its trees holding something makes this the
# outbound host. sens_trees_holding() comes from sync_check.R, which is the one
# place that decides what "holds the sensitive tree" means.
.is_outbound_host <- function() length(sens_trees_holding()) > 0L

# =============================================================================
# The outbound allowlist (spec sec 13). THE PROJECT OWNS THIS TABLE, NOT THE TOOL.
#
# It used to be a hardcoded data.frame right here, carrying one study's ten
# patterns and their rationales. That was wrong in the same way a hardcoded
# identifiers.tsv would be, and worse in direction: an identifier list that is
# wrong fails CLOSED, an allowlist that is wrong lets something out. It also made
# the tool unshareable -- the rationales described one project's files, one of
# them a sub-5 subgroup, so the policy could not travel to another project or into
# a public repository without disclosing the study it came from.
#
# So it lives in `allowlist` (default doc/allowlist.tsv), beside identifiers.tsv
# and sensitivity_overrides.tsv, which is where every other project-specific fact
# already lives.
#
# ABSENT OR EMPTY MEANS NOTHING IS ADMITTED. Under gate_mode = allowlist that
# holds every results/ file, which is the correct posture for a tool that has been
# told no policy: default-deny is not a degraded mode, it is the design. A new
# project runs gate_mode = review until it knows what it emits.
#
# There is no longer a separate "pinned exception" mechanism. It duplicated what
# doc/sensitivity_overrides.tsv already does -- gate_out() consults
# override_for(path, hash, "allowlist") for exactly this case -- and the overrides
# file does it better: a reviewer, a date, loud validation of malformed rows, and
# stale-row reporting when the bytes change. One way to record a disclosure
# decision is worth more than two, particularly when the weaker one had no author.
# =============================================================================
ALLOWLIST_FILE <- if (exists("CFG")) CFG$allowlist else "doc/allowlist.tsv"
ALLOW_COLS     <- c("pattern", "rationale", "reviewed_by", "reviewed_on")

.empty_allow <- function()
  data.frame(setNames(rep(list(character(0)), length(ALLOW_COLS)), ALLOW_COLS),
             stringsAsFactors = FALSE)

# Read as bytes and split on LF, for the same reason manifest_io.R does: this file
# crosses hosts and readLines() resolves CRLF differently on each.
.read_allowlist <- function(path = ALLOWLIST_FILE) {
  if (!file.exists(path)) return(.empty_allow())
  n <- file.info(path)$size
  if (is.na(n) || n == 0L) return(.empty_allow())
  ln <- sub("\r$", "", strsplit(rawToChar(readBin(path, "raw", n)), "\n", fixed = TRUE)[[1]])
  ln <- ln[nzchar(ln) & !startsWith(ln, "#")]
  if (length(ln) < 2L) return(.empty_allow())
  cols <- strsplit(ln[1], "\t", fixed = TRUE)[[1]]
  if (!identical(cols, ALLOW_COLS))
    stop("unrecognised schema in ", path, ": got [", paste(cols, collapse = ", "),
         "], expected [", paste(ALLOW_COLS, collapse = ", "), "]", call. = FALSE)
  al <- read.table(text = ln, sep = "\t", header = TRUE, quote = "", comment.char = "",
                   colClasses = "character", stringsAsFactors = FALSE)

  # A rule that cannot be read is DROPPED, loudly. Silently keeping a half-formed
  # row would be the failure that matters here: this table decides what LEAVES.
  bad <- !nzchar(trimws(al$pattern)) | !nzchar(trimws(al$rationale)) |
         !nzchar(trimws(al$reviewed_by)) |
         !grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", al$reviewed_on)
  # An unparseable regex is worse than a missing one: grepl() would abort the whole
  # outbound run partway through classification.
  for (i in seq_len(nrow(al))) {
    if (bad[i]) next
    if (inherits(try(grepl(al$pattern[i], "probe"), silent = TRUE), "try-error")) bad[i] <- TRUE
  }
  if (any(bad)) {
    warning(sum(bad), " row(s) in ", path, " are unusable and were IGNORED (a row needs a ",
            "valid regex, a rationale, a reviewer and an ISO date): ",
            paste(utils::head(al$pattern[bad], 4L), collapse = ", "), call. = FALSE)
    al <- al[!bad, , drop = FALSE]
  }
  al
}

OUT_ALLOW <- .read_allowlist()

# absent / empty / rules, for the default-deny message (task 93). "Empty or
# absent" used to be one branch covering two operator errors: a mistyped
# `allowlist` path in sync.conf read the same as a deliberately empty file.
ALLOWLIST_STATE <- (if (!file.exists(ALLOWLIST_FILE)) "absent"
                    else if (!nrow(OUT_ALLOW)) "empty"
                    else "rules")

.allow_hit <- function(path, hash) {
  m <- which(vapply(OUT_ALLOW$pattern, function(re) grepl(re, path), logical(1)))
  if (length(m))
    return(list(ok = TRUE, rule = OUT_ALLOW$pattern[m[1]],
                why = paste0(OUT_ALLOW$rationale[m[1]], " (reviewed by ",
                             OUT_ALLOW$reviewed_by[m[1]], " on ", OUT_ALLOW$reviewed_on[m[1]], ")")))
  # An exact-path exception is a row in doc/sensitivity_overrides.tsv with
  # rule = "allowlist". gate_out() consults it right after this returns, which is
  # why there is no second mechanism here.
  list(ok = FALSE, rule = NA_character_,
       why = if (identical(ALLOWLIST_STATE, "absent"))
         paste0("the allowlist (", ALLOWLIST_FILE, ") is absent -- the file does not ",
                "exist -- so nothing is admitted. A missing file is usually a ",
                "misconfiguration, not an empty allowlist -- check the `allowlist` ",
                "path in sync.conf, or create the file with rules, or run gate_mode = ",
                "review until this project knows what it emits.")
       else if (identical(ALLOWLIST_STATE, "empty"))
         paste0("the allowlist (", ALLOWLIST_FILE, ") is empty -- it holds no rules -- ",
                "so nothing is admitted. That is default-deny working, not a fault -- ",
                "write rules, or run gate_mode = review until this project knows what ",
                "it emits.")
       else paste0("no allowlist rule admits it (default-deny): review it, then add a ",
                   "rule to the allowlist for its CLASS, or an exact-path row with ",
                   "rule = 'allowlist' to the overrides file for these exact bytes"))
}

# --- classify ----------------------------------------------------------------

classify_out <- function(manifest = MANIFEST) {
  if (!file.exists(manifest))
    halt("no baseline at ", manifest, " -- there is nothing to diff against.")
  base <- read_manifest(manifest)
  cur  <- snapshot_rows()

  i       <- match(cur$path, base$rows$path)
  new     <- cur[is.na(i), , drop = FALSE]
  both    <- which(!is.na(i))
  differs <- base$rows$hash[i[both]] != cur$hash[both] |
             base$rows$mode[i[both]] != cur$mode[both]
  differs[is.na(differs)] <- TRUE
  changed <- cur[both[differs], , drop = FALSE]
  gone    <- base$rows[!(base$rows$path %in% cur$path), , drop = FALSE]

  ahead <- rbind(new, changed)
  ahead <- ahead[c_order(ahead$path), , drop = FALSE]
  reason <- ifelse(ahead$path %in% new$path, "NEW", "CHANGED")
  reason <- paste0(ifelse(.subtree_of(ahead$path) == "results", "RESULT-", "CODE-"), reason)

  list(base = base, cur = cur, ahead = ahead, reason = reason,
       gone = gone[c_order(gone$path), , drop = FALSE])
}

# --- the sensitivity gate -----------------------------------------------------

# The ways a file's contents go unread, in the order they are reported, and
# the sentence each one earns (T-04, 2026-09-09). One list, consumed by BOTH the
# console section and the REVIEW.md section, because those two had drifted into
# saying slightly different things about the same files and a reviewer reading the
# bundle should be told what the operator was told.
#
# The distinction is not cosmetic. Until this existed the tool said "binary --
# contents cannot be scanned" of a .svg, which is a claim about a file nobody
# opened: an SVG is text, it holds a coordinate pair per point and whatever label
# was written on it, and the scan could have read every byte. Three situations,
# three remedies -- look at it; put the extension on the list; raise the cap or
# split the file -- and one word for all three sent every one of them to the
# first remedy.
#
# T-37 (D28, 2026-11-26) removed the middle one: a file whose bytes sniff as text
# is now SCANNED whatever its extension, so `unlisted-ext` no longer occurs and its
# group is gone. A reason this list does not cover still prints, under "not read,
# reason not classified" in the console section below.
.UNREAD_GROUPS <- list(
  list(key  = "binary",
       head = "binary -- nothing a text scan could read:",
       note = "open these and look; no rule here can speak for a picture."),
  list(key  = "too-large",
       head = "over the size cap, so the scan declined:",
       # Since T-04 (D29) such a file travels only when a reviewed content:unread
       # row released it. Raising content_scan_max is NOT offered: R and bash
       # disagree on values >= 2^31 (D25), and that is not fixed.
       note = "released by a reviewed content:unread row; nothing here read its contents."))
# The override key that releases a file held because nothing read it (T-04, D29).
UNREAD_RULE <- "content:unread"

# Returns one verdict per row. A withheld file is never opened beyond the hash it
# already has, and a file withheld for its NAME is not named in anything that
# travels.

gate_out <- function(ahead, reason, ov = read_overrides(), cfg = CFG) {
  n <- nrow(ahead)
  verdict <- character(n); rule <- character(n); why <- character(n)
  # The override key(s) this row would need, comma-separated, recorded WHERE the
  # decision is made. It cannot be reconstructed from `rule` afterwards: `rule` is
  # a human label for a report ("default-deny", or several content rules joined
  # for reading), while override_for() matches one exact key ("allowlist",
  # "content:M2:small_count"). Empty means not overridable -- the denylist.
  needs <- character(n)
  # WHICH rule families read this row's bytes, recorded for every row. D24 makes
  # non-silence a CONDITION of its narrowing, and a report that only says
  # "scanned" cannot distinguish a full scan from a narrowed one. This reaches
  # three surfaces: the dry-run table (where the operator decides), REVIEW.md,
  # and CONTENTS.tsv (which the receiving host parses). Before 2026-09-09 it
  # reached only REVIEW.md, and not at all on the overridden branch.
  scanned_for <- character(n)
  overridden <- rep(FALSE, n); unscannable <- rep(FALSE, n); used <- character(0)
  # WHY the bytes went unread, alongside WHETHER they did (T-04). One boolean
  # cannot carry it: "cannot be read", "not a type this scan reads" and "over the
  # size cap" send the operator to three different remedies, and the console said
  # "binary" of all three. Named scan_reason, not reason -- the frame already has
  # a `reason` column and it means something else entirely.
  scan_reason <- rep(NA_character_, n)

  # One helper so every gate consults the override file the same way, and so a
  # gate that forgets to is visible as a missing call rather than as a subtly
  # different policy.
  cleared <- function(p, h, r) {
    o <- override_for(p, h, r, ov = ov)
    if (is.null(o)) return(NULL)
    used <<- c(used, paste(p, r))
    o
  }

  for (k in seq_len(n)) {
    p <- ahead$path[k]; h <- ahead$hash[k]

    # The denylist is deliberately NOT overridable -- see src/overrides.R.
    if (.denylisted(p)) {
      verdict[k] <- "WITHHELD"; rule[k] <- "denylist"
      why[k] <- "denylisted extension (spec sec 3) -- a model fit or data artefact must not leave"
      next
    }

    ng <- name_gate(p)
    if (isTRUE(ng$halt)) {
      # Every finding on the path must be cleared, not just the first: a file with
      # an M1 hit and an M2 hit that carries an override for only one of them is
      # still withheld on the other.
      fr <- unique(ng$findings$rule)
      os <- lapply(fr, function(r) cleared(p, h, r))
      if (all(vapply(os, function(o) isTRUE(o$applies), logical(1)))) {
        overridden[k] <- TRUE
        why[k] <- paste(vapply(os, function(o) o$why, character(1)), collapse = "; ")
      } else {
        stale <- vapply(os, function(o) isTRUE(o$stale), logical(1))
        verdict[k] <- "WITHHELD-UNNAMEABLE"; rule[k] <- "name gate"
        needs[k] <- paste(fr, collapse = ",")
        why[k] <- if (any(stale))
          paste(vapply(os[stale], function(o) o$why, character(1)), collapse = "; ")
        else paste0("the PATH ITSELF fails the sec 13 name gate (",
                    paste(fr, collapse = ", "),
                    ") -- it is withheld, and deliberately not named in the bundle")
        next
      }
    }

    # Gate 4, BEFORE the allowlist is allowed to admit anything: an allowlist rule
    # matches a name, and the whole point of this scan is that a clean name says
    # nothing about the contents.
    #
    # D22 (2026-09-08) WIDENED IT TO CODE AND DOCS. Until then this loop returned
    # early here for anything outside results/, so the scan never ran on it: an
    # identifier in the body of a doc/ note left the host labelled "not results/",
    # which is true and says nothing whatever about what is inside the file. The
    # early return is now SPLIT -- it still skips gate 3, which code and docs
    # remain outside, and no longer skips this.
    #
    # The three policy files are exempt, definitionally. content_gate() applies
    # that itself and reports it as cg$exempt, so this loop cannot hold a
    # different opinion about it than the gate does; the reasoning is at
    # CONTENT_GATE_EXEMPT in name_gate.R.
    cg <- content_gate(p)
    exempt_content <- isTRUE(cg$exempt)
    scanned_for[k] <- paste(cg$rules_applied, collapse = "+")
    # Computed ONCE, before any verdict branches, so that no branch can forget
    # it. The overridden branch did forget it until 2026-09-09: a tool file
    # cleared by a reviewed row reported the override and said nothing about the
    # narrowed scan, which is the exact silence D24 forbids.
    scan_note <- if (exempt_content) paste0("exempt from the content scan -- ", cg$why)
      else if (isTRUE(cg$scanned))
        paste0("CONTENTS scanned for ", paste(cg$rules_applied, collapse = " and "),
               if (length(cg$rules_applied) < 2L) " only" else "")
      else paste0("CONTENTS were NOT read (", cg$why, ")")
    if (isTRUE(cg$halt)) {
      cfr <- unique(cg$findings$rule)
      cos <- lapply(cfr, function(r) cleared(p, h, r))
      if (all(vapply(cos, function(o) isTRUE(o$applies), logical(1)))) {
        overridden[k] <- TRUE
        why[k] <- paste(c(why[k][nzchar(why[k])],
                          vapply(cos, function(o) o$why, character(1))), collapse = "; ")
      } else {
        cstale <- vapply(cos, function(o) isTRUE(o$stale), logical(1))
        verdict[k] <- "WITHHELD"; rule[k] <- paste(cfr, collapse = ", ")
        needs[k] <- paste(cfr, collapse = ",")
        # The RULE travels; the TOKEN does not. cg$findings$token is the matched
        # value itself -- for M2 that IS the sub-5 count, and for M1 it is derived
        # from the identifier. Naming it in the explanation of why the file was
        # held would disclose exactly what the hold prevented (I5). The operator
        # sees the full finding on the Bianca console (below); the bundle sees the
        # rule name and a count of hits.
        why[k] <- if (any(cstale))
          paste(vapply(cos[cstale], function(o) o$why, character(1)), collapse = "; ")
        else paste0("the file's CONTENTS match ", paste(cfr, collapse = ", "),
                    " (", nrow(cg$findings), " hit(s); the matched values are deliberately not ",
                    "quoted here -- they are the disclosure) -- its name is clean, which is ",
                    "exactly why the name gate did not catch it")
        # Full detail, Bianca-console only. This never enters a bundle. The line
        # number beside each token is a pointer to the disclosure, exactly as the
        # token is -- so it stays on this one surface and never reaches the
        # travelling `why` above it (I5). (T-38: manual audits need the line, not
        # just the value.)
        seg <- character(nrow(cg$findings))
        for (i in seq_len(nrow(cg$findings))) {
          ln <- sort(unique(cg$matches$line[cg$matches$rule == cg$findings$rule[i] &
                                            cg$matches$token == cg$findings$token[i]]))
          seg[i] <- paste0(cg$findings$rule[i], "=", cg$findings$token[i],
                           if (length(ln) == 1L) paste0(" (line ", ln, ")")
                           else if (length(ln) > 1L)
                             paste0(" (lines ", paste(ln, collapse = ", "), ")")
                           else "")
        }
        cat("   [console only] ", p, ": ", paste(seg, collapse = ", "), "\n", sep = "")
        next
      }
    }
    # `scanned` says whether anything read the bytes. An exempt policy file was
    # not read either, but it is NOT unscannable: that word means "could not be
    # read", and it sends the operator off to look at a figure. The exemption is
    # reported in this row's `why` instead, next to the decision it belongs to.
    unscannable[k] <- !exempt_content && !isTRUE(cg$scanned)
    scan_reason[k] <- if (is.null(cg$reason)) NA_character_ else cg$reason

    # T-04, option C + E (D29, operator 2026-11-26). An unread file is HELD where
    # no other decision covers it: (C) text over the size cap, which has the shape
    # of a data table that nothing read; (E) anything unread outside results/,
    # which no allowlist rule ever looks at. An unread binary IN results/ is not
    # held: it reaches the allowlist below, whose class rule is the review, and
    # holding it too is option B, rejected as a rubber stamp per regeneration.
    # The verdict is plain WITHHELD -- no fourth verdict, so the bundle's three
    # verdict-equality selections still cover every file (see the GUARD in
    # test_postrun.R). Released only by an exact-path, hash-pinned override row.
    too_large <- identical(cg$reason, "too-large")
    outside   <- .subtree_of(p) != "results"
    if (unscannable[k] && (too_large || outside)) {
      o <- cleared(p, h, UNREAD_RULE)
      if (isTRUE(o$applies)) {
        overridden[k] <- TRUE
        why[k] <- paste(c(why[k][nzchar(why[k])], o$why), collapse = "; ")
      } else {
        verdict[k] <- "WITHHELD"; rule[k] <- UNREAD_RULE; needs[k] <- UNREAD_RULE
        why[k] <- if (isTRUE(o$stale)) o$why
          else paste0("its CONTENTS were NOT read (", cg$why, "), and ",
                      if (too_large) "a text file this size has the shape of a data table"
                      else "outside results/ no allowlist rule judges it",
                      " -- open it and look, then release it with an exact-path row, ",
                      "rule = '", UNREAD_RULE, "', in the overrides file (T-04, D29)")
        next
      }
    }

    # Gate 3 is results/-only, and D22 did not change that. An allowlist curated
    # for a project's OUTPUTS says nothing about its code, and default-denying the
    # code would withhold the whole tree on the first exchange.
    if (.subtree_of(p) != "results") {
      verdict[k] <- "INCLUDE"
      rule[k] <- if (overridden[k]) "name gate OVERRIDDEN" else "code/doc"
      # Three distinct states, said apart. "Scanned and nothing matched", "not
      # read at all" and "exempt by policy" used to arrive as one sentence that
      # mentioned only the allowlist -- a report claiming a check it had not done,
      # which is the defect T-03 was opened for.
      if (overridden[k] && nzchar(scan_note))
        why[k] <- paste0(why[k], "; ", scan_note)
      if (!overridden[k])
        why[k] <- if (exempt_content)
          paste0("not results/, and exempt from the content scan -- ", cg$why)
        else if (isTRUE(cg$scanned))
          # WHICH rule families read the bytes, not merely that something did.
          # The scope is uniform again (D24 was reversed), so this reads "scanned
          # for M1 and M2" on every file. It is still worth saying rather than
          # "scanned and nothing matched": a report that names the checks it ran
          # is the only thing that makes a future narrowing visible instead of
          # silent, and a narrowing is exactly what was tried and reversed here.
          paste0("not results/ -- code and documentation are not subject to the outbound ",
                 "allowlist; its CONTENTS were scanned for ",
                 paste(cg$rules_applied, collapse = " and "),
                 if (length(cg$rules_applied) < 2L) " only" else "",
                 " and nothing matched")
        else
          paste0("not results/ -- code and documentation are not subject to the outbound ",
                 "allowlist. Its CONTENTS were NOT read (", cg$why, ")")
      next
    }

    # gate_mode = review: the detectors above are the whole gate. Anything they
    # did not flag travels, and is labelled so that "checked and cleared" and
    # "nothing objected" stay distinguishable in the report. A new project cannot
    # curate an allowlist it has not produced the outputs for yet, and one shipped
    # empty gets widened to ".*" the first time it blocks real work.
    if (identical(cfg$gate_mode, "review")) {
      verdict[k] <- "INCLUDE"
      rule[k] <- if (overridden[k]) "not flagged + OVERRIDDEN" else "not flagged"
      if (!overridden[k])
        why[k] <- "gate_mode=review: no detector flagged it. NOT the same as reviewed."
      next
    }

    a <- .allow_hit(p, h)
    if (isTRUE(a$ok)) {
      verdict[k] <- "INCLUDE"
      rule[k] <- if (overridden[k]) paste(a$rule, "+ OVERRIDDEN") else a$rule
      why[k]  <- if (overridden[k]) paste0(a$why, "; ", why[k]) else a$why
      next
    }
    o <- cleared(p, h, "allowlist")
    if (isTRUE(o$applies)) {
      verdict[k] <- "INCLUDE"; overridden[k] <- TRUE
      rule[k] <- "allowlist OVERRIDDEN"
      why[k]  <- if (nzchar(why[k])) paste0(why[k], "; ", o$why) else o$why
    } else {
      verdict[k] <- "WITHHELD"
      needs[k] <- "allowlist"
      rule[k] <- if (is.na(a$rule)) "default-deny" else a$rule
      why[k]  <- if (isTRUE(o$stale)) o$why else a$why
    }
  }
  structure(data.frame(path = ahead$path, hash = ahead$hash, mode = ahead$mode,
                       reason = reason, verdict = verdict, rule = rule, why = why,
                       scanned_for = scanned_for,
                       needs = needs, overridden = overridden, unscannable = unscannable,
                       scan_reason = scan_reason,
                       stringsAsFactors = FALSE),
            used_overrides = used)
}

# A path that fails M1 must not be written into a file that leaves Bianca -- that
# is the whole point of gating names (I5 extension). It still has to be COUNTED,
# or the bundle would silently under-report what was held back. The names go to
# the Bianca console, which does not travel.
.redact_withheld <- function(g) {
  keep <- g$verdict == "WITHHELD"
  list(named = g[keep, , drop = FALSE], n_unnameable = sum(g$verdict == "WITHHELD-UNNAMEABLE"))
}

# --- pack ---------------------------------------------------------------------

postrun <- function(manifest = MANIFEST, pack = PACK, cfg = CFG) {
  # M1 unconfigured means no identifier shape can fire, on the ONE leg where that
  # matters. Refusing is the only honest response: a gate that cannot fire and
  # says nothing is worse than no gate, because the report reads clean.
  if (!name_gate_configured())
    halt(name_gate_config_note(),
         " This is the outbound leg, so it is fatal here even though the packer only warns.")

  if (isTRUE(pack) && !.is_outbound_host())
    halt("refusing to pack a review bundle on this host: ", sens_state(),
         ", so this is not the host that owns the sensitive tree. A 'from_bianca' bundle ",
         "built anywhere else claims content passed the outbound gate on Bianca when it ",
         "never went near it. Run the dry run here to inspect the classification; run ",
         "--pack on Bianca.")

  cl   <- classify_out(manifest)
  base <- cl$base
  # READ ONCE. Three callees below take `ov = read_overrides()` as a DEFAULT
  # argument -- gate_out(), stale_overrides() and ng_released() -- so leaving them
  # to their defaults parsed the file three times and, more visibly, repeated
  # read_overrides()'s warnings once per call. One unedited <<...>> row announced
  # itself two or three times over, and a participant told they have one bad row
  # and shown two warnings reasonably concludes they have two.
  ov   <- read_overrides()
  g    <- gate_out(cl$ahead, cl$reason, ov = ov)

  # WHICH FILES TRAVELLED BECAUSE A REVIEWED ROW SAID SO. Computed once, because
  # three places report it -- the console, BUNDLE_META's n_overridden, and
  # REVIEW.md -- and all three previously selected on the `overridden` FLAG alone.
  #
  # That flag means "some gate on this path was cleared by an override", and
  # gate_out() raises it as soon as an EARLIER gate is cleared. A file whose NAME
  # was released and whose CONTENTS were then caught by a rule nobody overrode is
  # therefore overridden AND withheld -- so it was announced under "these travel"
  # and, four lines later, under "these stay on Bianca". REVIEW.md, which TRAVELS,
  # carried the same contradiction to the reviewer.
  #
  # An override is keyed on (path, rule): clearing one gate does not clear a file.
  # Note this is deliberately NOT the same set as the name-gate exemption below,
  # which must stay keyed on the flag alone -- a withheld file's PATH is still
  # written into WITHHELD.tsv, so a name an override released has to be exempt
  # there or the override would block the entire leg instead of releasing one file.
  travelled_by_override <- g$overridden & g$verdict == "INCLUDE"

  cat("Baseline epoch ", base$epoch, "  ", base$content_hash, "\n", sep = "")
  cat("gate_mode = ", cfg$gate_mode,
      if (identical(cfg$gate_mode, "review"))
        "   (detectors only; anything unflagged travels)"
      else "   (detectors AND default-deny allowlist)", "\n", sep = "")
  cat("name gate: ", name_gate_config_note(), "\n", sep = "")
  cat("Review-back scope: the whole tracked tree\n", sep = "")
  if (!.is_outbound_host())
    cat("NOTE: not the sensitive-tree host, so this is inspection only -- --pack is refused here.\n")
  cat("\n")

  # D27: nothing to review is no longer the end of the leg. Bianca's baseline still
  # has to reach local -- after a push it is ahead of local's -- so the build below
  # runs with no files and the bundle carries the baseline alone. Only the report
  # is skipped: with nothing ahead it would call every override row stale.
  baseline_only <- !nrow(g) && !nrow(cl$gone)
  if (baseline_only) {
    cat("Nothing to review -- the tracked tree matches the baseline.\n")
    cat("If you expected changes here, check whether `sync_check.R write` was run first:\n",
        "that advances the baseline, and postrun diffs against it. Run postrun BEFORE write.\n", sep = "")
  }

  inc <- g[g$verdict == "INCLUDE", , drop = FALSE]
  wh  <- .redact_withheld(g)
  unread <- inc$path[inc$unscannable]

  # --- report -----------------------------------------------------------------
  if (!baseline_only) {
    cat("AHEAD OF BASELINE (", nrow(g), " file(s))\n", sep = "")
    for (k in seq_len(nrow(g)))
      cat(sprintf("   %-20s %-14s %s\n", g$verdict[k], g$reason[k], g$path[k]))
    if (nrow(cl$gone)) {
      cat("\nGONE ON BIANCA (", nrow(cl$gone), ") -- reported only; local deletes nothing automatically\n", sep = "")
      for (p in cl$gone$path) cat("   ", p, "\n", sep = "")
    }
    ovr <- g[travelled_by_override, , drop = FALSE]
    if (nrow(ovr)) {
      cat("\nMANUAL OVERRIDE -- these travel because a reviewed row in ",
          OVERRIDES_FILE, " says so,\nnot because a gate cleared them:\n", sep = "")
      for (k in seq_len(nrow(ovr)))
        cat("   ", ovr$path[k], "\n      ", ovr$why[k], "\n", sep = "")
    }
    st <- stale_overrides(attr(g, "used_overrides"), ov = ov)
    if (nrow(st)) {
      cat("\nSTALE OVERRIDE ROW(S) in ", OVERRIDES_FILE,
          " -- they matched nothing in this run:\n", sep = "")
      for (k in seq_len(nrow(st))) cat("   ", st$path[k], "  [", st$rule[k], "]\n", sep = "")
      cat("   Remove them, or find out why the finding they were written for is gone.\n")
    }
    if (nrow(wh$named)) {
      cat("\nWITHHELD -- these stay on Bianca:\n")
      for (k in seq_len(nrow(wh$named)))
        cat("   ", wh$named$path[k], "\n      ", wh$named$why[k], "\n", sep = "")
    }
    if (length(unread)) {
      cat("\nCONTENTS NOT READ (", length(unread), "):\n", sep = "")
      # Grouped by WHY, because the three groups have three different remedies and
      # the old single list said "binary" of all of them (T-04). Order is fixed and
      # the labels are printed only for groups that occur, so a project with one
      # kind of unread file sees one heading rather than an empty taxonomy.
      for (grp in .UNREAD_GROUPS) {
        ps <- inc$path[inc$unscannable & !is.na(inc$scan_reason) & inc$scan_reason == grp$key]
        if (!length(ps)) next
        cat("   ", grp$head, "\n", sep = "")
        for (p in ps) cat("      ", p, "\n", sep = "")
        cat("      ", grp$note, "\n", sep = "")
      }
      # A reason the vocabulary does not cover must not vanish into silence: it is
      # printed with whatever word content_gate() used. Invariant 4 in miniature.
      other <- inc$path[inc$unscannable &
                        (is.na(inc$scan_reason) |
                         !inc$scan_reason %in% vapply(.UNREAD_GROUPS, function(g) g$key, ""))]
      if (length(other)) {
        cat("   not read, reason not classified:\n", sep = "")
        for (p in other) cat("      ", p, "\n", sep = "")
      }
      cat("   Nothing read what is INSIDE any of these, and since D22 that can include code\n",
          "   and docs, which the allowlist never judged at all. A figure can carry one point\n",
          "   per subject with nothing in its name to say so. Look at these before sending the\n",
          "   bundle on; they are the files the automatic gates cannot speak for.\n", sep = "")
    }
    if (wh$n_unnameable)
      cat("\n", wh$n_unnameable, " file(s) withheld because their PATHS fail the sec 13 name gate.\n",
          "Their names are printed here on Bianca and deliberately nowhere else:\n", sep = "")
    for (p in g$path[g$verdict == "WITHHELD-UNNAMEABLE"]) cat("   ", p, "\n", sep = "")

    # A file held back with no visible way forward is how an operator learns to work
    # around the gate instead of with it. Both withheld classes get the row that
    # would clear them; the denylist has an empty `needs` and so appears in neither.
    bl <- g[nzchar(g$needs) & startsWith(g$verdict, "WITHHELD"), , drop = FALSE]
    if (nrow(bl)) {
      ks <- strsplit(bl$needs, ",", fixed = TRUE)
      cat("\n", suggest_override_block(rep(bl$path, lengths(ks)),
                                       unlist(ks, use.names = FALSE),
                                       rep(bl$hash, lengths(ks))), sep = "")
    }

    cat("\n  include ", nrow(inc), "   withheld ", nrow(wh$named),
        "   withheld-unnameable ", wh$n_unnameable, "   gone ", nrow(cl$gone), "\n", sep = "")
    if (!nrow(inc)) cat("\nNothing clears the gate, so no file goes home.\n")
  }  # end report

  if (!nrow(inc))
    cat("\nBASELINE-ONLY: no file goes home, but Bianca's baseline (epoch ", base$epoch, ") does.\n",
        "--pack builds a bundle that carries only the baseline, so the workstation can install\n",
        "it with stage_review.R --apply and push again without carrying it by hand (D27).\n", sep = "")

  # --- build --------------------------------------------------------------------
  flat  <- flat_names(inc$path, inc$hash, halt = halt)
  # `scanned_for` travels so the narrowing is recoverable on the far side. Two
  # things make adding a column safe, and both were checked rather than assumed:
  # stage_review.R tests this schema with %in% (a SUBSET test, so extra columns
  # pass), and no test pins the column set. It DOES change every bundle_id, since
  # bundle_id_of() hashes these lines -- acceptable, because a bundle id is
  # per-exchange and nothing persists one across tool versions.
  index <- data.frame(flat_name = flat, src_path = inc$path, hash = inc$hash,
                      mode = inc$mode, reason = inc$reason, rule = inc$rule,
                      scanned_for = inc$scanned_for,
                      stringsAsFactors = FALSE)
  idx_lines <- c(paste(names(index), collapse = "\t"),
                 apply(index, 1L, paste, collapse = "\t"))
  # D27: with no files every index is the same header, so every baseline-only
  # bundle would share one id, and local would refuse the second ever made as
  # "already applied". What such a bundle carries is the baseline and the
  # withheld/gone lists, so those name it. Unnameable paths are left out: a hash
  # of a name that must not travel is still derived from it.
  bid  <- bundle_id_of(if (nrow(inc)) idx_lines else
                         c(idx_lines, paste0("base_content_hash\t", base$content_hash),
                           paste0("withheld\t", wh$named$path, "\t", wh$named$rule),
                           paste0("gone\t", cl$gone$path),
                           paste0("n_withheld_unnameable\t", wh$n_unnameable)))
  bdir <- file.path(WHARF_OUT, bid)

  # Last gate, on everything that will be WRITTEN DOWN rather than merely shipped:
  # the index, the withheld list, the gone list and every row of the manifest that
  # travels with the bundle.
  # Paths a reviewed override released are exempt HERE TOO. Without this the
  # override is honoured by the gate and then rejected by this assertion, which
  # aborts the whole leg -- so an override did not release one file, it blocked
  # every file. The exemption is per-path and comes from the same reviewed,
  # hash-pinned rows; it is not a blanket disable.
  ng_cleared <- g$path[g$overridden]
  ng_paths <- unique(c(index$src_path, wh$named$path, cl$gone$path, base$rows$path))
  # A SECOND source of exemption, for the paths gate_out() never examined: those
  # that are not ahead of the baseline. sync_check.R's write gate honours a
  # reviewed, hash-pinned override, so such a name is legitimately recorded in the
  # baseline -- and the baseline is asserted here in full. Without this, one gate
  # would release what the next refuses, permanently, and the only way back would
  # be renaming a file a reviewer had already cleared. The hashes come from the
  # baseline, because that is where these rows live.
  ng_base <- local({
    gb <- name_gate(setdiff(ng_paths, ng_cleared))
    if (!nrow(gb$findings)) character(0)
    else ng_released(gb$findings, as.list(setNames(base$rows$hash, base$rows$path)), ov = ov)
  })
  assert_name_gate(ng_paths, what = "review bundle",
                   exempt = unique(c(NAME_GATE_EXEMPT, ng_cleared, ng_base)))

  cat("\nbundle_id ", bid, "   -> ", bdir, "\n", sep = "")
  if (!pack) {
    cat("\nDRY RUN -- nothing written. Re-run with --pack.\n")
    return(invisible(list(bundle_id = bid, index = index, gate = g)))
  }

  if (dir.exists(bdir))
    halt("bundle ", bdir, " already exists -- this exact review set is already packed.")
  existing <- if (dir.exists(WHARF_OUT))
    list.dirs(WHARF_OUT, recursive = FALSE, full.names = FALSE) else character(0)
  if (length(existing))
    halt(length(existing), " unprocessed review bundle(s) already in ", WHARF_OUT, ": ",
         paste(existing, collapse = ", "), ". Spec sec 4: one bundle in flight at a time.")

  # T-02: the sender's sync.conf hash, for the receiver's drift WARN (spec 5.5).
  # Computed before the bundle dir exists, so a hashing failure leaves no
  # half-built bundle behind that would block the next pack (spec 5.6).
  SYNC_CONF_HASH <- config_file_hash()

  dir.create(bdir, recursive = TRUE, showWarnings = FALSE)
  ok <- TRUE
  for (k in seq_len(nrow(inc))) {
    dst <- file.path(bdir, flat[k])
    if (!file.copy(inc$path[k], dst)) { ok <- FALSE; break }
    if (!identical(content_hash(dst, inc$mode[k]), inc$hash[k])) { ok <- FALSE; break }
  }
  if (!ok) { unlink(bdir, recursive = TRUE); halt("payload copy/verify failed; bundle removed") }

  write_tsv_lf(index, file.path(bdir, "CONTENTS.tsv"))
  write_tsv_lf(data.frame(path = wh$named$path, rule = wh$named$rule, why = wh$named$why,
                          stringsAsFactors = FALSE),
               file.path(bdir, "WITHHELD.tsv"))
  write_tsv_lf(data.frame(path = cl$gone$path, stringsAsFactors = FALSE),
               file.path(bdir, "GONE.tsv"))

  # Bianca's current baseline travels too: local needs to see where the other host
  # is, and this is the manifest-exchange leg (§10). Its rows were name-gated above.
  if (!file.copy(manifest, file.path(bdir, "MANIFEST_BIANCA.tsv")))
    { unlink(bdir, recursive = TRUE); halt("could not copy the baseline into the bundle") }

  write_lf(c("key\tvalue",
             paste0("bundle_id\t", bid),
             paste0("project\t", CFG$project),
             paste0("direction\tfrom_bianca"),
             # T-02: the sender's sync.conf hash (see the computation above). The
             # receiver WARNS on drift and never halts; "absent" is a value, so two
             # hosts that agree on having no file produce no WARN.
             paste0("sync_conf_hash\t", SYNC_CONF_HASH),
             paste0("base_epoch\t", base$epoch),
             paste0("base_content_hash\t", base$content_hash),
             paste0("n_included\t", nrow(inc)),
             paste0("n_withheld\t", nrow(wh$named)),
             paste0("n_withheld_unnameable\t", wh$n_unnameable),
             paste0("n_overridden\t", sum(travelled_by_override)),
             paste0("n_gone\t", nrow(cl$gone))),
           file.path(bdir, "BUNDLE_META.tsv"))

  write_lf(.review_md(bid, base, inc, wh, cl$gone, unread,
                      g[travelled_by_override, , drop = FALSE]), file.path(bdir, "REVIEW.md"))

  cat("\nPacked ", nrow(inc), " file(s)",
      if (!nrow(inc)) " -- a BASELINE-ONLY bundle, carrying Bianca's baseline" else "",
      " into\n  ", bdir, "\n", sep = "")
  cat("\nRead ", bdir, "/REVIEW.md before you send this anywhere. It says why each\n",
      "file is in the bundle and what was held back.\n", sep = "")
  # T-50 (D34): with a mounted wharf there is no "before you send it". The
  # workstation sees this bundle the moment it is written, so packing it WAS the
  # release, and the moment to read the verdicts was the dry run above. Said
  # here, on the screen the operator is reading when it happens.
  if (identical(CFG$wharf_local_mount, "yes"))
    cat("\nwharf_local_mount = yes: the workstation already sees this bundle through its\n",
        "mount. Packing it was the release; nothing is carried. On the workstation:\n",
        "  Rscript src/stage_review.R\n", sep = "")
  cat("\nThe baseline is UNCHANGED at epoch ", base$epoch,
      " (spec sec 6/I11). Run `sync_check.R write` only\nafter local has received and reviewed this bundle.\n", sep = "")
  invisible(list(bundle_id = bid, dir = bdir, index = index, gate = g))
}

# The document a human actually reads before letting a bundle leave the secure
# environment. It is written on Bianca, travels with the bundle, and is the record
# of what was decided and why.
.review_md <- function(bid, base, inc, wh, gone, unread, ovr) {
  c(paste0("# Review bundle ", bid),
    "",
    paste0("Direction: **Bianca -> local**. Baseline at pack time: epoch ", base$epoch,
           " (`", base$content_hash, "`)."),
    "",
    if (identical(CFG$gate_mode, "allowlist")) c(
      "This bundle was built **default-deny** (spec §13): a file is here because a rule",
      "ADMITTED it, not because no rule forbade it.") else c(
      "This bundle was built in **gate_mode = review**, which is the WEAKER posture:",
      "the detectors (denylist, identifier shapes, small counts, unscannable) ran, and",
      "anything they did not flag travelled. A file here marked `not flagged` was not",
      "reviewed -- nothing objected to it, which is a different statement."),
    "Nothing in it is placed automatically on the receiving side -- it lands in an",
    "untracked staging directory and is reintegrated by hand.",
    "",
    "## What was checked, and what was not",
    "",
    "The gates match **filenames and raw bytes** against configured identifier shapes",
    "and small counts. They cannot read the point labels in a plot, decode base64,",
    "look inside an archive, read a PDF's text layer, or notice that a combination of",
    "quasi-identifiers -- clinic, month, rare diagnosis, age -- singles out one person",
    "when no single column is an identifier. They cannot notice that a reported SD and",
    "SE give away `n = 2`.",
    "",
    "**A file listed below as travelling has been screened, not cleared. You are the",
    "release decision.** See `doc/THREAT_MODEL.md`.",
    "",
    paste0("## Included (", nrow(inc), ")"),
    "",
    "| file | why it changed | what admitted it |",
    "|---|---|---|",
    if (nrow(inc)) paste0("| `", inc$path, "` | ", inc$reason, " | ", inc$why, " |") else "| _none_ | | |",
    "",
    if (nrow(ovr)) c(
      paste0("### Travelled under a manual override (", nrow(ovr), ")"),
      "",
      "These did **not** clear a gate. A reviewed row in `doc/sensitivity_overrides.tsv`",
      "released them, pinned to the exact bytes below. If you are checking anything in",
      "this bundle, check these first.",
      "",
      paste0("- `", ovr$path, "` (`", hash_short(ovr$hash), "`) — ", ovr$why),
      "") else character(0),
    if (length(unread)) c(
      paste0("### Contents never read, so admitted but not by review (", length(unread), ")"),
      "",
      "Nothing has read what is inside these. They travelled because no gate objected,",
      "which is not the same as a gate clearing them -- and since D22 this list can",
      "include code and docs, which the outbound allowlist never judged either.",
      "",
      # Grouped by reason, from the same table the console prints, so the reviewer
      # at the far end is told what the operator was told (T-04). An over-cap text
      # file is a very different thing to check than a PNG, and the old wording
      # called both binary. (A text `.svg` is no longer listed here at all: since
      # T-37 it is read.)
      unlist(lapply(.UNREAD_GROUPS, function(grp) {
        ps <- inc$path[inc$unscannable & !is.na(inc$scan_reason) &
                       inc$scan_reason == grp$key]
        if (!length(ps)) return(character(0))
        c(paste0("**", grp$head, "** ", grp$note), "",
          paste0("- `", ps, "`"), "")
      })),
      "A figure can carry one point per subject with nothing in its name to say so.",
      "The name gate reads names; nothing reads pixels. **Look at these before",
      "forwarding the bundle:**",
      "",
      paste0("- `", unread, "`"),
      "") else character(0),
    paste0("## Withheld (", nrow(wh$named), ")"),
    "",
    paste0("These stayed on the secure host. To release one, review it and then add a"),
    paste0("pattern to `", ALLOWLIST_FILE, "` (a class of file) or an exact-path row with"),
    "rule = `allowlist` to `doc/sensitivity_overrides.tsv` (this one file, these bytes).",
    "Those tables are the policy, and adding a row is the reviewable act.",
    "",
    if (nrow(wh$named)) paste0("- `", wh$named$path, "` — ", wh$named$why) else "- _none_",
    "",
    if (wh$n_unnameable) c(
      paste0("### Withheld and not named (", wh$n_unnameable, ")"),
      "",
      "These files' **paths** fail the §13 identifier gate, so naming them here",
      "would be the disclosure the gate exists to prevent. They are counted, not",
      "listed. Their names were printed on the Bianca console when this bundle was",
      "built, and nowhere else.",
      "") else character(0),
    paste0("## Deleted on Bianca (", nrow(gone), ")"),
    "",
    "Reported only. The receiving side deletes nothing automatically.",
    "",
    if (nrow(gone)) paste0("- `", gone$path, "`") else "- _none_",
    "")
}

if (sys.nframe() == 0L || exists("POSTRUN_RUN", inherits = TRUE)) postrun()
