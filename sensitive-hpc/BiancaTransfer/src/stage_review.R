#!/usr/bin/env Rscript
# =============================================================================
# src/stage_review.R — the local end of review-back. Spec §10.
#
# Receives a wharf/from_bianca/<bundle_id>/ bundle, verifies every byte of it,
# archives it, and places it in the tracked tree.
#
# USAGE (from the PROJECT ROOT on LOCAL):
#   Rscript src/stage_review.R                    # DRY RUN: verify and report
#   Rscript src/stage_review.R --apply            # archive it, then place it
#   Rscript src/stage_review.R --bundle=<id>      # if more than one is present
#
# TWO STEPS, THE SAME TWO AS EVERYWHERE ELSE. Dry run, then do the thing --
# matching pack_transfer.R, postrun.R and move.sh. An operator should not have to
# hold a different mental model for each leg of the same protocol.
#
# THIS REVERSES THE ORIGINAL DESIGN, AND THE REASONING IS WORTH KEEPING (D21).
# Until 2026-09-06 this tool wrote ONLY to archive/review_incoming/, never to the
# tracked tree, on the argument that results come out of the GDPR boundary and a
# human -- not a script -- should decide they belong in the working tree. The
# argument was sound and the mechanism did not serve it:
#
#   * The dry run above already names every difference. By the time the operator
#     typed `cp` there was no decision left to make, so the manual step tested
#     patience rather than judgement.
#   * What it produced in practice was `cp -r .../files/* .` -- which has no drift
#     detection, no backup and no journal. The bump did not prevent automation; it
#     guaranteed the unsafe kind.
#   * Results scattered one-directory-per-bundle have no common home, so the
#     tracked tree is where an operator wants them anyway.
#
# The judgement is preserved where it belongs: in the dry run, which is the review
# surface, and in --apply being a word you type. What is automated is the COPY,
# and it is done with the baseline as arbiter rather than by hand.
#
# WHAT THE BASELINE DECIDES. Exactly the rule move.sh uses inbound, for the same
# reason -- content, never recency, never whoever spoke last:
#
#   absent here                        NEW      placed
#   identical to the bundle            ALREADY  left alone
#   identical to the BASELINE          UPDATE   placed, previous bytes backed up
#   differs from both                  DRIFT    SKIPPED and reported
#
# DRIFT is the case that matters: a local copy that no longer matches the baseline
# is local work, and this tool must not guess which of the two versions is wanted.
# It is reported and the operator resolves it. Nothing is ever clobbered.
#
# The archive copy is still made, and is still the audit trail: the bundle's own
# REVIEW.md, its control files, the verified payload in its original directory
# shape, and the bytes any UPDATE replaced.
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
.SR_CFG <- read_config()   # via sync_check.R -> config.R

# Root check AFTER the config is loaded: the tracked layout is configurable,
# so "is this a project root" is a question only sync.conf can answer.
.miss <- .SR_CFG$push_dirs[!vapply(.SR_CFG$push_dirs, dir.exists, logical(1))]
if (length(.miss))
  stop("not at the project root: missing ", paste(.miss, collapse = ", "),
       " (cwd = ", getwd(), "). Configured push dirs: ",
       paste(.SR_CFG$push_dirs, collapse = " "), " -- from ", .SR_CFG$.source)

args  <- commandArgs(trailingOnly = TRUE)
# --stage was the second step until 2026-09-06 and is in every note anyone wrote
# during the first Bianca rehearsal. "unknown argument(s): --stage" would be true
# and useless; say what replaced it and what changed about it.
if ("--stage" %in% args)
  stop("--stage no longer exists. The second step is --apply, which archives the ",
       "bundle AND places it in the tracked tree -- the hand `cp` afterwards is gone. ",
       "See doc/DECISIONS.md D21.")
bad   <- setdiff(grep("^--bundle=", args, value = TRUE, invert = TRUE), c("--apply"))
if (length(bad)) stop("unknown argument(s): ", paste(bad, collapse = " "))
APPLY <- "--apply" %in% args
WANT  <- sub("^--bundle=", "", grep("^--bundle=", args, value = TRUE))

WHARF_IN <- file.path(.SR_CFG$wharf_local, "from_bianca")
INCOMING <- .SR_CFG$incoming_dir
CONTROL  <- c("CONTENTS.tsv", "WITHHELD.tsv", "GONE.tsv", "BUNDLE_META.tsv",
              "MANIFEST_BIANCA.tsv", "REVIEW.md")

halt <- function(...) {
  cat("\nHALT: ", ..., "\n", "Nothing was staged.\n", sep = "")
  if (!interactive()) quit(save = "no", status = 1L)
  stop("stage_review halted", call. = FALSE)
}

read_tsv_lf <- function(path) {
  n <- file.info(path)$size
  if (is.na(n)) halt("cannot read ", path)
  if (n == 0L) return(data.frame())
  ln <- sub("\r$", "", strsplit(rawToChar(readBin(path, "raw", n)), "\n", fixed = TRUE)[[1]])
  ln <- ln[nzchar(ln)]
  if (length(ln) < 2L) return(data.frame())
  read.table(text = ln, sep = "\t", header = TRUE, quote = "", comment.char = "",
             colClasses = "character", stringsAsFactors = FALSE)
}

pick_bundle <- function() {
  # T-50: with a mounted wharf, from_bianca/ is read straight out of Bianca's
  # wharf. On a dead mount it would be read out of an empty local directory, and
  # "bring a review bundle here first" is then the wrong advice: nothing is to be
  # carried, the mount is down. Dry run and --apply alike, since both read it.
  if (identical(.SR_CFG$wharf_local_mount, "yes")) {
    ms <- wharf_mount_state(.SR_CFG$wharf_local)
    if (!identical(ms$state, "live")) halt(wharf_mount_refusal(ms))
    if (!dir.exists(WHARF_IN))
      halt("no ", WHARF_IN, "/ in the mounted wharf -- Bianca has not packed a review",
           " bundle yet (postrun.R --pack). Nothing is to be carried: it appears here",
           " when it is packed.")
  }
  if (!dir.exists(WHARF_IN))
    halt("no ", WHARF_IN, "/ -- there is nothing to stage. Bring a review bundle here first.")
  b <- list.dirs(WHARF_IN, recursive = FALSE, full.names = FALSE)
  if (!length(b)) halt("no bundle in ", WHARF_IN, "/")
  if (length(WANT)) {
    if (!(WANT[1] %in% b)) halt("bundle ", WANT[1], " is not in ", WHARF_IN, "/ (have: ",
                                paste(b, collapse = ", "), ")")
    return(WANT[1])
  }
  if (length(b) > 1L)
    halt(length(b), " bundles in ", WHARF_IN, "/: ", paste(b, collapse = ", "),
         ". Name one with --bundle=<id>; spec sec 4 wants the oldest cleared first.")
  b[1]
}

stage_review <- function(apply = APPLY) {
  bid  <- pick_bundle()
  bdir <- file.path(WHARF_IN, bid)

  for (f in c("CONTENTS.tsv", "BUNDLE_META.tsv"))
    if (!file.exists(file.path(bdir, f))) halt("bundle is missing its control file: ", f)

  meta <- read_tsv_lf(file.path(bdir, "BUNDLE_META.tsv"))
  mval <- function(k) { v <- meta$value[meta$key == k]; if (length(v)) v[1] else NA_character_ }
  if (!identical(mval("bundle_id"), bid))
    halt("BUNDLE_META says bundle_id ", mval("bundle_id"), " but the directory is ", bid)
  # A to_bianca bundle placed here by mistake would otherwise be staged as if it
  # were review material, which quietly turns a push into a no-op.
  if (!identical(mval("direction"), "from_bianca"))
    halt("this is not a review bundle (direction = ", mval("direction"),
         "). An inbound bundle is placed with move.sh, not staged.")
  # T-02 config drift: the sender recorded the hash of the sync.conf it packed
  # from, and the two hosts are meant to hold the same file. A difference is a
  # WARN, never a halt, and it carries no direction: on the T-02 exchange,
  # obeying one would be the early swap that spec 5.5 step 0 forbids. A missing
  # key means an older sender, whose bundle cannot say what it packed from.
  S_CONF <- mval("sync_conf_hash")
  if (is.na(S_CONF)) {
    cat("WARN: the sender recorded no config hash (a bundle from an older pack_transfer.R or postrun.R), so sync.conf drift was not checked.\n")
  } else {
    H_CONF <- config_file_hash()
    if (!identical(S_CONF, H_CONF))
      cat("WARN: sync.conf differs from the sender's -- sender ", S_CONF, ", here ", H_CONF,
          ". Carrying on; the two hosts are meant to hold the same file, so compare them before the next exchange.\n", sep = "")
  }

  idx <- read_tsv_lf(file.path(bdir, "CONTENTS.tsv"))
  # D27: a bundle with no files is legitimate when it carries Bianca's baseline --
  # postrun --pack builds one when nothing else goes home. With neither, it
  # carries nothing, and that is still refused.
  if (!nrow(idx)) {
    if (!file.exists(file.path(bdir, "MANIFEST_BIANCA.tsv")))
      halt("CONTENTS.tsv lists no files and there is no MANIFEST_BIANCA.tsv: the bundle carries nothing")
    idx <- data.frame(flat_name = character(0), src_path = character(0),
                      hash = character(0), mode = character(0), stringsAsFactors = FALSE)
  }
  if (!all(c("flat_name", "src_path", "hash", "mode") %in% names(idx)))
    halt("CONTENTS.tsv has an unrecognised schema: ", paste(names(idx), collapse = ", "))

  # Strays: anything in the bundle that CONTENTS does not account for. Named, never
  # opened -- this bundle came out of the secure environment, so an unaccounted
  # file here is precisely the thing not to go reading.
  present <- list.files(bdir, all.files = TRUE, no.. = TRUE)
  stray   <- setdiff(present, c(CONTROL, idx$flat_name))
  if (length(stray))
    halt(length(stray), " file(s) in the bundle are not listed in CONTENTS.tsv and are not ",
         "control files: ", paste(stray, collapse = ", "),
         ". Nothing was read. A stray in an OUTBOUND bundle bypassed the sensitivity gate.")

  # Verify every payload by its recorded mode before anything is written anywhere.
  idx$found <- rep(NA_character_, nrow(idx))     # rep(): a scalar cannot fill a 0-row frame
  for (k in seq_len(nrow(idx))) {
    f <- file.path(bdir, idx$flat_name[k])
    if (!file.exists(f)) halt("payload file missing from the bundle: ", idx$flat_name[k])
    idx$found[k] <- content_hash(f, idx$mode[k])
  }
  bad <- which(idx$found != idx$hash)
  if (length(bad))
    halt(length(bad), " payload file(s) do not match their recorded hash, e.g. ",
         idx$src_path[bad[1]], " (want ", idx$hash[bad[1]], ", got ", idx$found[bad[1]],
         "). Re-transfer the bundle; nothing was staged.")

  # Containment (I13) for the WHOLE index, before anything is written and before
  # the dry run reports. A src_path is data from another host: it is checked
  # because it arrived, not trusted because the far side gated it. Hoisted out of
  # the copy loop when --apply gained the power to write into the tracked tree --
  # a path that escapes must be refused before it can be reported as placeable.
  for (p in idx$src_path)
    if (grepl("^([A-Za-z]:)?[/\\\\]", p) || any(strsplit(p, "/", fixed = TRUE)[[1]] == ".."))
      halt("unsafe src_path in CONTENTS.tsv: ", p)

  # What each file means for the working tree. This is the whole reason to run the
  # tool rather than just unzip the bundle: "differs" is the only row a human has
  # to think about.
  idx$local <- vapply(seq_len(nrow(idx)), function(k) {
    p <- idx$src_path[k]
    if (!file.exists(p)) return("ABSENT here")
    if (identical(content_hash(p, idx$mode[k]), idx$hash[k])) "same as here" else "DIFFERS from here"
  }, character(1))

  # --- D26: Bianca's baseline, carried in the bundle ---------------------------
  # Every review bundle carries Bianca's baseline as MANIFEST_BIANCA.tsv. --apply
  # installs it, replacing the hand copy home. Decided HERE -- before the dry run
  # prints and before anything is written -- so what the operator reads is what
  # --apply will do, and every refusal comes before the first write.
  inc_path <- file.path(bdir, "MANIFEST_BIANCA.tsv")
  loc  <- read_manifest_header(MANIFEST)
  inc  <- NULL
  plan <- "none"                       # install | already | older | none
  note <- character(0)
  if (!file.exists(inc_path)) {
    note <- "this bundle carries no MANIFEST_BIANCA.tsv, so there is nothing to install."
  } else {
    inc <- tryCatch(read_manifest(inc_path), error = function(e) e)
    if (inherits(inc, "error"))
      halt("MANIFEST_BIANCA.tsv in the bundle is not a readable baseline: ", conditionMessage(inc))
    if (!identical(as.character(inc$epoch), mval("base_epoch")) ||
        !identical(inc$content_hash, mval("base_content_hash")))
      halt("MANIFEST_BIANCA.tsv (epoch ", inc$epoch, ", ", inc$content_hash, ") does not match ",
           "the baseline this bundle says it was packed against (epoch ", mval("base_epoch"), ", ",
           mval("base_content_hash"), "). The bundle disagrees with itself; pack it again on Bianca.")
    if (is.na(loc$epoch)) {
      note <- paste("this host's baseline header is unreadable, so Bianca's is NOT installed;",
                    "placement runs against what can be read of the old one.")
    } else if (inc$epoch == loc$epoch) {
      if (!identical(inc$content_hash, loc$content_hash))
        halt("this host and Bianca hold different baselines at the same epoch ", inc$epoch,
             " (here ", loc$content_hash, ", Bianca ", inc$content_hash, "). Placing against ",
             "either would be a guess. Compare the two manifests and resolve that by hand first.")
      plan <- "already"
    } else if (inc$epoch < loc$epoch) {
      plan <- "older"
      note <- sprintf(paste("Bianca's baseline in this bundle (epoch %d) is older than this host's",
                            "(epoch %d), so it is NOT installed: a baseline never moves backwards."),
                      inc$epoch, loc$epoch)
    } else {
      plan <- "install"
    }
  }

  cat("Review bundle ", bid, "\n", sep = "")
  cat("  packed against baseline epoch ", mval("base_epoch"), "  ", mval("base_content_hash"), "\n", sep = "")
  cat("  local baseline is           epoch ", loc$epoch, "\n", sep = "")
  if (identical(plan, "install")) {
    cat("  --apply will INSTALL Bianca's baseline: epoch ", loc$epoch, " -> ", inc$epoch,
        ", and decide placement against it\n", sep = "")
    if (inc$epoch - loc$epoch > 1L)
      cat("  (Bianca is ", inc$epoch - loc$epoch, " epochs ahead of this host: `sync_check.R write`\n",
          "   has run there since this host last took its baseline)\n", sep = "")
  } else if (length(note)) cat("  NOTE: ", note, "\n", sep = "")
  if (!nrow(idx))
    cat("  This is a baseline-only bundle: it carries no files, only Bianca's baseline (D27).\n")
  cat("\n")
  for (k in seq_len(nrow(idx)))
    cat(sprintf("   %-18s %-14s %s\n", idx$local[k],
                if ("reason" %in% names(idx)) idx$reason[k] else "", idx$src_path[k]))

  nw <- suppressWarnings(as.integer(mval("n_withheld")))
  nu <- suppressWarnings(as.integer(mval("n_withheld_unnameable")))
  if (!is.na(nw) && nw > 0L)
    cat("\n", nw, " file(s) were WITHHELD on Bianca by the outbound gate -- see WITHHELD.tsv.\n", sep = "")
  if (!is.na(nu) && nu > 0L)
    cat(nu, " further file(s) were withheld AND not named, because their paths themselves\n",
        "fail the sec 13 identifier gate. Their names exist only on the Bianca console.\n", sep = "")

  if (!apply) {
    cat("\nDRY RUN -- nothing archived, nothing placed. Re-run with --apply.\n")
    return(invisible(list(bundle_id = bid, index = idx)))
  }

  # A failure after the first write must not repeat halt()'s "Nothing was staged",
  # which would be false and would send the operator looking in the wrong place.
  halt_mid <- function(...) {
    cat("\nHALT: ", ..., "\n",
        "The bundle is still in the wharf, so re-running --apply once the cause is\n",
        "fixed is the intended recovery. No tracked file is half-written: each is\n",
        "copied and re-hashed before the next one is touched.\n", sep = "")
    if (!interactive()) quit(save = "no", status = 1L)
    stop("stage_review halted", call. = FALSE)
  }

  # --- 1. archive it ------------------------------------------------------------
  # Untracked and gitignored, in the original directory shape. This is the audit
  # trail, and it is written FIRST because everything placed below is copied FROM
  # here -- so bytes reaching the tracked tree have been verified twice, once in
  # the wharf and once after the archive copy.
  dest <- file.path(INCOMING, bid)
  # STAGED.tsv is written last, so it marks completeness. A dest that exists
  # without one is an interrupted run, and re-running is the recovery -- the same
  # promise move.sh makes.
  if (file.exists(file.path(dest, "STAGED.tsv")))
    halt(dest, " already exists and is complete -- this bundle has already been applied.")
  fdir <- file.path(dest, "files")
  dir.create(fdir, recursive = TRUE, showWarnings = FALSE)

  for (k in seq_len(nrow(idx))) {
    p   <- idx$src_path[k]
    out <- file.path(fdir, p)
    dir.create(dirname(out), recursive = TRUE, showWarnings = FALSE)
    if (!file.copy(file.path(bdir, idx$flat_name[k]), out, overwrite = TRUE) ||
        !identical(content_hash(out, idx$mode[k]), idx$hash[k]))
      halt_mid("could not archive a verified copy of ", p)
  }
  for (f in CONTROL)
    if (file.exists(file.path(bdir, f)))
      file.copy(file.path(bdir, f), file.path(dest, f), overwrite = TRUE)

  # --- 2. place it --------------------------------------------------------------
  # The BASELINE is the arbiter, exactly as on the inbound leg: a local copy that
  # still matches it is untouched work and may be replaced; one that does not is a
  # local edit, and choosing between two versions is not this tool's call.
  # No baseline readable at all means no file can be proved untouched, so anything
  # already present that differs is DRIFT -- the safe direction to fail.
  #
  # D26 point 2: when Bianca's baseline is about to be installed, IT is the
  # arbiter. A host one epoch behind would otherwise call a file it pushed itself,
  # and Bianca changed since, a local edit -- the T-26 near-miss.
  brows <- if (identical(plan, "install")) inc$rows
           else tryCatch(read_manifest(MANIFEST)$rows, error = function(e) NULL)
  bh    <- if (is.null(brows) || !nrow(brows)) character(0)
           else setNames(brows$hash, brows$path)

  verdict <- character(nrow(idx))
  for (k in seq_len(nrow(idx))) {
    p <- idx$src_path[k]
    if (!file.exists(p)) { verdict[k] <- "NEW"; next }
    h <- content_hash(p, idx$mode[k])
    if (identical(h, idx$hash[k])) { verdict[k] <- "ALREADY"; next }
    b <- if (p %in% names(bh)) unname(bh[p]) else NA_character_
    verdict[k] <- if (!is.na(b) && identical(h, b)) "UPDATE" else "DRIFT"
  }

  bkp <- file.path(dest, "backup")
  for (k in which(verdict %in% c("NEW", "UPDATE"))) {
    p <- idx$src_path[k]
    if (verdict[k] == "UPDATE") {
      # The replaced bytes, kept. This host may have no git -- and D21 removed the
      # hand copy that used to make the operator look at the file first -- so this
      # archive can be the only remaining copy of what was overwritten.
      bp <- file.path(bkp, p)
      dir.create(dirname(bp), recursive = TRUE, showWarnings = FALSE)
      if (!file.copy(p, bp, overwrite = TRUE))
        halt_mid("could not back up ", p, " before replacing it")
    }
    dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
    if (!file.copy(file.path(fdir, p), p, overwrite = TRUE) ||
        !identical(content_hash(p, idx$mode[k]), idx$hash[k]))
      halt_mid("could not place a verified copy of ", p)
  }

  # --- 3. install Bianca's baseline (D26) ---------------------------------------
  # After placement and before STAGED.tsv, so an interrupted run is recovered by
  # re-running --apply: the second run finds the baseline already installed
  # ("already"), and placement against it reaches the same verdicts.
  # DRIFT does not block this (D26 point 1): the baseline records what the hosts
  # exchanged, not this host's working tree.
  if (identical(plan, "install")) {
    tryCatch(archive_manifest(MANIFEST, loc$epoch),
             error = function(e) halt_mid(conditionMessage(e)))
    tmp <- paste0(MANIFEST, ".incoming")
    if (!file.copy(inc_path, tmp, overwrite = TRUE) ||
        !identical(content_hash(tmp), content_hash(inc_path))) {
      unlink(tmp)
      halt_mid("could not copy Bianca's baseline next to ", MANIFEST)
    }
    if (!file.rename(tmp, MANIFEST)) {
      unlink(tmp)
      halt_mid("could not install Bianca's baseline at ", MANIFEST)
    }
    chk <- tryCatch(read_manifest(MANIFEST), error = function(e) NULL)
    if (is.null(chk) || !identical(chk$epoch, inc$epoch) ||
        !identical(chk$content_hash, inc$content_hash))
      halt_mid("the installed ", MANIFEST, " does not read back as Bianca's epoch ", inc$epoch)
  }

  idx$placed <- verdict
  write_tsv_lf(idx[, c("src_path", "hash", "mode", "local", "placed")],
               file.path(dest, "STAGED.tsv"))

  # Clear the wharf, same discipline as the inbound leg: a bundle left behind is
  # indistinguishable from one that has not been processed yet.
  for (f in c(CONTROL, idx$flat_name)) unlink(file.path(bdir, f))
  left <- list.files(bdir, all.files = TRUE, no.. = TRUE)
  if (length(left)) halt_mid("wharf bundle dir not empty after applying: ",
                             paste(left, collapse = ", "))
  unlink(bdir, recursive = TRUE)

  # ...and from_bianca/ with it, when that bundle was the last thing in it -- the
  # mirror of what move.sh does to to_bianca/ on the inbound leg.
  #
  # Emptiness is checked FIRST, and that check is the safety rather than a
  # nicety: base R has no rmdir, and unlink(recursive = TRUE) would cheerfully
  # take a second, unplaced bundle with it. move.sh can lean on the kernel
  # refusing a non-empty rmdir; here the refusal has to be written out.
  wharf_retired <- FALSE
  if (!length(list.files(WHARF_IN, all.files = TRUE, no.. = TRUE))) {
    unlink(WHARF_IN, recursive = TRUE)
    wharf_retired <- !dir.exists(WHARF_IN)
  }

  n <- function(v) sum(verdict == v)
  cat("\n=== PLACED ===\n")
  for (k in seq_len(nrow(idx)))
    cat(sprintf("   %-8s %s\n", verdict[k], idx$src_path[k]))
  cat("\n  new ", n("NEW"), "   update ", n("UPDATE"), "   already ", n("ALREADY"),
      "   drift ", n("DRIFT"), "\n", sep = "")
  cat("\nArchived ", nrow(idx), " file(s) in\n  ", dest, "\n", sep = "")
  if (n("UPDATE"))
    cat("Bytes replaced by an UPDATE are kept in\n  ", bkp, "\n", sep = "")
  # T-42: two causes reach DRIFT, and only one of them is a local edit. A path the
  # baseline has NO row for cannot be proved untouched either, so it is skipped
  # just the same -- but naming a local edit there sent the operator hunting for
  # one nobody made. The usual case is a results/ file received in an earlier
  # bundle: results/ rows reach the baseline only when sync_check.R write runs on
  # Bianca, after this host has reviewed.
  nobase <- verdict == "DRIFT" & !(idx$src_path %in% names(bh))
  edited <- verdict == "DRIFT" & !nobase
  if (any(edited)) {
    cat("\nDRIFT -- these were NOT placed. Your copy differs from the baseline, so it\n",
        "carries a local edit, and the tool does not choose between two versions:\n", sep = "")
    for (p in idx$src_path[edited]) cat("   ", p, "\n", sep = "")
    cat("The bundle's copy of each is under ", dest, "/files/. Reconcile by hand,\n",
        "then push the result back in the normal way.\n", sep = "")
  }
  if (any(nobase)) {
    cat("\nDRIFT -- these were NOT placed. Your copy differs from the bundle's, and\n",
        "the baseline has no row for this path, so the tool cannot tell an untouched\n",
        "copy from an edited one:\n", sep = "")
    for (p in idx$src_path[nobase]) cat("   ", p, "\n", sep = "")
    cat("Usually this is a results/ file received in an earlier bundle: results/ rows\n",
        "enter the baseline only when sync_check.R write runs on Bianca. If you did not\n",
        "edit your copy, take the bundle's from ", dest, "/files/.\n", sep = "")
  }
  cat("\nRead ", dest, "/REVIEW.md -- it says what was held back on Bianca and why,\n",
      "and which files were admitted by extension rather than by review.\n", sep = "")
  if (identical(plan, "install")) {
    cat("\nBASELINE INSTALLED: this host now holds Bianca's epoch ", inc$epoch, " (it was at ",
        loc$epoch, ").\n", "The one it replaced is kept in ", ARCHIVE, "/. Do not carry ",
        MANIFEST, " home by hand\nfor this exchange -- that is what this step replaced (D26).\n", sep = "")
  } else if (identical(plan, "already")) {
    cat("\nThe baseline is UNCHANGED: this host already holds Bianca's epoch ", inc$epoch, ".\n", sep = "")
  } else {
    cat("\nThe baseline is UNCHANGED. NOTE: ", note, "\n", sep = "")
  }
  if (wharf_retired)
    cat("\n", WHARF_IN, "/ has been removed -- that bundle was the last thing in it.\n",
        "Bianca's next postrun recreates its own side; this host recreates this one\n",
        "on the next pack.\n", sep = "")
  else
    cat("\n", WHARF_IN, "/ was kept: something else is still in it. Check what, before\n",
        "the next exchange -- one bundle in flight at a time (spec sec 4).\n", sep = "")
  invisible(list(bundle_id = bid, dir = dest, index = idx, placed = verdict))
}

if (sys.nframe() == 0L || exists("STAGE_RUN", inherits = TRUE)) stage_review()
