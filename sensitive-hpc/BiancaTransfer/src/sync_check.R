#!/usr/bin/env Rscript
# =============================================================================
# src/sync_check.R — verify tracked-tree parity between LOCAL and BIANCA.
# Base R only (must run under Rscript on Bianca). Retuned from the donor script
# per spec §12; hashing per §5/I7; path & run conventions per §14.
#
# USAGE (from the PROJECT ROOT — the dir that holds analysis/ src/ doc/):
#   Rscript src/sync_check.R write             # BIANCA ONLY -- enforced, see sc_write()
#   Rscript src/sync_check.R write --bootstrap # first baseline on a NEW sensitive host
#   Rscript src/sync_check.R write --allow-empty=results   # only if it truly is empty
#   Rscript src/sync_check.R write --repair                # only for an unreadable manifest
#   Rscript src/sync_check.R verify
#   Rscript src/sync_check.R verify --strict   # UNTRACKED becomes fatal too
#   Rscript src/sync_check.R history           # one line per archived epoch
#
# Windows, R not on PATH — resolve the newest install, do not hardcode a version:
#   Windows, R not on PATH:
#     "C:/Program Files/R/R-<newest>/bin/Rscript.exe" src/sync_check.R verify
#   macOS/Linux: Rscript is normally on PATH already.
#
# RStudio / dual mode (§14): SYNC_MODE <- "verify"; source("src/sync_check.R")
#   — quit() is called only when non-interactive, so a session is never killed.
#
# EXIT STATUS  0 = ok, 1 = fatal drift:
#   DENYLIST   always fatal — a model/data extension (spec §3) inside a tracked
#              directory, or recorded in the manifest. No override: move the file.
#   DIFFER     always fatal — content differs under the row's recorded hash mode.
#   MISSING    fatal only when its subtree is partly present (a partial sync);
#              a WHOLLY-ABSENT tracked subtree is INFO — that is the normal local
#              state before any review-back, since results/ is Bianca-owned.
#   UNTRACKED  fatal only under --strict.
# Size is never compared: content identity is hash-equality per mode alone (§5).
# =============================================================================

# --- locate the two utils --------------------------------------------------
# Probing beats deriving the dir from --file=: under `Rscript src/tests/run_tests.R`
# that would resolve to src/tests/ and fail. Candidates are tried in order.
.sc_source_utils <- function() {
  cand <- character(0)
  # 1. this file's own dir when source()d — R records it as `ofile` in source()'s
  #    frame. Covers `source(".../src/sync_check.R")` from any cwd (the RStudio
  #    dual-mode path, and pack_transfer.R sourcing this for its functions).
  for (i in rev(seq_len(sys.nframe()))) {
    of <- tryCatch(get("ofile", envir = sys.frame(i), inherits = FALSE),
                   error = function(e) NULL)
    if (is.character(of) && length(of) == 1L && nzchar(of)) {
      cand <- c(cand, dirname(of))
      break
    }
  }
  # 2. the dir of the script Rscript was invoked with.
  fa <- grep("^--file=", commandArgs(FALSE), value = TRUE)
  if (length(fa)) {
    d <- dirname(sub("^--file=", "", fa[1]))
    if (!is.na(d) && nzchar(d)) cand <- c(cand, d)
  }
  # 3. the conventional locations relative to the project root.
  cand <- c(cand, "src", ".")
  for (d in cand) {
    if (file.exists(file.path(d, "hash_util.R")) && file.exists(file.path(d, "manifest_io.R"))) {
      source(file.path(d, "hash_util.R"))
      source(file.path(d, "manifest_io.R"))
      return(invisible(d))
    }
  }
  stop("cannot find hash_util.R / manifest_io.R (looked in: ", paste(cand, collapse = ", "),
       ") — run sync_check.R from the project root")
}
if (!exists("content_hash") || !exists("read_manifest")) .sc_source_utils()

# The settings below are project facts, not code. They are read once here and
# exposed under the constant names the rest of the tooling already uses, so a
# second project changes sync.conf rather than editing shared modules -- which is
# how one project's exception becomes everyone's.
if (!exists("read_config")) {
  # Same probe order as .sc_source_utils(): this file's own dir when source()d
  # (which is how every caller reaches it), then the invoked script's dir, then
  # the conventional locations. Without the ofile probe, sourcing sync_check.R by
  # an absolute path from another working directory cannot find its own config.
  .cfg_cand <- character(0)
  for (.i in rev(seq_len(sys.nframe()))) {
    .of <- tryCatch(get("ofile", envir = sys.frame(.i), inherits = FALSE),
                    error = function(e) NULL)
    if (is.character(.of) && length(.of) == 1L && nzchar(.of)) {
      .cfg_cand <- c(.cfg_cand, dirname(.of)); break
    }
  }
  .fa <- grep("^--file=", commandArgs(FALSE), value = TRUE)
  if (length(.fa)) .cfg_cand <- c(.cfg_cand, dirname(sub("^--file=", "", .fa[1])))
  .cfg_cand <- c(.cfg_cand, "src", ".")
  for (.d in .cfg_cand)
    if (!exists("read_config") && file.exists(file.path(.d, "config.R")))
      source(file.path(.d, "config.R"))
  if (!exists("read_config"))
    stop("sync_check.R needs config.R beside it and cannot find it (looked in: ",
         paste(unique(.cfg_cand), collapse = ", "), ")")
}
.SC_CFG <- read_config()

# Where this file's siblings live, resolved NOW and stored ABSOLUTE.
#
# Both halves matter. `ofile` exists only inside source()'s own frame, so the
# probe every other resolver here uses cannot be re-run later from inside a
# function -- by then the frame is gone. And the value must be absolute because
# the cwd legitimately changes afterwards: the test suite sources this file at the
# project root and then setwd()s into a fake tree, and a stored "src" would
# resolve against the wrong root.
#
# Used by .sc_load_name_gate() below. Kept deliberately narrow -- this is not a
# general dependency mechanism, it is one lazily-loaded gate.
.SC_TOOLDIR <- local({
  cand <- character(0)
  for (i in rev(seq_len(sys.nframe()))) {
    of <- tryCatch(get("ofile", envir = sys.frame(i), inherits = FALSE),
                   error = function(e) NULL)
    if (is.character(of) && length(of) == 1L && nzchar(of)) { cand <- c(cand, dirname(of)); break }
  }
  fa <- grep("^--file=", commandArgs(FALSE), value = TRUE)
  if (length(fa)) cand <- c(cand, dirname(sub("^--file=", "", fa[1])))
  cand <- c(cand, "src", ".")
  hit <- NULL
  for (d in cand)
    if (is.null(hit) && file.exists(file.path(d, "name_gate.R")) &&
        file.exists(file.path(d, "overrides.R"))) hit <- d
  if (is.null(hit)) NA_character_ else normalizePath(hit, winslash = "/", mustWork = FALSE)
})

# --- what is tracked -------------------------------------------------------
TRACK_DIRS <- .SC_CFG$track_dirs
MANIFEST   <- .SC_CFG$manifest
ARCHIVE    <- .SC_CFG$archive_dir

# spec sec 3: extensions that must never appear in a TRACKED directory. These are
# model fits and raw/derived data -- the things a bundle must never carry (I5).
# Matched on the basename so a compression suffix cannot slip one past
# (foo.fastq.gz, model.rds.gz), and case-insensitively (.RData vs .rdata).
#
# ORDERING NOTE: this gate could not be added before the GDPR routing. Until
# ROUTING_MOVES_1.tsv moved the 206 fits out of results/, it would have refused
# every write and blocked Phase 0 and Phase 1 outright. Added after routing, it
# makes the mistake unrepeatable instead of merely unreported.
# Built from sync.conf's deny_ext. config.R requires each entry to be alphanumeric,
# so there is nothing to escape here -- a "." or "*" in an extension would be a
# regex metacharacter that silently widens or narrows the gate, and it is refused
# at parse time instead.
DENY_RE <- paste0("[.](", paste(.SC_CFG$deny_ext, collapse = "|"),
                  ")([.](gz|bz2|xz|zip))?$")
.denylisted <- function(paths) grepl(DENY_RE, basename(paths), ignore.case = TRUE)

# --- who may author a baseline (I11) ----------------------------------------
# The manifest is the SHARED identity of the tracked tree, and its epoch is a
# single counter. If both hosts write, both produce an "epoch N" with different
# content, and every later exchange compares against a fiction. Bianca authors;
# local consumes.
#
# The discriminator is ownership of the sensitive tree, not a hostname and not a
# marker file. A hostname is brittle, and a marker file is worse than useless
# here: it would be copied by the very wholesale rsync it is meant to protect
# against. results_sensitive/ cannot be copied to local -- keeping it off local is
# the entire point of Plan 3 -- so "holds the sensitive tree" is a property that
# tracks the real role and cannot travel by accident.
#
# Non-EMPTY, not merely present: 03_extract_clinical.R calls dir.create() on
# results_sensitive/export/, so simply running an analysis script locally
# would otherwise confer authorship.
SENS_DIR <- .SC_CFG$sensitive_dir

# sensitive_dir is a LIST (2026-09-04), so the role is "ANY of these trees holds
# something", not "the first one does". A project legitimately keeps raw data in
# one tree and individual-level derived output in another, and either alone makes
# this the host that must not send.
sens_trees_holding <- function(dirs = SENS_DIR)
  dirs[vapply(dirs, function(d)
    dir.exists(d) &&
      length(list.files(d, recursive = TRUE, all.files = TRUE, no.. = TRUE)) > 0L,
    logical(1), USE.NAMES = FALSE)]

# One phrase, so the three places that report this state -- write, postrun --pack
# and preflight -- cannot describe it differently.
sens_state <- function(dirs = SENS_DIR) {
  held <- sens_trees_holding(dirs)
  if (length(held)) return(paste0(paste(held, collapse = ", "), " non-empty"))
  paste(vapply(dirs, function(d)
    paste0(d, if (dir.exists(d)) "/ is empty" else "/ is absent"),
    character(1), USE.NAMES = FALSE), collapse = ", ")
}

.assert_baseline_author <- function(bootstrap = FALSE) {
  if (isTRUE(bootstrap)) return(invisible(TRUE))
  if (!length(sens_trees_holding())) {
    stop("refusing to write a baseline on this host: ", sens_state(),
         ", so this is not the host that owns the sensitive tree (spec sec 2: Bianca ",
         "authors the baseline, local verifies against it). Two hosts writing ",
         "produces two different manifests both claiming the same epoch, and every ",
         "later exchange compares against a fiction. Run `verify` here instead. ",
         "If this really is a first baseline on a new sensitive host, say so ",
         "explicitly: --bootstrap")
  }
  invisible(TRUE)
}
EXCLUDE    <- c(MANIFEST)          # the manifest never tracks itself
EXCLUDE_DIRS <- c(ARCHIVE)         # ...nor does its own history

# Dirs that must exist for this to be the project root. results/ is deliberately
# NOT here: spec §12 makes a wholly-absent results/ a legitimate local state, so
# requiring it would contradict the absent-subtree rule this script implements.
# (§14's stopifnot(analysis, results) governs the analysis/ scripts, which do
# write into results/; this tool must stay runnable when results/ is absent.)
ROOT_DIRS <- .SC_CFG$push_dirs

.assert_root <- function() {
  ok <- vapply(ROOT_DIRS, dir.exists, logical(1), USE.NAMES = FALSE)
  if (!all(ok)) {
    stop("not at the project root: missing ", paste(ROOT_DIRS[!ok], collapse = ", "),
         " (cwd = ", getwd(), ") — cd to the dir that holds analysis/ src/ doc/")
  }
  invisible(TRUE)
}

.subtree_of <- function(p) sub("/.*$", "", p)

# Hidden files are not listed (list.files default): editor and host state such as
# .Rhistory or .Rproj.user must never enter the tracked set.
list_tracked <- function() {
  .assert_root()
  fs <- character(0)
  for (d in TRACK_DIRS) {
    if (dir.exists(d)) {
      rel <- list.files(d, recursive = TRUE, full.names = FALSE)
      if (length(rel)) fs <- c(fs, file.path(d, rel))
    }
  }
  fs <- unique(fs[!(fs %in% EXCLUDE)])
  # Prefix exclusion, not an exact-path list: the archive gains a file per epoch,
  # and doc/ is a TRACK_DIR, so without this every exchange would enlarge the
  # tracked set with the record of the previous exchange.
  for (d in EXCLUDE_DIRS) fs <- fs[!startsWith(fs, paste0(d, "/"))]
  # Fail at the source, so the operator sees the offending filename rather than a
  # downstream hash error. Same rule as the serialiser uses (manifest_io.R).
  assert_portable_paths(fs)
  c_sort(fs)
}

snapshot_rows <- function(files = list_tracked()) {
  if (!length(files)) return(empty_manifest_rows())
  modes <- vapply(files, hash_mode, character(1), USE.NAMES = FALSE)
  data.frame(
    path = files,
    mode = modes,
    hash = vapply(seq_along(files), function(i) content_hash(files[i], modes[i]),
                  character(1), USE.NAMES = FALSE),
    size = vapply(files, function(f) as.integer(file.info(f)$size), integer(1), USE.NAMES = FALSE),
    stringsAsFactors = FALSE, row.names = NULL)
}

# --- write: BIANCA / bootstrap only ----------------------------------------
# On local this would drop Bianca-owned results/ rows, so local manifest updates
# go only through pack_transfer.R (Plan 2), which is merge-preserving. Two guards:
#   refuse — a tracked dir that has rows in the prior manifest is absent here;
#   warn   — the dir is present but some of its baseline rows are not (a partial
#            local mirror; the dir-level rule cannot see this case).
# Preserve the manifest being replaced as doc/manifest_archive/FILE_MANIFEST_epochN.tsv.
# Costs a few KB per exchange; buys the ability to answer "what was in the baseline
# at epoch N", which nothing else on either host can answer.
archive_manifest <- function(path = MANIFEST, epoch = NA_integer_) {
  if (!file.exists(path)) return(invisible(NULL))          # nothing to keep
  if (length(epoch) != 1L || is.na(epoch) || epoch < 1L) return(invisible(NULL))
  dir.create(ARCHIVE, recursive = TRUE, showWarnings = FALSE)
  dest <- file.path(ARCHIVE, sprintf("FILE_MANIFEST_epoch%d.tsv", epoch))
  if (file.exists(dest)) {
    # Two different manifests claiming the same epoch means the epoch counter was
    # reset or a manifest was hand-edited. Keep the first; that is the one other
    # hosts may already have synced against.
    if (!identical(content_hash(dest), content_hash(path)))
      warning("archive for epoch ", epoch, " exists and DIFFERS from the manifest being ",
              "replaced (kept the existing archive): ", dest, call. = FALSE)
    return(invisible(dest))
  }
  if (!file.copy(path, dest) || !identical(content_hash(dest), content_hash(path))) {
    unlink(dest)
    stop("could not archive the outgoing manifest to ", dest,
         " -- refusing to replace a baseline that cannot be preserved")
  }
  invisible(dest)
}

# One line per archived epoch, derived from the archives themselves. Deliberately
# NOT a separate ledger file: a ledger can drift from the thing it describes.
sc_history <- function() {
  fs <- if (dir.exists(ARCHIVE))
    c_sort(list.files(ARCHIVE, pattern = "^FILE_MANIFEST_epoch[0-9]+[.]tsv$",
                      full.names = TRUE)) else character(0)
  cur <- if (file.exists(MANIFEST)) MANIFEST else character(0)
  all <- c(fs, cur)
  if (!length(all)) { cat("no manifest history yet
"); return(invisible(NULL)) }
  for (f in all) {
    m <- try(read_manifest(f), silent = TRUE)
    if (inherits(m, "try-error")) { cat(sprintf("  %-44s UNREADABLE
", f)); next }
    comp <- vapply(TRACK_DIRS, function(d) sum(.subtree_of(m$rows$path) == d), integer(1))
    cat(sprintf("  epoch %-4d %s  %4d files (%s)%s
", m$epoch, m$content_hash, nrow(m$rows),
                paste(TRACK_DIRS, comp, collapse = ", "),
                if (identical(f, cur)) "   <- current" else ""))
  }
  invisible(all)
}

# --- the write-side name gate (added 2026-09-04) ------------------------------
# THE MANIFEST IS THE THING THAT CROSSES. It travels inside every review bundle
# as MANIFEST_BIANCA.tsv, so a disclosive path recorded in it is precisely the I5
# metadata leak the sec 13 gate exists to prevent -- "a name discloses through
# manifests, journals and a wharf listing even when the file is not bundled".
# write is where that path is first written down, so write is where to refuse.
#
# It also removes a demonstrated deadlock. Before this, an M1 path reached the
# baseline unchallenged and then aborted BOTH legs: postrun.R asserts the gate
# over base$rows$path, where an override can no longer reach it because it is not
# ahead of the baseline, and pack_transfer.R asserts over the baseline's non-push
# subtrees passing no exempt at all. The tool then printed a paste-ready override
# row that does not work, and reported it as STALE on the next run.
#
# LOADED LAZILY, ON THIS PATH ONLY. verify, history and stage_review.R (which
# sources this file) gain no dependency on doc/identifiers.tsv being present or
# parseable -- on a consumer host that file is legitimately empty, and a verify
# that started failing because a policy file was malformed would be a new way to
# strand the host that is supposed to be the safe one.
#
# RE-SOURCED EVERY CALL, deliberately: name_gate.R resolves the shapes at SOURCE
# time from a path relative to the cwd, so a session that baselines one project
# and then another would otherwise gate the second with the first one's shapes.
.sc_load_name_gate <- function() {
  if (is.na(.SC_TOOLDIR))
    stop("cannot find name_gate.R / overrides.R beside sync_check.R, so the write-side ",
         "name gate cannot run. Refusing to write a baseline that has not been gated.")
  source(file.path(.SC_TOOLDIR, "name_gate.R"))
  source(file.path(.SC_TOOLDIR, "overrides.R"))
  invisible(TRUE)
}

.sc_assert_name_gate <- function(rows, manifest = MANIFEST) {
  .sc_load_name_gate()

  # UNCONFIGURED M1 warns rather than refuses. Every new project starts in that
  # state -- doc/identifiers.tsv ships empty on purpose (D9) -- and one that could
  # not author a first baseline until it had written its shapes would be a tool
  # that cannot be adopted. Same posture as pack_transfer.R, and unlike postrun.R,
  # which is the outbound leg and refuses.
  if (!name_gate_configured())
    warning(name_gate_config_note(),
            " The baseline written here has NOT been checked against any identifier ",
            "shape. That is survivable inbound; fill the file in before anything ",
            "leaves this host.", call. = FALSE)

  g <- name_gate(rows$path)
  if (!isTRUE(g$halt)) return(invisible(TRUE))

  hashes <- as.list(setNames(rows$hash, rows$path))
  released <- ng_released(g$findings, hashes)
  held <- setdiff(unique(g$findings$path), released)
  if (!length(held)) return(invisible(TRUE))

  f <- g$findings[g$findings$path %in% held, , drop = FALSE]
  stop("refusing to write ", manifest, ": ", length(held),
       " tracked path(s) fail the sec 13 name gate:\n",
       paste(sprintf("  %-52s %-18s %s", f$path, f$rule, f$why), collapse = "\n"),
       "\nThe baseline travels: it is copied into every review bundle as ",
       "MANIFEST_BIANCA.tsv, so a name recorded here leaves this host even when the ",
       "file itself never does.",
       "\n\nRENAME the file, or route it out of the tracked tree -- sensitive_dir (",
       paste(SENS_DIR, collapse = ", "), ") sits outside it and is where ",
       "individual-level output belongs. Renaming is the remedy that works; an ",
       "override is for a reviewed FALSE POSITIVE, and it must name the exact path, ",
       "the exact rule and the file's current hash.",
       call. = FALSE)
}

sc_write <- function(manifest = MANIFEST, allow_empty = character(0), repair = FALSE,
                     bootstrap = FALSE) {
  .assert_baseline_author(bootstrap)
  .assert_root()

  # Read the header leniently so a corrupt body does not block re-issuing the very
  # file that is corrupt: read_manifest() HALTs on a header/body mismatch, and
  # sc_write is the only tool that can produce a good replacement. The epoch still
  # advances monotonically, which A0 depends on.
  prev_hdr <- read_manifest_header(manifest)
  if (is.na(prev_hdr$epoch)) {
    stop("refusing to write ", manifest, ": it exists but has no usable '# epoch=' header",
         " — move it aside deliberately, then re-run to bootstrap at epoch 1")
  }
  prev_rows <- tryCatch(read_manifest(manifest)$rows, error = function(e) {
    structure(list(msg = conditionMessage(e)), class = "sc_unreadable")
  })
  # An unreadable prior manifest means membership continuity is UNKNOWN — it does
  # NOT mean there were no rows. Substituting an empty set made setdiff() find
  # nothing dropped, so a corrupt manifest plus a partial tree published a valid
  # baseline that had silently forgotten files. Ordinary write must refuse; only an
  # explicit repair may proceed, and it keeps the corrupt file for recovery.
  if (inherits(prev_rows, "sc_unreadable")) {
    if (!isTRUE(repair)) {
      stop("refusing to write ", manifest, ": the existing manifest is unreadable (",
           prev_rows$msg, "). Membership continuity cannot be checked against it, so an",
           " ordinary write could drop rows without noticing. Re-run with --repair to",
           " re-issue deliberately.")
    }
    kept <- paste0(dirname(manifest), "/.", basename(manifest), ".corrupt")
    file.copy(manifest, kept, overwrite = TRUE)
    warning("REPAIR: ", manifest, " was unreadable (", prev_rows$msg, "). Re-issuing at epoch ",
            prev_hdr$epoch + 1L, " from the current tree. Membership continuity is UNKNOWN —",
            " rows present in the old baseline but absent here cannot be detected. The old",
            " file is kept at ", kept, ".", call. = FALSE)
    prev_rows <- NULL
  } else if (isTRUE(repair)) {
    stop("refusing to repair ", manifest, ": it reads cleanly, so there is nothing to repair.",
         " Run an ordinary write.")
  }
  prev <- list(epoch = prev_hdr$epoch,
               rows = if (is.null(prev_rows)) empty_manifest_rows() else prev_rows,
               continuity_known = !is.null(prev_rows))

  # Full-dir assertion (§12): EVERY tracked dir must exist to write a baseline.
  # Checking only dirs that had rows in the prior manifest is inert at bootstrap —
  # the one write Phase 0 performs — so a Bianca whose results/ was unmounted or
  # not yet created would install an authoritative epoch-1 baseline with zero
  # results/ rows, and the drift audit would then read clean exactly where it is
  # blind. write is Bianca-only, where all four dirs exist, so requiring all four
  # costs nothing legitimate. verify stays tolerant: there a wholly-absent subtree
  # is INFO, which is the normal local state.
  missing_dirs <- TRACK_DIRS[!vapply(TRACK_DIRS, dir.exists, logical(1), USE.NAMES = FALSE)]
  if (length(missing_dirs)) {
    had_rows <- intersect(missing_dirs, unique(.subtree_of(prev$rows$path)))
    stop("refusing to write ", manifest, ": tracked dir(s) absent on this host: ",
         paste(missing_dirs, collapse = ", "),
         if (length(had_rows)) paste0(" (and ", paste(had_rows, collapse = ", "),
                                      " has rows in the prior manifest)") else "",
         " — write is Bianca/bootstrap-only and a truncated manifest must never ",
         "overwrite the baseline (spec §12)")
  }

  # Fail before hashing: the denylist is a basename pattern, so it can be
  # checked on the tracked paths without hashing anything, and the remedy
  # (move the files) is the same whether one file or two hundred are involved.
  # Moved here from after the snapshot (T-11): a denylisted large file is now
  # refused without being hashed -- per-byte work on big files, HANDOVER 7e.
  # snapshot_rows(pre) reuses this exact list, so the denylist checks the very
  # files that get written to the manifest.
  pre <- list_tracked()
  deny <- pre[.denylisted(pre)]
  if (length(deny)) {
    stop("refusing to write ", manifest, ": ", length(deny),
         " file(s) with a denylisted extension are inside the tracked tree (spec sec 3): ",
         paste(head(deny, 8L), collapse = ", "), if (length(deny) > 8L) ", ..." else "",
         ". These are model/data artefacts and belong under one of this project's ",
         "sensitive trees (sensitive_dir = ", paste(SENS_DIR, collapse = " "), "). ",
         "There is deliberately no override -- move them there and re-run.")
  }
  rows <- snapshot_rows(pre)
  if (!nrow(rows)) stop("refusing to write ", manifest, ": no tracked files found (wrong cwd?)")

  # dir.exists() above is only an F_OK test, and the failure it is meant to catch —
  # an unmounted results/ — leaves the mountpoint behind as an existing EMPTY dir on
  # Linux. An aborted rsync or a job that has not run yet look the same.
  #
  # But "empty" is not itself the alarm: a young project legitimately has an empty
  # doc/ for weeks. The alarm is the TRANSITION — a subtree that the last baseline
  # says had files and that now has none. That is what an unmounted or half-copied
  # subtree looks like, and it cannot be confused with "nothing written here yet".
  empty_now <- setdiff(TRACK_DIRS, unique(.subtree_of(rows$path)))
  lost <- intersect(empty_now, unique(.subtree_of(prev$rows$path)))
  if (length(lost)) {
    n <- sum(.subtree_of(prev$rows$path) %in% lost)
    stop("refusing to write ", manifest, ": tracked dir(s) the prior baseline populated are ",
         "empty now: ", paste(lost, collapse = ", "), " (", n, " row(s) would be dropped)",
         " — an unmounted, half-copied or deleted subtree looks exactly like this.",
         " --allow-empty does not apply here: files that existed and are now gone are a",
         " deletion, not an empty subtree.")
  }

  # With no trustworthy prior baseline there is no transition to detect, and an empty
  # subtree is genuinely ambiguous — a new project and an unmounted disk look the same.
  # That is the one case where the operator has to say which it is. It happens once.
  if (identical(prev$epoch, 0L) || !isTRUE(prev$continuity_known)) {
    unknown <- setdiff(empty_now, allow_empty)
    if (length(unknown)) {
      stop("refusing to write ", manifest, ": ",
           if (identical(prev$epoch, 0L)) "this is the first baseline" else
             "the prior baseline is unreadable",
           ", so there is no history to compare against, and an empty tracked dir could",
           " equally be a subtree nothing has been written to yet or one that failed to",
           " mount: ", paste(unknown, collapse = ", "),
           ". If they really are empty, say so once: --allow-empty=",
           paste(unknown, collapse = ","))
    }
  }

  .sc_assert_name_gate(rows, manifest)

  dropped <- setdiff(prev$rows$path, rows$path)
  if (length(dropped)) {
    shown <- dropped[seq_len(min(5L, length(dropped)))]
    warning("write is dropping ", length(dropped), " baseline row(s) absent on this host: ",
            paste(shown, collapse = ", "), if (length(dropped) > 5L) ", ..." else "",
            " — is this really Bianca? (spec §12)", call. = FALSE)
  }

  # Keep the outgoing baseline before write_manifest() renames over it. The
  # manifest is the ONLY record that a file was ever in the baseline -- it is
  # gitignored, so git does not have this history, and epoch 1 was already lost
  # this way once. Copy first, verify, and never overwrite an existing archive.
  archive_manifest(manifest, prev$epoch)

  epoch <- write_manifest(manifest, rows, prev_epoch = prev$epoch)
  # Report the per-subtree composition, so a baseline blind to a subtree cannot
  # print a line indistinguishable from a good one and the runbook has something
  # checkable to compare against.
  comp <- vapply(TRACK_DIRS, function(d) sum(.subtree_of(rows$path) == d), integer(1))
  cat(sprintf("Wrote %s: %d files (%s), epoch %d, content_hash %s\n",
              manifest, nrow(rows),
              paste(TRACK_DIRS, comp, collapse = ", "), epoch, manifest_body_hash(rows)))
  invisible(epoch)
}

# --- verify ----------------------------------------------------------------
# A row counts as DIFFER when the hash differs OR the recorded mode differs from
# this host's classification: the two hashes are then not comparable at all, and a
# mode disagreement means the hosts run different hash_util.R versions (itself a
# tracked file, so it will show up as DIFFER too). Never a silent pass.
sc_verify <- function(manifest = MANIFEST, strict = FALSE) {
  .assert_root()
  if (!file.exists(manifest)) {
    stop("manifest not found: ", manifest,
         " — bootstrap it on Bianca (`Rscript src/sync_check.R write`) and bring it here")
  }
  man <- read_manifest(manifest)
  cur <- snapshot_rows()

  mi <- match(cur$path, man$rows$path)
  ci <- match(man$rows$path, cur$path)
  extra <- c_sort(cur$path[is.na(mi)])
  miss  <- c_sort(man$rows$path[is.na(ci)])

  both <- which(!is.na(mi))
  same <- man$rows$hash[mi[both]] == cur$hash[both] & man$rows$mode[mi[both]] == cur$mode[both]
  same[is.na(same)] <- FALSE
  diff <- c_sort(cur$path[both][!same])

  # "Wholly absent" means the DIRECTORY is not here — not merely that it holds no
  # tracked file. Keyed on the row count instead, an analysis/ whose every file was
  # destroyed (a wrong-way rsync --delete, a botched restore) looks like an absent
  # subtree, so all of its MISSING rows turn non-fatal and a catastrophic loss
  # reports exit 0. The §12 case this exemption exists for — local has not pulled
  # Bianca-owned results/ — is a dir that genuinely is not there.
  miss_sub <- unique(.subtree_of(miss))
  absent_subtrees <- c_sort(miss_sub[!vapply(miss_sub, dir.exists, logical(1), USE.NAMES = FALSE)])

  # write() refuses to CREATE such a baseline, but one made before this gate existed,
  # or edited by hand, would otherwise verify clean and go on to be bundled. Check
  # both the tracked tree and the manifest's own rows.
  deny <- c_sort(unique(c(cur$path[.denylisted(cur$path)],
                          man$rows$path[.denylisted(man$rows$path)])))

  # A tracked subtree this host does not PUSH is authored by the OTHER host, and on
  # a host that does not own the sensitive tree it can legitimately hold a SUBSET.
  # The outbound gate withholds: local receives only what passed it, so every
  # withheld result is a baseline row local will never have. Before D21 this could
  # not arise -- stage_review wrote nothing to the tracked tree, so results/ was
  # WHOLLY absent and the rule above covered it. Now that --apply places what came
  # back, results/ on local is present-but-partial, which that rule cannot see.
  #
  # Scoped as tightly as it goes, because the hazard the absent-dir rule guards
  # against is exactly the one being reopened: a subtree emptied by a wrong-way
  # rsync must stay fatal. So this applies ONLY to non-push subtrees, and ONLY on a
  # consumer. On the sensitive-tree owner, where results/ is authored, every
  # missing row stays fatal.
  foreign_subtrees <- if (length(sens_trees_holding())) character(0)
                      else c_sort(setdiff(TRACK_DIRS, .SC_CFG$push_dirs))

  list(diff = diff, miss = miss, extra = extra, absent_subtrees = absent_subtrees,
       foreign_subtrees = foreign_subtrees, deny = deny)
}

.fatal_miss <- function(v)
  v$miss[!(.subtree_of(v$miss) %in% c(v$absent_subtrees, v$foreign_subtrees))]

sc_exit_code <- function(v, strict = FALSE) {
  fatal_miss <- .fatal_miss(v)
  as.integer(length(v$diff) > 0L || length(fatal_miss) > 0L || length(v$deny) > 0L ||
             (isTRUE(strict) && length(v$extra) > 0L))
}

.report <- function(v, strict = FALSE) {
  fatal_miss <- .fatal_miss(v)
  cat(sprintf("DIFFER: %d   MISSING: %d (%d fatal)   UNTRACKED: %d   DENYLIST: %d%s\n",
              length(v$diff), length(v$miss), length(fatal_miss), length(v$extra),
              length(v$deny), if (strict) "  [--strict]" else ""))
  if (length(v$absent_subtrees)) {
    cat("INFO: tracked subtree(s) wholly absent here (not a failure): ",
        paste(v$absent_subtrees, collapse = ", "), "\n", sep = "")
  }
  if (length(v$foreign_subtrees)) {
    cat("INFO: subtree(s) the other host authors, so this one may hold a subset: ",
        paste(v$foreign_subtrees, collapse = ", "),
        "\n      (a file withheld by the outbound gate is a baseline row that",
        " never arrives here)\n", sep = "")
  }
  for (p in v$deny)  cat("  ! DENYLIST  ", p, "   (spec sec 3: must not be tracked)\n", sep = "")
  for (p in v$diff)  cat("  ~ DIFFER    ", p, "\n", sep = "")
  for (p in v$miss)  cat("  - MISSING   ", p, if (p %in% fatal_miss) "" else "  (not this host's to hold, INFO)", "\n", sep = "")
  for (p in v$extra) cat("  + UNTRACKED ", p, "\n", sep = "")
  if (!length(v$diff) && !length(fatal_miss) && !length(v$deny) &&
      !(strict && length(v$extra))) {
    cat("OK: every tracked file matches the manifest.\n")
  }
  invisible(NULL)
}

# --- CLI -------------------------------------------------------------------
.sc_cli <- function(args = commandArgs(trailingOnly = TRUE)) {
  mode <- if (exists("SYNC_MODE", inherits = TRUE)) get("SYNC_MODE", inherits = TRUE)
          else if (length(args)) args[1] else "verify"
  strict <- "--strict" %in% args
  ae <- grep("^--allow-empty=", args, value = TRUE)
  allow_empty <- character(0)
  if (length(ae)) {
    allow_empty <- trimws(strsplit(sub("^--allow-empty=", "", ae[1]), ",", fixed = TRUE)[[1]])
    allow_empty <- allow_empty[nzchar(allow_empty)]
  }
  if (identical(mode, "write")) {
    sc_write(allow_empty = allow_empty, repair = "--repair" %in% args,
             bootstrap = "--bootstrap" %in% args)
    invisible(0L)
  } else if (identical(mode, "history")) {
    sc_history()
    invisible(0L)
  } else if (identical(mode, "verify")) {
    v <- sc_verify(strict = strict)
    .report(v, strict)
    st <- sc_exit_code(v, strict)
    if (!interactive()) quit(save = "no", status = st)
    invisible(st)
  } else {
    stop("unknown mode: '", mode, "' (use 'write', 'verify' or 'history')")
  }
}

# Run the CLI when executed (Rscript: top level, sys.nframe() == 0) or when a
# SYNC_MODE was set for the RStudio path. Sourcing the file for its functions —
# which every test and pack_transfer.R does — must never execute anything.
if (sys.nframe() == 0L || exists("SYNC_MODE", inherits = TRUE)) .sc_cli()
