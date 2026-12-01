# =============================================================================
# src/config.R — read sync.conf. The R half of a two-language parser pair.
#
# The bash half is src/config.sh, and the two MUST agree about every line of
# every config file. That is the same class of requirement as R and bash agreeing
# about hashes -- but it is NOT checked the same way, and the difference matters.
#
# Hash agreement is re-checked on EVERY host, by preflight.R, because the sha256
# tool is discovered per host and two hosts can genuinely differ. Parser
# agreement is checked only in the suite -- src/tests/test_config.R parses one
# file with both and compares key for key -- because config.R and config.sh both
# live in src/, travel in the same bundle, and therefore cannot diverge between
# hosts the way two sha256 implementations can. preflight.R reads the config with
# R alone and reports which source is in force; it does not re-parse it with
# bash. This header claimed otherwise until 2026-09-07.
#
# Format (kept minimal precisely so two parsers cannot drift):
#   * first non-blank character '#'  -> comment line. No inline comments.
#   * key = value                    -> key is [a-z_][a-z0-9_]*, value is
#                                       everything after the FIRST '=', trimmed.
#   * lists are whitespace-separated. No quoting, no escapes, no substitution.
#   * unknown key -> ERROR. A typo in a setting that governs what leaves a secure
#     environment must not be a silent no-op.
#   * a RETIRED key -> the whole file is refused, naming every retired line
#     (T-02, spec 5.2). The old per-host layout is replaced file for file, not
#     line for line: see .CFG_RETIRED below.
#
# Absent sync.conf is not an error: the defaults below are this project's current
# behaviour, so the tooling keeps working on a host that has not been configured
# yet. Preflight reports which of the two is in force.
# =============================================================================

CONFIG_FILE <- "sync.conf"

# Every recognised key, its default, and how to read it. Adding a setting means
# adding a row here, which is also where the bash side gets its key list from --
# see src/config.sh's SYNC_KEYS, which must list the same names.
.CFG_SPEC <- list(
  project          = list(type = "chr",  default = "unnamed"),
  # --- who and where, for building paths without repeating yourself -----------
  # These four exist so that moving a project between hosts, users or NAISS
  # allocations is an edit to a few lines rather than to every path below.
  # uppmax_user and naiss_project are substituted into the scalar settings by
  # {name}; see .cfg_expand(). wd_local and wd_bianca are labels, one per host,
  # that preflight checks against the directory you are standing in.
  #
  # NOTE: the project ROOT is deliberately NOT one of these. move.sh has to know
  # the root in order to FIND sync.conf, so a root defined inside sync.conf would
  # be circular. The root is where you are (or --root=), and the wd labels are
  # checked against it by preflight.
  uppmax_user      = list(type = "chr",  default = ""),
  naiss_project    = list(type = "chr",  default = ""),
  wd_local         = list(type = "chr",  default = ""),
  wd_bianca        = list(type = "chr",  default = ""),
  track_dirs       = list(type = "list", default = c("analysis", "src", "doc", "results")),
  push_dirs        = list(type = "list", default = c("analysis", "src", "doc")),
  # A LIST, and defaulting to data_raw rather than results_sensitive. Both parts
  # were changed on 2026-09-04 for one reason: the HOST ROLE keys on this setting,
  # and keying it on a single conventional directory name confused "the tree we
  # happen to call sensitive" with the property that actually matters -- this host
  # holds data that must not leave.
  #
  # A project that keeps raw data in data_raw/ and emits only aggregates into
  # results/ has an empty results_sensitive/ for ever. `sync_check.R write` has a
  # --bootstrap escape; `postrun.R --pack` has NONE, so it would refuse for ever on
  # a host that plainly holds regulated data. And raw data is the tree every
  # project has, whereas results_sensitive/ is a convention this tool invented --
  # so it was also the wrong thing to make the default.
  #
  # THE COST, STATED: data_raw is a generic name, far likelier to exist by accident
  # on a workstation than results_sensitive is, so a consumer host with anything in
  # data_raw/ now claims to own the sensitive tree. preflight.R prints the resolved
  # role and the whole list; there is no default that is both useful and incapable
  # of a false positive.
  #
  # As a list it is no longer subject to {name} substitution -- same as track_dirs
  # and push_dirs, and CFG_SCALARS in config.sh drops it for the same reason.
  sensitive_dir    = list(type = "list", default = "data_raw"),
  # One wharf key per host: pack_transfer.R and stage_review.R read wharf_local,
  # postrun.R and move.sh read wharf_bianca. Both default to the same word, so a
  # host with no config behaves exactly as it did under the single key.
  wharf_local      = list(type = "chr",  default = "wharf"),
  wharf_bianca     = list(type = "chr",  default = "wharf"),
  # T-50: "yes" says wharf_local is a MOUNT of Bianca's wharf (sshfs to
  # bianca-sftp), so the workstation packs straight into Bianca's wharf and reads
  # review bundles straight out of it, with no hand carry either way. It also
  # makes pack_transfer.R --pack, stage_review.R and preflight.R refuse until the
  # mount is live: an unmounted mount point is an ordinary empty local directory,
  # and a bundle packed into it never reaches Bianca. Read only by the workstation
  # tools and by postrun.R's closing message; move.sh never looks at it.
  wharf_local_mount = list(type = "chr", default = "no"),
  manifest         = list(type = "chr",  default = "doc/FILE_MANIFEST.tsv"),
  archive_dir      = list(type = "chr",  default = "doc/manifest_archive"),
  log_dir          = list(type = "chr",  default = "archive/transfer_log"),
  incoming_dir     = list(type = "chr",  default = "archive/review_incoming"),
  overrides        = list(type = "chr",  default = "doc/sensitivity_overrides.tsv"),
  identifiers      = list(type = "chr",  default = "doc/identifiers.tsv"),
  allowlist        = list(type = "chr",  default = "doc/allowlist.tsv"),
  gate_mode        = list(type = "chr",  default = "allowlist"),
  small_cell       = list(type = "int",  default = 5L),
  content_scan_max = list(type = "int",  default = 5000000L),
  # D5, 2026-09-02. A tombstone unlinks the live path but `cp -p`s the bytes into
  # the transfer log first, so a mistaken delete is recoverable. Nothing used to
  # remove them, which meant the protocol quietly kept every file anyone had ever
  # deleted -- including any deleted BECAUSE it held something it should not.
  # Deletion is therefore DEFERRED, not destructive, and this is how long by.
  # 0 disables the purge, for a project that would rather keep them.
  backup_retention_days = list(type = "int",  default = 90L),
  deny_ext         = list(type = "list", default = c("rds", "rdata", "rda", "qs", "qza", "biom",
                                                     "fastq", "fq", "bam", "sam", "cram", "h5",
                                                     "hdf5", "feather", "parquet", "xlsx", "xls",
                                                     "xlsm"))
)

# T-02 (2026-11-27): the keys of the old per-host layout. A file that still sets
# any of them is refused as a whole, naming every retired line in file order --
# the replacement is a whole file, not an edit, because two of these each split
# into one key per host and only the shared copy says which value is which
# host's (spec 5.2). The bash side holds the same list in $CFG_RETIRED, and
# test_config.R checks that the two agree.
.CFG_RETIRED <- c("supr_user", "wd_name", "wharf_dir")  # RETIRED-OK: the refusal list itself

# Read as bytes and split on LF: this file crosses hosts, and readLines() resolves
# CRLF differently on each (src/manifest_io.R learned that the expensive way).
.cfg_lines <- function(path) {
  n <- file.info(path)$size
  if (is.na(n)) stop("config exists but its size is unreadable: ", path)
  if (n == 0L) return(character(0))
  sub("\r$", "", strsplit(rawToChar(readBin(path, "raw", n)), "\n", fixed = TRUE)[[1]])
}

read_config <- function(path = CONFIG_FILE) {
  cfg <- lapply(.CFG_SPEC, function(s) s$default)
  cfg$.source <- "built-in defaults"
  if (!file.exists(path)) return(cfg)

  raw <- .cfg_lines(path)
  # T-02 pre-pass (spec 5.2): a file in the old per-host layout is refused as a
  # whole, naming every retired line in file order, BEFORE anything else is
  # checked -- a retired line before an otherwise-fatal line must give this
  # refusal, not the later error. Comment lines are comments, not keys.
  retired_rows <- character(0)
  for (i in seq_along(raw)) {
    ln <- trimws(raw[i])
    if (!nzchar(ln) || startsWith(ln, "#")) next
    if (!grepl("=", ln, fixed = TRUE)) next
    key <- trimws(sub("=.*$", "", ln))
    if (grepl("^[a-z_][a-z0-9_]*$", key) && key %in% .CFG_RETIRED)
      retired_rows <- c(retired_rows,
                        paste0("  line ", i, ": '", key, "'",
                               if (key == "supr_user") " (now uppmax_user)" else ""))  # RETIRED-OK: the renamed-key hint
  }
  if (length(retired_rows))
    stop(paste0(path, ": this sync.conf uses the old per-host layout. Retired settings:\n",
                paste(retired_rows, collapse = "\n"), "\n",
                "Replace the whole file with the shared copy (during the migration it waits in the project root as sync.conf.new). Do not fix these lines by hand: wharf_dir and wd_name each became two keys, one per host, and only the shared copy says which value is which host's."),  # RETIRED-OK: the refusal names the retired keys by design
         call. = FALSE)
  for (i in seq_along(raw)) {
    ln <- trimws(raw[i])
    if (!nzchar(ln) || startsWith(ln, "#")) next
    if (!grepl("=", ln, fixed = TRUE))
      stop(path, ":", i, ": not a comment and not 'key = value': '", ln, "'")
    key <- trimws(sub("=.*$", "", ln))
    val <- trimws(sub("^[^=]*=", "", ln))
    if (!grepl("^[a-z_][a-z0-9_]*$", key))
      stop(path, ":", i, ": '", key, "' is not a valid key name ([a-z_][a-z0-9_]*)")
    if (is.null(.CFG_SPEC[[key]]))
      stop(path, ":", i, ": unknown setting '", key, "'. Known: ",
           paste(names(.CFG_SPEC), collapse = ", "),
           " — a typo here would silently change nothing, which is the worst way",
           " for a setting about what leaves a secure environment to fail.")
    spec <- .CFG_SPEC[[key]]
    cfg[[key]] <- switch(spec$type,
      chr  = val,
      list = { v <- strsplit(val, "[[:space:]]+")[[1]]; v[nzchar(v)] },
      int  = { n <- suppressWarnings(as.integer(val))
               if (is.na(n)) stop(path, ":", i, ": '", key, "' must be an integer, got '", val, "'")
               n })
  }
  cfg$.source <- path
  .validate_config(.cfg_expand(cfg, path), path)
}

# {name} in any scalar setting is replaced by the value of that setting. ONE pass,
# so a substituted value is not itself re-expanded and a reference cycle is
# impossible by construction rather than by detection. Order in the file does not
# matter: every key is read before any is expanded.
#
# The point is that the UPPMAX layout can be written once, in a template, and a
# new project needs three lines changed:
#   uppmax_user   = <your UPPMAX username>
#   naiss_project = <your NAISS allocation>
#   wharf_bianca  = /proj/nobackup/{naiss_project}/wharf/{uppmax_user}/{uppmax_user}-{naiss_project}
#
# An unknown placeholder is an error, and so is one naming an EMPTY value -- both
# would otherwise produce a plausible-looking path with a hole in it, and a path
# with a hole in it is how a bundle ends up somewhere nobody looks.
.cfg_expand <- function(cfg, path = CONFIG_FILE) {
  scalars <- names(.CFG_SPEC)[vapply(.CFG_SPEC, function(s) s$type == "chr", logical(1))]
  for (k in scalars) {
    v <- cfg[[k]]
    if (!grepl("{", v, fixed = TRUE)) next
    refs <- regmatches(v, gregexpr("\\{[a-z_][a-z0-9_]*\\}", v))[[1]]
    for (r in refs) {
      nm <- substr(r, 2L, nchar(r) - 1L)
      if (!(nm %in% scalars))
        stop(path, ": ", k, " refers to {", nm, "}, which is not a settable text value. ",
             "Available: ", paste(scalars, collapse = ", "), call. = FALSE)
      if (nm == k)
        stop(path, ": ", k, " refers to itself ({", nm, "})", call. = FALSE)
      if (!nzchar(cfg[[nm]]))
        stop(path, ": ", k, " refers to {", nm, "} but ", nm, " is empty. ",
             "Set it, or write the value out in full -- a path with a hole in it is ",
             "how a bundle ends up somewhere nobody looks.", call. = FALSE)
      v <- gsub(r, cfg[[nm]], v, fixed = TRUE)
    }
    # A leftover brace means a malformed placeholder, e.g. {Foo} or {a-b}.
    if (grepl("[{}]", v))
      stop(path, ": ", k, " still contains a brace after expansion ('", v,
           "') -- a placeholder is {lower_case_name}", call. = FALSE)
    cfg[[k]] <- v
  }
  cfg
}

.validate_config <- function(cfg, path = CONFIG_FILE) {
  bad <- function(...) stop(path, ": ", ..., call. = FALSE)

  if (!length(cfg$track_dirs)) bad("track_dirs is empty -- nothing would be tracked")
  if (!length(cfg$push_dirs))  bad("push_dirs is empty -- nothing could ever be sent")
  # push_dirs must be a SUBSET of track_dirs, or the packer would ship files the
  # baseline does not describe and the receiver could not verify them.
  extra <- setdiff(cfg$push_dirs, cfg$track_dirs)
  if (length(extra))
    bad("push_dirs contains director(ies) that are not tracked: ", paste(extra, collapse = ", "),
        " -- a pushed file the baseline does not cover cannot be verified on arrival")
  # A directory name with a slash would break .subtree_of(), which splits on the
  # first "/" to decide ownership.
  slash <- grep("/", c(cfg$track_dirs, cfg$push_dirs), value = TRUE)
  if (length(slash))
    bad("track_dirs/push_dirs must be TOP-LEVEL directory names, got: ",
        paste(slash, collapse = ", "))
  if (!(cfg$gate_mode %in% c("review", "allowlist")))
    bad("gate_mode must be 'review' or 'allowlist', got '", cfg$gate_mode, "'")
  if (!(cfg$wharf_local_mount %in% c("no", "yes")))
    bad("wharf_local_mount must be 'no' or 'yes', got '", cfg$wharf_local_mount, "'")
  if (cfg$small_cell < 1L) bad("small_cell must be >= 1, got ", cfg$small_cell)
  if (cfg$content_scan_max < 1L) bad("content_scan_max must be >= 1")
  if (cfg$backup_retention_days < 0L) bad("backup_retention_days must be >= 0 (0 = never purge)")
  # deny_ext is pasted into a regex character alternation. Requiring alphanumerics
  # means there is nothing to escape downstream: a "." or "*" would otherwise be a
  # metacharacter that silently changes which files the gate refuses.
  odd <- cfg$deny_ext[!grepl("^[A-Za-z0-9]+$", cfg$deny_ext)]
  if (length(odd))
    bad("deny_ext entries must be alphanumeric (they are pasted into a regex), got: ",
        paste(odd, collapse = ", "))
  # The sensitive tree must not be inside the tracked tree: routing it out is the
  # entire point of the GDPR boundary, and tracking it would undo that silently.
  # Which paths may be absolute. The wharf must be, on Bianca: it is on a
  # different filesystem from the project root (/proj/nobackup/... vs /proj/...)
  # and neither contains the other. The same applies to anything else that could
  # legitimately live off-tree.
  #
  # manifest and archive_dir must NOT be: the manifest is the baseline both hosts
  # hold, it is excluded from the tracked set by EXACT RELATIVE PATH in
  # sync_check.R, and the archive is excluded by relative prefix. An absolute value
  # there would silently stop matching those exclusions and the manifest would
  # start tracking itself -- so it fails loudly instead.
  # Omitting a key falls back to its default; setting it to nothing sets it to the
  # empty string, which is a different and almost always wrong thing. An empty
  # sensitive_dir, for instance, makes dir.exists("") false and silently demotes
  # the secure host to a consumer that refuses to author the baseline. Only the
  # four identity labels may be empty.
  .may_be_empty <- c("uppmax_user", "naiss_project", "wd_local", "wd_bianca")
  for (k in names(.CFG_SPEC)) {
    if (.CFG_SPEC[[k]]$type != "chr" || k %in% .may_be_empty) next
    if (!nzchar(cfg[[k]]))
      bad(k, " is set to nothing. To take the built-in default (",
          .CFG_SPEC[[k]]$default, "), REMOVE the line -- an empty value is a value,",
          " and for a path it is one that silently matches nothing.")
  }

  .is_abs <- function(x) grepl("^(/|[A-Za-z]:[/\\\\])", x)
  for (k in c("manifest", "archive_dir")) {
    if (.is_abs(cfg[[k]]))
      bad(k, " must be relative to the project root, got '", cfg[[k]],
          "'. It is excluded from the tracked set by relative path, so an absolute",
          " value would stop matching that exclusion.")
  }

  # Every entry, not just the first. A list whose containment check only looked at
  # one element would be strictly worse than the scalar it replaced: it would look
  # configured and validate nothing.
  if (!length(cfg$sensitive_dir))
    bad("sensitive_dir is empty -- no tree would be treated as sensitive, and this host",
        " would silently demote itself to a consumer that refuses to author the baseline.",
        " To take the built-in default (", .CFG_SPEC$sensitive_dir$default, "), REMOVE the line.")
  tracked_sens <- intersect(cfg$sensitive_dir, cfg$track_dirs)
  if (length(tracked_sens))
    bad("sensitive_dir names tracked director(ies): ", paste(tracked_sens, collapse = ", "),
        " -- a sensitive tree must sit OUTSIDE the tracked tree, which is what keeps it",
        " off the other host")
  # No warning about where the manifest lives. It excludes itself from the tracked
  # set by exact path (EXCLUDE in sync_check.R), the archive is excluded by prefix,
  # and move.sh refuses the manifest path as payload -- so any directory is safe.
  # The old "put it under doc/" warning was a leftover from when doc/ was hardcoded.
  cfg
}

# Everything the receiver must agree with the sender about. A mismatch means the
# two hosts disagree about who owns what, which no hash check would catch.
config_fingerprint <- function(cfg = read_config())
  paste0("track_dirs=", paste(cfg$track_dirs, collapse = ","),
         " push_dirs=", paste(cfg$push_dirs, collapse = ","),
         " small_cell=", cfg$small_cell)

# --- T-50: is a mounted wharf actually mounted? -------------------------------
# With wharf_local_mount = yes, wharf_local is meant to be a mount of Bianca's
# wharf. When the mount is down, the mount point is an ordinary local directory:
# it exists, it is writable, preflight's writability probe passes, and a bundle
# packed into it never reaches Bianca. So "is it live" cannot be "does it exist".
#
# THE TEST: the wharf must be on a DIFFERENT filesystem from the project root. An
# unmounted mount point sits on whatever disk holds the directory it was made in
# -- on a workstation, nearly always the disk the project is on. A live sshfs
# mount is its own filesystem. POSIX `df -P` names the filesystem, and its source
# (user@bianca-sftp.uppmax.uu.se:...), on Linux and macOS alike. On Windows the
# same question is asked of the VOLUME: an sshfs-win mount is its own drive letter
# or UNC share, and a drive that is not mounted does not exist at all.
#
# What it does NOT check: that the mount is of the RIGHT wharf. The source is
# printed so a person can see it; nothing compares it with uppmax_user or
# naiss_project, because sshfs, sshfs-win and a test tmpfs all spell it
# differently. Nor does it catch a mount point on a second LOCAL disk: that is a
# different filesystem too, and it will read as live.
#
# Fails closed. When df cannot answer -- absent, or hung on a stale mount until
# the timeout -- the state is "unknown", and every caller treats that as not live.

# One `df -P` data line -> list(source, mount), or NULL. -P promises one line per
# filesystem, never wrapped; the mount point is what follows the capacity column
# ("12%", or "-" for a pseudo filesystem such as /proc). Kept apart from the call
# so the parse is testable on any OS.
.df_parse <- function(ln) {
  re <- paste0("^(.*[^[:space:]])[[:space:]]+-?[0-9]+[[:space:]]+-?[0-9]+",
               "[[:space:]]+-?[0-9]+[[:space:]]+([0-9]+%|-)[[:space:]]+(/.*)$")
  m <- regmatches(ln, regexec(re, ln))[[1]]
  if (length(m) != 4L) return(NULL)
  list(source = m[2], mount = m[4])
}

# The filesystem holding p, from `df -P`, or NULL when df does not answer.
# Bounded: a dead sshfs connection can hang anything that stats the mount.
.df_fs <- function(p) {
  out <- tryCatch(suppressWarnings(system2("df", c("-P", shQuote(p)), stdout = TRUE,
                                           stderr = FALSE, timeout = 20)),
                  error = function(e) NULL)
  if (is.null(out)) return(NULL)
  st <- attr(out, "status")
  if (!is.null(st) && st != 0L) return(NULL)
  if (length(out) < 2L) return(NULL)
  .df_parse(out[length(out)])
}

# The volume a Windows path is on: "C:" or "//server/share", NA if neither.
.win_volume <- function(p) {
  p <- gsub("\\", "/", p, fixed = TRUE)
  if (grepl("^[A-Za-z]:", p)) return(toupper(substr(p, 1L, 2L)))
  m <- regmatches(p, regexec("^(//[^/]+/[^/]+)", p))[[1]]
  if (length(m) == 2L) tolower(m[2]) else NA_character_
}

# list(state = "live" | "down" | "unknown", detail = one line for a person)
wharf_mount_state <- function(p, root = ".") {
  if (!dir.exists(p))
    return(list(state = "down",
                detail = paste0(p, " does not exist -- create the mount point and mount the wharf on it")))
  if (.Platform$OS.type == "windows") {
    vw <- .win_volume(normalizePath(p, winslash = "/", mustWork = FALSE))
    vr <- .win_volume(normalizePath(root, winslash = "/", mustWork = FALSE))
    if (is.na(vw) || is.na(vr))
      return(list(state = "unknown", detail = paste0("cannot tell which volume ", p, " is on")))
    if (identical(vw, vr))
      return(list(state = "down",
                  detail = paste0(p, " is on ", vw, ", the project's own volume, so nothing is mounted there")))
    return(list(state = "live", detail = paste0(p, " is on its own volume, ", vw)))
  }
  w <- .df_fs(p)
  r <- .df_fs(root)
  if (is.null(w) || is.null(r))
    return(list(state = "unknown",
                detail = paste0("df -P did not say which filesystem ", p, " is on (a stale",
                                " mount can hang it) -- unmount it and mount it again")))
  if (identical(w$mount, r$mount))
    return(list(state = "down",
                detail = paste0(p, " is on the project's own filesystem (", w$mount,
                                "), so nothing is mounted there")))
  list(state = "live", detail = paste0(w$source, " mounted on ", w$mount))
}

# The refusal every workstation tool prints when a declared mount is not live.
wharf_mount_refusal <- function(s) paste0(
  "wharf_local_mount = yes in sync.conf, but the wharf is not mounted: ", s$detail, ".\n",
  "  Mount Bianca's wharf there (README.md, \"Mounting the wharf\"), then run this again.\n",
  "  Or set wharf_local_mount = no and carry bundles by hand, as before.")
