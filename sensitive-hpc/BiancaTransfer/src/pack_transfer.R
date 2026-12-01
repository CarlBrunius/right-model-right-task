#!/usr/bin/env Rscript
# =============================================================================
# src/pack_transfer.R — the local packer (push: local -> Bianca).  Spec sec 11.
#
# Snapshots the locally-authored tree, diffs it against the agreed baseline, and
# emits ONE self-describing bundle under wharf/to_bianca/<bundle_id>/ for
# move.sh to place on the other side.
#
# USAGE (from the PROJECT ROOT):
#   Rscript src/pack_transfer.R              # DRY RUN: classify and report, write nothing
#   Rscript src/pack_transfer.R --pack       # write the bundle
#   Rscript src/pack_transfer.R --pack --with-sif
#                                            # ...and carry a container image in it
#
# --with-sif copies the container image log_dir/transfer.sif into the bundle and
# records its hash in BUNDLE_META.tsv; move.sh checks it and installs it at the
# same path on the receiving host. It needs a change set: with nothing to push,
# there is no bundle to carry it.
#
# WHAT TRAVELS, AND WHAT DOES NOT
# Local authors analysis/ src/ doc/ (spec sec 2). results/ is BIANCA-OWNED and is
# never pushed -- it comes back the other way, through postrun, under the
# default-deny outbound allowlist. A results/ file changed locally is therefore
# not a thing to send; it is a thing to have not done.
#
# WHY THERE IS NO CONTENT ALLOWLIST HERE
# Spec sec 13's default-deny allowlist governs the OUTBOUND leg -- content leaving
# Bianca. This is the inbound leg: code and docs entering the secure environment,
# which is not a disclosure. What this direction still owes is the DENYLIST (no
# model/data artefact smuggled in as if it were source) and the NAME GATE, because
# every path in this bundle is listed in a manifest, a journal and a wharf
# listing on the far side (I5 metadata extension).
#
# THE BASELINE IS NOT ADVANCED HERE (spec sec 6 / I11). Packing is not agreement.
# The bundle carries a CANDIDATE manifest at epoch+1 which Bianca installs as the
# last atomic step of a successful placement; local keeps its old baseline until a
# later exchange observes that the two hosts actually converged.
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
source(file.path(.TOOL, "sync_check.R"))   # brings hash_util + manifest_io + tracked-set rules
source(file.path(.TOOL, "bundle_util.R"))  # flat_names / write_lf, shared with postrun.R
source(file.path(.TOOL, "name_gate.R"))
source(file.path(.TOOL, "overrides.R"))    # only so a name-gate HALT can print the
                                           # row to paste; the packer applies none

# Root check AFTER the config is loaded: the tracked layout is configurable,
# so "is this a project root" is a question only sync.conf can answer.
.miss <- .SC_CFG$push_dirs[!vapply(.SC_CFG$push_dirs, dir.exists, logical(1))]
if (length(.miss))
  stop("not at the project root: missing ", paste(.miss, collapse = ", "),
       " (cwd = ", getwd(), "). Configured push dirs: ",
       paste(.SC_CFG$push_dirs, collapse = " "), " -- from ", .SC_CFG$.source)

args    <- commandArgs(trailingOnly = TRUE)
bad     <- setdiff(args, c("--pack", "--with-sif"))
if (length(bad)) stop("unknown argument(s): ", paste(bad, collapse = " "))
PACK    <- "--pack" %in% args
WITH_SIF <- "--with-sif" %in% args

# Local authors these. results/ is deliberately absent -- see the header.
PUSH_DIRS <- .SC_CFG$push_dirs
WHARF     <- file.path(.SC_CFG$wharf_local, "to_bianca")
# T-50: a bundle is built under this hidden name and renamed to its bundle id as
# the very last step, so a pack that dies midway -- a dropped mount, a full disk
# -- never leaves anything that looks like a bundle. Hidden because move.sh finds
# bundles with the glob to_bianca/*/, which does not match a leading dot.
PARTIAL_PREFIX <- ".partial-"

# The placer travels INSIDE the bundle it places. Two reasons it is copied rather
# than assumed present on the far side: the receiver may be running an older tree
# (the bundle is precisely what updates it), and a bundle is then a self-contained
# unit -- the archived transfer_log holds the exact placer that ran.
MOVE_SH   <- file.path(.TOOL, "move.sh")
SIF_NAME  <- "transfer.sif"   # move.sh knows the same name

halt <- function(...) {
  cat("\nHALT: ", ..., "\n", "Nothing was packed.\n", sep = "")
  if (!interactive()) quit(save = "no", status = 1L)
  stop("pack_transfer halted", call. = FALSE)
}

# --- what to do about CR bytes, on a host that may have no git -----------------
# Both CR refusals used to name `git add --renormalize` and nothing else. That is
# the better fix WHEN there is a checkout, because it respects .gitattributes --
# and it is useless the rest of the time. A copy-installed tree has no git, and
# install.sh will make those the normal case rather than the exception, so the only
# advice on a halt that costs a whole carry was wrong for most operators. Rehearsal
# finding 3, reported by the operator who hit it.
#
# So: the portable remedy unconditionally, git mentioned as the nicer route where
# it applies. No detection, because detecting it is the trap -- `git status`
# ANSWERS outside a repository (exit 128, empty output), which is what makes the
# `committed` column silently read "committed" in a copy-installed tree. A branch
# on that would have been wrong in exactly the case this exists for.
#
# The one-liner is written to survive being pasted into PowerShell as well as a
# POSIX shell: double quotes outside, single quotes inside, and `file.size()`
# rather than `file.info(p)$size`, because PowerShell would expand `$size` to
# nothing inside double quotes and leave a call that silently does the wrong
# thing. It strips EVERY CR byte, which is what "make this LF" means for a text
# file -- said out loud because it is a rewrite of the operator's own working copy.
eol_remedy <- function(paths) {
  paste0("  Fix the working copy, then re-pack. Either:\n",
         "    * in your editor, set line endings to LF and re-save. RStudio:\n",
         "      Tools > Global Options > Code > Saving > Line ending conversion > Posix.\n",
         "      This is the durable fix -- the editor is what put them there.\n",
         "    * or strip them in place now (needs no git; removes ALL CR bytes):\n",
         "      Rscript -e \"for (p in commandArgs(TRUE)) { b <- readBin(p, 'raw',",
         " file.size(p)); writeBin(b[b != as.raw(13L)], p) }\" ",
         paste(paths, collapse = " "), "\n",
         "    * in a git checkout, `git add --renormalize ", paste(paths, collapse = " "),
         "` is cleaner,\n      because .gitattributes already pins this tree to LF.\n")
}

# --- what the review-back leg placed here, as (path, hash) --------------------
# D21 made stage_review.R --apply PLACE Bianca's output into results/ instead of
# leaving it in the archive for a hand copy. The local baseline does not advance
# when it does -- I11, it advances only once both hosts converge -- so between an
# --apply and the arrival of Bianca's next baseline, results/ legitimately holds
# files this host's baseline has never heard of. Without this they classify as
# local edits, and the NOTE below then tells the operator to reconcile them
# "through review-back": the leg that delivered them minutes earlier. Nothing was
# ever shipped by that (results/ is not a push dir), and the alarm clears itself
# once the next baseline lands -- which makes it harder to diagnose, not easier.
#
# STAGED.tsv is the evidence, and --apply writes it LAST, so its presence also
# means that placement ran to completion. Keyed on path AND hash: a received file
# the operator subsequently edits no longer matches and is reported again, which
# is exactly what the NOTE is for. A key on path alone would silence it for good.
#
# Deliberately NON-FATAL, unlike every other read in this file. An unreadable or
# truncated ledger contributes nothing and the pack proceeds. The worst case that
# buys is the false alarm this exists to remove; a packer that refuses to run
# because a file in the archive is malformed would be the worse trade.
staged_here <- function() {
  root <- .SC_CFG$incoming_dir
  if (!dir.exists(root)) return(character(0))
  out <- character(0)
  for (d in list.dirs(root, recursive = FALSE, full.names = TRUE)) {
    f <- file.path(d, "STAGED.tsv")
    if (!file.exists(f)) next
    r <- tryCatch({
      n  <- file.info(f)$size
      ln <- sub("\r$", "",
                strsplit(rawToChar(readBin(f, "raw", n)), "\n", fixed = TRUE)[[1]])
      ln <- ln[nzchar(ln)]
      if (length(ln) < 2L) NULL
      else read.table(text = ln, sep = "\t", header = TRUE, quote = "",
                      comment.char = "", colClasses = "character",
                      stringsAsFactors = FALSE)
    }, error = function(e) NULL)
    if (is.null(r) || !all(c("src_path", "hash") %in% names(r))) next
    out <- c(out, paste(r$src_path, r$hash, sep = "\t"))
  }
  unique(out)
}

# --- classify -----------------------------------------------------------------

classify_push <- function(manifest = MANIFEST) {
  if (!file.exists(manifest))
    halt("no baseline at ", manifest, " -- nothing to diff against. Bring Bianca's manifest here first.")
  base <- read_manifest(manifest)
  cur  <- snapshot_rows()       # tracked set incl. EXCLUDE / EXCLUDE_DIRS rules

  in_push  <- function(p) .subtree_of(p) %in% PUSH_DIRS
  cur_p    <- cur[in_push(cur$path), , drop = FALSE]
  base_p   <- base$rows[in_push(base$rows$path), , drop = FALSE]

  i <- match(cur_p$path, base_p$path)
  new     <- cur_p[is.na(i), , drop = FALSE]
  both    <- which(!is.na(i))
  differs <- base_p$hash[i[both]] != cur_p$hash[both] |
             base_p$mode[i[both]] != cur_p$mode[both]
  differs[is.na(differs)] <- TRUE
  changed <- cur_p[both[differs], , drop = FALSE]
  gone    <- base_p[!(base_p$path %in% cur_p$path), , drop = FALSE]

  payload <- rbind(new, changed)
  payload <- payload[c_order(payload$path), , drop = FALSE]
  gone    <- gone[c_order(gone$path), , drop = FALSE]

  # results/ is Bianca-owned. A local edit there is a mistake to surface, not
  # cargo to ship -- silently dropping it would let a local change look pushed.
  res_local <- cur[.subtree_of(cur$path) == "results", , drop = FALSE]
  res_base  <- base$rows[.subtree_of(base$rows$path) == "results", , drop = FALSE]
  j <- match(res_local$path, res_base$path)
  drifted   <- is.na(j) | (!is.na(j) & res_base$hash[j] != res_local$hash)
  # ...minus anything the review-back leg put there itself. See staged_here().
  received  <- paste(res_local$path, res_local$hash, sep = "\t") %in% staged_here()
  res_drift <- res_local$path[drifted & !received]

  list(base = base, cur = cur, payload = payload, tombstones = gone,
       results_drift = c_sort(res_drift))
}

# --- pack ---------------------------------------------------------------------

pack_transfer <- function(manifest = MANIFEST, pack = PACK,
                          sif = if (WITH_SIF) file.path(.SC_CFG$log_dir, SIF_NAME)) {
  if (!is.null(sif) && (!file.exists(sif) || dir.exists(sif)))
    halt("--with-sif: no ", sif)
  cl   <- classify_push(manifest)
  base <- cl$base
  pay  <- cl$payload
  tomb <- cl$tombstones

  cat("Baseline epoch ", base$epoch, "  ", base$content_hash, "\n", sep = "")
  cat("Push scope: ", paste(PUSH_DIRS, collapse = " "), "   (results/ is Bianca-owned)\n\n", sep = "")

  # Inbound is not a disclosure, so an unconfigured M1 is a warning here and a
  # HALT in postrun. Saying nothing would let someone believe the gate ran.
  if (!name_gate_configured())
    cat("\nWARNING: ", name_gate_config_note(),
        "\n         Harmless on this leg -- code entering a secure environment is not a",
        "\n         disclosure -- but postrun will refuse to run until it exists.\n\n", sep = "")

  if (!file.exists(MOVE_SH))
    halt("the placer ", MOVE_SH, " is missing -- a bundle without it cannot be placed. ",
         "Restore it from git before packing.")

  # A CRLF shell script is INERT on Linux: bash takes the trailing 0x0D as part of
  # every token and the result is a cascade of unrelated-looking errors. This is
  # not hypothetical -- this repo is developed on Windows with core.autocrlf=true,
  # and Bianca's copy of move.sh does not come from a git checkout but from THIS
  # working copy, via the bundle. .gitattributes pins *.sh to LF; this catches the
  # case where something got past it, on the sender, where it is still fixable.
  # Since 2026-09-02 identity is raw bytes, so a CR IS a content difference and
  # would be a real mismatch on the receiver rather than the tolerated no-op it
  # used to be. Catching it here means catching it where it can still be fixed.
  if (any(readBin(MOVE_SH, "raw", file.info(MOVE_SH)$size) == as.raw(13L)))
    halt(MOVE_SH, " contains CR bytes (CRLF line endings). A CRLF shell script does ",
         "not run on Linux, and this is the copy Bianca would receive.\n",
         eol_remedy(MOVE_SH))

  # Every text payload, for the wider version of the same problem. A CR in a text
  # file is now a content difference (identity is raw bytes since 2026-09-02), so a
  # file that picks one up -- from an editor, a stray tool, a checkout that escaped
  # .gitattributes -- arrives as a CORRUPT PAYLOAD and costs the whole carry. The
  # sender is the only place this is cheap to fix.
  if (nrow(pay)) {
    crs <- pay$path[pay$mode == "text" &
                    vapply(pay$path, has_cr, logical(1), USE.NAMES = FALSE)]
    if (length(crs)) {
      halt(length(crs), " text file(s) to be pushed contain CR bytes: ",
           paste(utils::head(crs, 5L), collapse = ", "),
           if (length(crs) > 5L) paste0(" (+", length(crs) - 5L, " more)") else "",
           ".\n  Content identity is the raw bytes, so these would arrive as a corrupt ",
           "payload and\n  the receiver would refuse the bundle -- after the carry.\n",
           eol_remedy(crs))
    }
  }

  if (!nrow(pay) && !nrow(tomb)) {
    cat("Nothing to push -- ", paste(PUSH_DIRS, collapse = "/"),
        " already match the baseline.\n", sep = "")
    return(invisible(NULL))
  }

  # --- gates, before a single byte is copied ---------------------------------
  # Denylist: a model/data artefact must not enter the tracked tree in either
  # direction. sync_check.R's write() refuses to baseline one; this refuses to
  # ship one.
  deny <- pay$path[.denylisted(pay$path)]
  if (length(deny))
    halt(length(deny), " payload file(s) carry a denylisted extension (spec sec 3): ",
         paste(head(deny, 6L), collapse = ", "),
         ". These belong under one of this project's sensitive trees (sensitive_dir = ",
         paste(SENS_DIR, collapse = " "), "), not in a bundle.")

  # Name gate: every path that will be WRITTEN DOWN on the far side, not just the
  # payload -- tombstone rows and the candidate manifest's rows are listed too.
  merged <- rbind(cl$cur[.subtree_of(cl$cur$path) %in% PUSH_DIRS, , drop = FALSE],
                  base$rows[!(.subtree_of(base$rows$path) %in% PUSH_DIRS), , drop = FALSE])
  merged <- merged[c_order(merged$path), , drop = FALSE]
  # An exempt list, because `merged` carries the BASELINE's rows for every
  # non-push subtree -- results/ above all -- and sync_check.R's write gate
  # honours a reviewed, hash-pinned override. Passing none here made the inbound
  # leg refuse a name the write gate had recorded and the outbound leg had
  # released, on the host that cannot even see the file. Hashes come from the
  # candidate manifest and from the baseline, so a tombstone can be released
  # against the bytes that were actually reviewed; a path with no hash on either
  # side is never released, which is the fail-closed direction.
  ng_paths <- unique(c(pay$path, tomb$path, merged$path))
  ng_ex <- local({
    gp <- name_gate(ng_paths)
    if (!nrow(gp$findings)) return(character(0))
    h <- c(setNames(base$rows$hash, base$rows$path), setNames(merged$hash, merged$path))
    ng_released(gp$findings, as.list(h[!duplicated(names(h), fromLast = TRUE)]))
  })
  assert_name_gate(ng_paths, what = "push bundle", exempt = ng_ex)

  # --- the bundle, built in memory first so bundle_id can be its own hash -----
  flat  <- flat_names(pay$path, pay$hash, halt = halt)
  place <- data.frame(flat_name = flat, dest_path = pay$path,
                      hash = pay$hash, mode = pay$mode, stringsAsFactors = FALSE)
  place_txt <- c(paste(names(place), collapse = "\t"),
                 apply(place, 1L, paste, collapse = "\t"))
  bundle_id <- bundle_id_of(place_txt)
  bdir <- file.path(WHARF, bundle_id)

  # --- report -----------------------------------------------------------------
  # Cross-check against git (spec sec 11 asks the operator to eyeball the set).
  # An UNCOMMITTED payload file is legitimate but worth seeing: after the push its
  # state exists on two hosts and in no history, so git has stopped being the
  # safety net for exactly the bytes being moved.
  # Bounded and non-fatal. This is a convenience, and a convenience must never be
  # able to block the tool: git can stall on a credential prompt, a stale
  # index.lock, or a network-backed worktree. A 900s stall was observed once
  # during a mutation run and never reproduced, which is reason enough not to
  # leave an unbounded external call on the path. If it does not answer, the
  # column reads "unknown" and the pack proceeds.
  # --untracked-files=all is REQUIRED, and its absence was the second false
  # "committed" in this column. git COLLAPSES a wholly-untracked directory to a
  # single entry: with analysis/ absent from HEAD -- which is every project's
  # first push, since git stores no empty directory -- `git status --porcelain`
  # reports one `?? analysis/` and never names the files inside it. `pay$path
  # %in% dirty` then missed every one of them and they printed "committed",
  # which is the exact inversion of what this column is for: a brand-new
  # untracked file is the MOST "in no history" a payload can be. Measured in a
  # real run on 2026-09-21, not reasoned about -- default reported `?? analysis/`
  # where -uall reported `?? analysis/00_make_specimens.R` and its sibling.
  # Costs one full untracked walk; the 10s bound below already covers that.
  gst <- tryCatch(suppressWarnings(system2("git", c("status", "--porcelain",
                                                   "--untracked-files=all", "--"),
                                           stdout = TRUE, stderr = FALSE, timeout = 10)),
                  error = function(e) NULL, warning = function(w) NULL)
  # `!is.null(gst)` was NOT enough, and the gap between the two is the defect.
  # OUTSIDE A REPOSITORY git exits 128 with EMPTY stdout, so system2(stdout =
  # TRUE) hands back character(0) carrying attr(, "status") == 128 -- which is
  # not NULL. The old guard read that as success, `dirty` came back empty, and
  # every row printed "committed": byte-identical to a clean checkout, for the
  # one input that should most loudly trip a provenance column. The "unknown"
  # branch existed but was reachable only when system2 *errored* (git absent
  # from PATH), never when git *failed*. Measured in both trees, not reasoned
  # about, and `install.sh` will make copy-installed non-git roots the normal
  # way to hold this tool -- so this was about to become the default reading.
  # A missing status attribute means success; that is how system2 reports it.
  gst_status <- attr(gst, "status")
  git_ok <- !is.null(gst) && (is.null(gst_status) || gst_status == 0L)
  dirty  <- if (git_ok && length(gst)) trimws(substring(gst, 4L)) else character(0)
  gitcol <- if (!git_ok) rep("unknown", nrow(pay))
            else ifelse(pay$path %in% dirty, "UNCOMMITTED", "committed")

  cat("PAYLOAD (", nrow(pay), " file(s))\n", sep = "")
  for (i in seq_len(nrow(pay)))
    cat(sprintf("   %-46s %-7s %-12s -> %s\n", pay$path[i], pay$mode[i], gitcol[i], flat[i]))
  if (nrow(tomb)) {
    cat("\nTOMBSTONES (", nrow(tomb), " deletion(s) to propagate)\n", sep = "")
    for (p in tomb$path) cat("   ", p, "\n", sep = "")
  }
  if (length(cl$results_drift)) {
    cat("\nNOTE - ", length(cl$results_drift), " local results/ file(s) differ from the baseline.\n",
        "results/ is Bianca-owned and is NOT pushed; these are listed so a local edit\n",
        "cannot look shipped. Reconcile them through review-back, not through a push:\n", sep = "")
    for (p in head(cl$results_drift, 8L)) cat("   ", p, "\n", sep = "")
  }
  # Two ways to lose the column, and they send the operator to different places.
  # A NULL gst means git never answered -- a timeout, a credential prompt, git
  # absent from PATH. A non-zero status means git answered at once and refused,
  # and 128 in a project root means there is no repository here. Printing the
  # timeout wording for that second case is a false account: it sends someone
  # hunting a stalled process instead of noticing the tree has no history.
  if (!git_ok) {
    cat("\nNOTE: ",
        if (is.null(gst))
          "git did not answer within 10s"
        else
          paste0("git could not report status (exit ", gst_status,
                 if (identical(gst_status, 128L)) "; no repository in this root" else "",
                 ")"),
        " -- the committed/uncommitted\n      column reads \"unknown\".\n", sep = "")
    # Not a degraded reading, and worth saying so: a root with no history is the
    # strongest case of the thing the column exists to flag.
    if (!is.null(gst))
      cat("      That is the honest reading. git is not the safety net for these\n",
          "      bytes -- which is exactly what this column exists to tell you.\n", sep = "")
  }
  if (any(gitcol == "UNCOMMITTED"))
    cat("\nWARNING: ", sum(gitcol == "UNCOMMITTED"),
        " payload file(s) have uncommitted changes. Committing first keeps git\n",
        "         the safety net for the exact bytes you are about to move.\n", sep = "")

  cat("\nbundle_id ", bundle_id, "   -> ", bdir, "\n", sep = "")
  if (!is.null(sif))
    cat("container image ", sif, " (", file.info(sif)$size, " bytes)\n", sep = "")

  # T-50: with a mounted wharf, --pack writes straight into Bianca's wharf, so the
  # mount must be live first. Asked here, before anything in the wharf is read: on
  # a dead mount the checks below would be reading an empty local directory. The
  # dry run only says so -- it writes nothing, and seeing the payload needs no
  # mount.
  MOUNTED <- identical(.SC_CFG$wharf_local_mount, "yes")
  if (MOUNTED) {
    ms <- wharf_mount_state(.SC_CFG$wharf_local)
    if (!identical(ms$state, "live")) {
      if (pack) halt(wharf_mount_refusal(ms))
      cat("\nNOTE: ", wharf_mount_refusal(ms), "\n  --pack will HALT until it is.\n", sep = "")
    } else cat("\nwharf mount live: ", ms$detail, "\n", sep = "")
  }

  if (!pack) {
    cat("\nDRY RUN -- nothing written. Re-run with --pack.\n")
    return(invisible(list(bundle_id = bundle_id, placement = place, tombstones = tomb)))
  }

  # --- refuse to run into an existing or competing bundle ---------------------
  if (dir.exists(bdir))
    halt("bundle ", bdir, " already exists -- this exact change set is already packed. ",
         "Send it, or remove the directory if you are certain it was never sent.")
  existing <- if (dir.exists(WHARF)) list.dirs(WHARF, recursive = FALSE, full.names = FALSE) else character(0)
  # T-50: a .partial- directory is a pack that died before its last step. It was
  # never renamed to a bundle id, so move.sh (which globs only visible
  # directories) never saw it -- but it is in the way, and saying "unprocessed
  # bundle" about it would send the operator to Bianca to place something that
  # cannot be placed.
  stale <- existing[startsWith(existing, PARTIAL_PREFIX)]
  if (length(stale))
    halt("an unfinished pack left ", paste(file.path(WHARF, stale), collapse = ", "),
         ". It never became a bundle and move.sh cannot see it. Remove it, then pack again.")
  if (length(existing))
    halt(length(existing), " unprocessed bundle(s) already in ", WHARF, ": ",
         paste(existing, collapse = ", "),
         ". Spec sec 4: send and clear the oldest first -- one bundle in flight at a time.")

  # T-02: the sender's sync.conf hash, for the receiver's drift WARN (spec 5.5).
  # Computed before the bundle dir exists, so a hashing failure leaves no
  # half-built bundle behind that would block the next pack (spec 5.6).
  SYNC_CONF_HASH <- config_file_hash()
  sif_hash <- if (!is.null(sif)) content_hash(sif, "binary")

  # The image, if any, rides the payload's copy-and-verify loop.
  src  <- c(pay$path, sif)
  dsts <- c(flat, if (!is.null(sif)) SIF_NAME)
  modes <- c(pay$mode, if (!is.null(sif)) "binary")
  want <- c(pay$hash, sif_hash)

  # T-50: built under a hidden name, renamed to the bundle id last (see
  # PARTIAL_PREFIX). The rename is in the same directory, so on a mounted wharf
  # it is one SFTP rename on Bianca's side, not a second copy.
  pdir <- file.path(WHARF, paste0(PARTIAL_PREFIX, bundle_id))
  dir.create(pdir, recursive = TRUE, showWarnings = FALSE)
  ok <- TRUE
  for (i in seq_along(src)) {
    dst <- file.path(pdir, dsts[i])
    if (!file.copy(src[i], dst)) { ok <- FALSE; break }
    # Verify what landed in the wharf, by the row's mode. A bundle that is corrupt
    # on arrival is indistinguishable from tampering, and move.sh would HALT on it
    # after the operator has already spent the transfer.
    if (!identical(content_hash(dst, modes[i]), want[i])) { ok <- FALSE; break }
  }
  if (!ok) { unlink(pdir, recursive = TRUE); halt("payload copy/verify failed; bundle removed") }

  write_lf(place_txt, file.path(pdir, "PLACEMENT.tsv"))
  write_lf(c("path\told_hash\tmode",
             if (nrow(tomb)) paste(tomb$path, tomb$hash, tomb$mode, sep = "\t") else character(0)),
           file.path(pdir, "TOMBSTONES.tsv"))

  cand_epoch <- write_manifest(file.path(pdir, "MANIFEST_CANDIDATE.tsv"), merged,
                               prev_epoch = base$epoch)
  cand_hash  <- manifest_body_hash(merged)

  # A0's input: what the sender believed the shared baseline was. move.sh HALTs if
  # the receiver disagrees, because classifying against a stale baseline silently
  # mislabels a newer edit as drift.
  # T-12: the placer's source hash is computed once and shared between BUNDLE_META's
  # move_sh_hash and the copy check below -- hashing the same file twice bought
  # nothing. The bundle copy is verified against this value, taken just before
  # BUNDLE_META is written, not re-hashed at copy time.
  move_sh_hash <- content_hash(MOVE_SH, "text")
  meta <- c("key\tvalue",
            paste0("bundle_id\t", bundle_id),
            paste0("project\t", .SC_CFG$project),
            paste0("direction\tto_bianca"),
            # T-02: the sender's sync.conf hash (see the computation above). The
            # receiver WARNS on drift and never halts; "absent" is a value, so two
            # hosts that agree on having no file produce no WARN.
            paste0("sync_conf_hash\t", SYNC_CONF_HASH),
            paste0("base_epoch\t", base$epoch),
            paste0("base_content_hash\t", base$content_hash),
            paste0("candidate_epoch\t", cand_epoch),
            paste0("candidate_content_hash\t", cand_hash),
            paste0("n_payload\t", nrow(pay)),
            paste0("n_tombstones\t", nrow(tomb)),
            # Audit aid, NOT a check: move.sh cannot verify itself from a value it
            # carries in its own bundle. It answers "which placer ran" afterwards,
            # from archive/transfer_log/<bundle_id>/.
            paste0("move_sh_hash\t", move_sh_hash),
            # move.sh refuses a transfer.sif this row does not vouch for, and
            # this row without the file.
            if (!is.null(sif)) paste0("sif_hash\t", sif_hash))
  write_lf(meta, file.path(pdir, "BUNDLE_META.tsv"))

  # move.sh last, and verified: a bundle whose placer arrived corrupt is a bundle
  # that cannot be placed, and finding that out after the transfer is spent is the
  # expensive way to learn it. move.sh reads BUNDLE_META, so it is written first.
  if (!file.copy(MOVE_SH, file.path(pdir, "move.sh")) ||
      !identical(content_hash(file.path(pdir, "move.sh"), "text"), move_sh_hash)) {
    unlink(pdir, recursive = TRUE)
    halt("could not copy a verified ", MOVE_SH, " into the bundle; bundle removed")
  }

  if (!file.rename(pdir, bdir)) {
    unlink(pdir, recursive = TRUE)
    halt("could not rename ", pdir, " to ", bdir, "; bundle removed")
  }

  cat("\nPacked ", nrow(pay), " payload file(s) + ", nrow(tomb), " tombstone(s) into\n  ",
      bdir, "\n", sep = "")
  cat("Candidate manifest: epoch ", cand_epoch, "  ", cand_hash, "  (", nrow(merged), " rows; ",
      sum(!(.subtree_of(merged$path) %in% PUSH_DIRS)), " Bianca-owned rows preserved)\n", sep = "")
  cat("\nThe local baseline is UNCHANGED at epoch ", base$epoch,
      " -- it advances only when a later\nexchange observes that both hosts converged (spec sec 6).\n", sep = "")
  # The path printed here used to be THIS host's bundle dir, which on a receiver
  # whose wharf is somewhere else is simply wrong -- and it is the line people
  # copy. On Bianca the wharf is an absolute path on a different filesystem from
  # the project root, so a relative "wharf/to_bianca/..." cannot work there.
  #
  # The receiver's wharf is wharf_bianca in the SHARED sync.conf -- the same file
  # on both hosts -- and config.R has already expanded any {name} in it. When it
  # is still the built-in default there is nothing to expand, and saying so is the
  # difference between "not configured yet" and printing a path that looks real.
  WB <- .SC_CFG$wharf_bianca
  WB_DEFAULT <- identical(WB, .CFG_SPEC$wharf_bianca$default)
  WBP <- if (WB_DEFAULT) "<its wharf>" else WB
  # T-50: through a mount the bundle is already in Bianca's wharf. Telling the
  # operator to upload it would make a second copy appear beside the first, and
  # move.sh refuses to choose between two bundles.
  if (MOUNTED) {
    cat("\nALREADY IN BIANCA'S WHARF -- wharf_local is a mount of it (wharf_local_mount = yes),\n",
        "  so there is nothing to carry. Do not upload it as well.\n", sep = "")
  } else {
    cat("\nCARRY IT ACROSS -- transfer in BINARY mode.\n",
        "  Content identity is the raw bytes. An SFTP/FTP client in text or ASCII mode\n",
        "  rewrites line endings in flight, and every payload then fails its hash on\n",
        "  arrival. In WinSCP that is Options > Preferences > Transfer > Binary.\n",
        "  Upload the directory '", bundle_id, "' itself, so the receiver ends up with\n",
        "    ", WBP, "/to_bianca/", bundle_id, "/\n",
        "  and nothing loose at its wharf root.\n", sep = "")
  }
  # In the container (D36): the image this bundle carries, or the one installed.
  RUN <- paste0("apptainer exec -B /proj ",
                if (!is.null(sif)) paste0(WBP, "/to_bianca/", bundle_id, "/", SIF_NAME)
                else file.path(.SC_CFG$log_dir, SIF_NAME), " ")
  cat("\nThen on the RECEIVING host, from its project root:\n",
      "  ", RUN, "bash ", WBP, "/to_bianca/", bundle_id, "/move.sh            # dry run: validate + plan\n",
      "  ", RUN, "bash ", WBP, "/to_bianca/", bundle_id, "/move.sh --apply    # place\n", sep = "")
  if (WB_DEFAULT)
    cat("\n  <its wharf> is wharf_bianca in sync.conf -- still the default here, so set it before carrying.\n", sep = "")
  else
    cat("\n  This is wharf_bianca from sync.conf, the same file on both hosts.\n", sep = "")
  invisible(list(bundle_id = bundle_id, dir = bdir, placement = place, tombstones = tomb,
                 candidate_epoch = cand_epoch))
}

if (sys.nframe() == 0L || exists("PACK_RUN", inherits = TRUE)) pack_transfer()
