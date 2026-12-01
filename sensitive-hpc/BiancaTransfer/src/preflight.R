#!/usr/bin/env Rscript
# =============================================================================
# src/preflight.R — is this host able to run the transfer protocol at all?
#
# USAGE (from the PROJECT ROOT, on either host):
#   Rscript src/preflight.R
#
# Run this FIRST on any new host, and before any session where several people run
# the tooling at once. It answers "why doesn't it work" in one screen instead of
# in forty minutes of reading HALT messages, and it is the only thing here that
# checks the assumptions the rest of the code is entitled to make.
#
# THE CHECK THAT MATTERS MOST IS #6.
# Content identity is implemented TWICE -- in R (src/hash_util.R) and in bash
# (src/move.sh) -- because move.sh must not depend on the files it is replacing.
# Every guarantee in the protocol rests on those two implementations agreeing
# byte for byte. If they drift, every exchange either HALTs on files that are
# fine, or -- far worse -- passes files that are not. Nothing else on either host
# would notice, so it is checked here explicitly, on content chosen to break a
# naive implementation: CRLF in text, a bare 0x0D inside binary.
#
# EXIT STATUS  0 = ready, 1 = at least one FAIL. WARNs never fail the run: they
# are things that are legitimately absent on one host or the other (no results/
# on local, no sensitive tree off Bianca).
# =============================================================================

OK <- 0L; WARN <- 0L; BAD <- 0L
line <- function(status, what, detail = "") {
  if (status == "PASS") OK   <<- OK + 1L
  if (status == "WARN") WARN <<- WARN + 1L
  if (status == "FAIL") BAD  <<- BAD + 1L
  cat(sprintf("  %-4s  %-34s %s\n", status, what, detail))
}
# A check that throws is a FAIL with the message, never an abort: the whole point
# is to report every problem in one pass, and the first one is rarely the only one.
check <- function(what, expr) {
  r <- tryCatch(expr, error = function(e) list("FAIL", conditionMessage(e)))
  if (is.character(r)) r <- list("PASS", r)
  line(r[[1]], what, if (length(r) > 1L) r[[2]] else "")
  invisible(r[[1]])
}

for (.d in c("src", ".", "tools", ".sync"))
  if (!exists("read_config") && file.exists(file.path(.d, "config.R"))) source(file.path(.d, "config.R"))
# The parse error is KEPT, not just the failure. The config check used to say
# "could not be read -- see the error above" while this handler was throwing the
# error away, so the operator was pointed at nothing; the actual message -- which
# names the offending setting and lists the legal ones -- surfaced forty lines
# later, as part of an uncaught abort. At a workshop where everyone hand-edits
# three lines of sync.conf on two hosts, that is the single most likely failure
# on the screen, and it was the worst-explained.
.PF_CFG_ERR <- NULL
.PF_CFG <- tryCatch(read_config(),
                    error = function(e) { .PF_CFG_ERR <<- conditionMessage(e); NULL })

# A configured path, resolved the way move.sh resolves it (cfg_abs, "resolving a
# configured path"): absolute as given, relative joined to the project root.
# Neither parser resolves paths -- config.R and config.sh both hand back the
# configured STRING, and every consumer joins it to its own idea of the root --
# so the resolution has to happen at the point of use, here as there.
#
# The alternation is cfg_abs's `case` list transcribed, deliberately including
# its edge: a LEADING BARE BACKSLASH is relative here because it is relative
# there. Windows would call `\wharf` absolute and this line disagrees with
# Windows on purpose -- what an operator needs from this screen is the directory
# the placer will compare against, so where the placer's rule is quirky the
# screen has to be quirky in the same direction. A prettier resolver here would
# print a path no containment check will ever accept.
pf_abs <- function(p) {
  if (!grepl("^(/|[A-Za-z]:[/\\\\])", p)) p <- file.path(getwd(), p)
  else if (grepl("^/", p) && .Platform$OS.type == "windows")
    # A POSIX-rooted path on Windows names a location on the OTHER host, not a
    # location here. normalizePath() would re-root it against the current drive
    # (C:/proj/...), and the absence walk would then find the drive root
    # existing -- turning "not on this host" into a FAIL via C:/. Leave the
    # string raw: the walk in pf_no_ancestor() handles it.
    return(p)
  normalizePath(p, winslash = "/", mustWork = FALSE)
}

# What the header SHOWS for a configured wharf. An absent ABSOLUTE path is
# printed as the configured string: a resolver would render a POSIX-rooted path
# as C:/proj/... on Windows, and the operator needs the string they configured.
# Everything else is the resolved directory -- absolute as given, relative joined
# to the project root -- the same rule move.sh applies.
pf_wharf_shown <- function(p) {
  if (grepl("^(/|[A-Za-z]:[/\\\\])", p) && !dir.exists(p)) p else pf_abs(p)
}

# The wharves the screen CHECKS, deduplicated by the RESOLVED path: two keys
# that resolve to one directory are one wharf, checked once and labelled for
# both, so a loose file is counted once and not twice. Empty when there is no
# readable config: the config FAIL above already names the problem. The labels
# key every verdict below on the KEY, never on the host (spec 5.3): a relative
# wharf_bianca is the decoy the header describes, and it keeps its WARN
# everywhere; the other host's wharf that is not on this host at all is
# information, not a fault.
.PF_WHARFS <- if (is.null(.PF_CFG)) list() else {
  .wl <- .PF_CFG$wharf_local; .wb <- .PF_CFG$wharf_bianca
  if (identical(pf_abs(.wl), pf_abs(.wb)))
    list(list(cfg = .wl, p = pf_abs(.wl), label = "local = bianca"))
  else list(list(cfg = .wl, p = pf_abs(.wl), label = "local"),
            list(cfg = .wb, p = pf_abs(.wb), label = "bianca"))
}

# TRUE when no part of p exists here, short of the filesystem root. The walk is
# on the RAW string: normalizePath() would absolutise a POSIX-rooted path
# against the current drive on Windows and turn "not on this host" into a path
# that exists. The filesystem root is never a part that matters; a drive root
# IS tested, because on Windows the drive can exist while no directory of the
# path does, and that is the mistyped path this screen exists to flag.
pf_no_ancestor <- function(p) {
  d <- p
  while (TRUE) {
    if (d == "/") return(TRUE)
    if (grepl("^[A-Za-z]:/?$", d)) return(!dir.exists(d))
    if (dir.exists(d)) return(FALSE)
    nd <- dirname(d)
    if (nd == d) return(TRUE)
    d <- nd
  }
}

# The nearest EXISTING ancestor of p (p itself if it exists). For a relative
# path that is the project root ("."): the walk cannot run past it.
pf_nearest <- function(p) {
  d <- p
  while (!dir.exists(d) && dirname(d) != d) d <- dirname(d)
  d
}

# The verdict for one wharf entry, keyed on the label (the key), never the host.
# Exists -> probe for writability. Absent with no part on this host -> PASS, it
# is checked on the host that uses it. Absent relative -> PASS for local (the
# packer creates it when it first packs), WARN for bianca / local = bianca (the
# decoy). Absent absolute under an existing ancestor -> WARN, it may be a typo.
# Nearest ancestor not writable -> FAIL, as before.
pf_wharf_verdict <- function(cfg, p, label) {
  if (dir.exists(p)) {
    tf <- file.path(p, ".preflight_probe")
    ok <- isTRUE(tryCatch({ writeBin(raw(1), tf); file.exists(tf) },
                          error = function(e) FALSE))
    unlink(tf)
    if (ok) "exists and is writable"
    else list("FAIL", paste0("not writable: ", p))
  } else if (pf_no_ancestor(p)) {
    "not on this host -- no part of the path exists here; it is checked on the host that uses it"
  } else {
    a <- pf_nearest(p)
    if (file.access(a, 2L) != 0L)
      list("FAIL", paste0("not writable: ", p, " (via ", a, ")"))
    else if (grepl("^(/|[A-Za-z]:[/\\\\])", cfg))
      list("WARN", paste0(p, " absent under existing ", a,
                          " -- check that is the path you meant; preflight creates nothing"))
    else if (label == "local")
      "absent -- pack_transfer.R creates it on the workstation when it first packs"
    else
      list("WARN", paste0(p, " absent -- on Bianca the wharf is an absolute path",
                          " outside the project; check wharf_bianca. Preflight",
                          " creates nothing."))
  }
}

cat("preflight -- transfer protocol readiness\n")
if (!is.null(.PF_CFG)) {
  cat(sprintf("  project: %s   config: %s\n", .PF_CFG$project, .PF_CFG$.source))
  # THE WHARVES, RESOLVED -- and printed ALWAYS, not only when something is
  # wrong. The wharf is the one configured path that is not under the project
  # root and not visible from the tree, and two documents send the operator to
  # this screen to read it. It used to appear only in the branch reporting it
  # ABSENT, and then as the configured string -- so a relative setting printed
  # the bare word `wharf`, which is right on a workstation and catastrophic on
  # Bianca, where the real wharf is on a filesystem the root does not contain.
  # As strings those two cases are the same word; as absolute paths they cannot
  # be mistaken for one another. The first rehearsal on real Bianca lost a run
  # to exactly that: the bundle went to the true wharf, the config still said
  # `wharf`, and the placer HALTed on containment (I13) comparing two inodes
  # that were never going to match. Both keys are named, labelled, on every run:
  # the local one and Bianca's.
  cat(sprintf("  wharf local:  %s\n", pf_wharf_shown(.PF_CFG$wharf_local)))
  cat(sprintf("  wharf bianca: %s\n", pf_wharf_shown(.PF_CFG$wharf_bianca)))
}
cat(sprintf("  host:    %s %s   R %s\n", Sys.info()[["sysname"]], Sys.info()[["machine"]],
            getRversion()))
cat(sprintf("  %s  |  %s  |  %s\n\n", R.version.string, R.version$platform, getwd()))

# --- 1-3: is this a project root, with the tooling in it? --------------------
cat("environment\n")
check("config", {
  if (is.null(.PF_CFG))
    list("FAIL", paste("sync.conf could not be read --",
                       if (is.null(.PF_CFG_ERR)) "no reason was reported" else .PF_CFG_ERR))
  else paste0(length(.PF_CFG$track_dirs), " tracked dir(s), gate_mode = ", .PF_CFG$gate_mode,
              ", from ", .PF_CFG$.source)
})
check("work directory", {
  # wd_local and wd_bianca are LABELS, not sources of truth: the root is where
  # you are (or --root=), because move.sh has to know the root in order to find
  # sync.conf and a root defined inside sync.conf would be circular. But a label
  # that disagrees with where you are standing is worth saying out loud -- on a
  # shared project each analysis is its own folder under /proj/<project>/, and
  # running the tool from the wrong one is a very easy mistake. Each host's line
  # is compared, and the line that matches says which key it was.
  want_l <- if (is.null(.PF_CFG)) "" else .PF_CFG$wd_local
  want_b <- if (is.null(.PF_CFG)) "" else .PF_CFG$wd_bianca
  here <- basename(normalizePath(getwd(), winslash = "/", mustWork = FALSE))
  if (!nzchar(want_l) && !nzchar(want_b))
    paste0(here, "  (wd_local and wd_bianca not set in sync.conf)")
  else {
    hit <- c(if (nzchar(want_l) && identical(want_l, here)) "wd_local",
             if (nzchar(want_b) && identical(want_b, here)) "wd_bianca")
    if (length(hit) == 2L) paste0(here, "  (matches wd_local and wd_bianca)")
    else if (length(hit) == 1L) paste0(here, "  (matches ", hit, ")")
    else list("WARN", paste0("you are in '", here, "' but sync.conf says wd_local = '",
                             want_l, "', wd_bianca = '", want_b,
                             "' -- right project, wrong analysis folder?"))
  }
})
check("project root", {
  want <- if (is.null(.PF_CFG)) c("analysis", "src", "doc") else .PF_CFG$track_dirs
  miss <- want[!vapply(want, dir.exists, logical(1))]
  # A tracked dir the other host owns is legitimately absent here, so this is a
  # WARN unless EVERY tracked dir is missing -- which means the wrong directory.
  if (length(miss) == length(want))
    list("FAIL", paste("none of the configured tracked dirs exist here:",
                       paste(want, collapse = " "), "-- wrong directory?"))
  else if (length(miss))
    list("WARN", paste0(paste(miss, collapse = ", "), " absent (normal if the other host owns them)"))
  else paste(paste(want, collapse = " "), "present")
})
SRC <- c("config.R", "config.sh", "hash_util.R", "manifest_io.R", "sync_check.R",
         "name_gate.R", "bundle_util.R", "overrides.R", "pack_transfer.R", "postrun.R",
         "stage_review.R", "move.sh")
# Where the tooling lives is a property of the install, not of the project layout,
# so it is discovered rather than assumed -- the modules resolve each other the
# same way.
TOOLDIR <- local({
  for (d in c("src", ".", "tools", ".sync"))
    if (file.exists(file.path(d, "hash_util.R"))) return(d)
  "src"
})
check("tooling", {
  miss <- SRC[!file.exists(file.path(TOOLDIR, SRC))]
  if (length(miss)) list("FAIL", paste0("missing from ", TOOLDIR, "/: ",
                                        paste(miss, collapse = ", ")))
  else paste(length(SRC), "files present in", paste0(TOOLDIR, "/"))
})
check("R version", {
  v <- getRversion()
  if (v < "3.6.0") list("FAIL", paste(v, "-- too old; base R 3.6+ assumed"))
  else paste(v, "(base R only is required; no packages)")
})

# --- 4-5: the shell side ------------------------------------------------------
# macOS ships /bin/bash 3.2.57 (the last GPLv2 release) and always will, so a Mac
# may have TWO bashes -- and Sys.which() returns whichever PATH gives, which for an
# R started outside a login shell is usually the old one. Probe every known
# location and keep the HIGHEST version rather than the first hit.
# Windows has the same trap: Sys.which() searches System32 before PATH, so with
# WSL installed it returns System32\bash.exe (no usable version) even when Git
# Bash is first on PATH. Git for Windows installed for one user lives under
# %LOCALAPPDATA%\Programs\Git; without those entries the WSL launcher won by
# default and four checks FAILed (reported 2026-11-25). Same list, same order, as
# bash_candidates() in tests/helpers.R -- test_preflight.R asserts both pick the
# same bash.
.user_git <- if (nzchar(Sys.getenv("LOCALAPPDATA")))
  file.path(Sys.getenv("LOCALAPPDATA"), "Programs", "Git", c("bin", "usr/bin"), "bash.exe") else character()
.bash_cand <- unique(Filter(function(x) nzchar(x) && file.exists(x),
  c(unname(Sys.which("bash")),
    "/opt/homebrew/bin/bash",              # Homebrew, Apple silicon
    "/usr/local/bin/bash",                 # Homebrew, Intel; many Linux builds
    "/bin/bash", "/usr/bin/bash",
    "C:/Program Files/Git/bin/bash.exe", "C:/Program Files/Git/usr/bin/bash.exe",
    .user_git)))                           # Git for Windows, per-user install
.bash_major <- function(path) {
  f <- tempfile(fileext = ".sh"); on.exit(unlink(f), add = TRUE)
  writeBin(charToRaw("echo ${BASH_VERSINFO[0]}\n"), f)
  o <- suppressWarnings(system2(path, shQuote(f), stdout = TRUE, stderr = TRUE))
  suppressWarnings(as.integer(trimws(paste(o, collapse = ""))))
}
.bash_mj <- if (length(.bash_cand)) vapply(.bash_cand, .bash_major, integer(1),
                                           USE.NAMES = FALSE) else integer(0)
BASH <- if (length(.bash_cand)) .bash_cand[which.max(ifelse(is.na(.bash_mj), -1L, .bash_mj))] else ""
BASH_MAJOR <- if (nzchar(BASH)) .bash_mj[match(BASH, .bash_cand)] else NA_integer_
CFG_SH <- file.path(TOOLDIR, "config.sh")
shrun <- function(script) {
  f <- tempfile(fileext = ".sh"); on.exit(unlink(f), add = TRUE)
  writeBin(charToRaw(script), f)          # LF bytes: a CRLF script is inert on Linux
  out <- suppressWarnings(system2(BASH, shQuote(f), stdout = TRUE, stderr = TRUE))
  list(status = { s <- attr(out, "status"); if (is.null(s)) 0L else s },
       out = paste(out, collapse = "\n"))
}
q <- function(x) shQuote(x, type = "sh")   # quoting for text going INTO a bash script
check("bash", {
  if (!nzchar(BASH)) list("FAIL", "not found -- move.sh cannot run on this host")
  else {
    r <- shrun("echo ${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}\n")
    mj <- suppressWarnings(as.integer(sub("[.].*$", "", trimws(r$out))))
    if (is.na(mj)) list("FAIL", paste(BASH, "-- could not determine version"))
    else if (mj < 4L)
      list("WARN", paste0("bash ", trimws(r$out), " at ", BASH,
        " -- everything on this host works, EXCEPT move.sh, which needs 4+ for",
        " associative arrays. move.sh only ever runs on the host that RECEIVES",
        " bundles. If that is this host, `brew install bash` (macOS ships 3.2 and",
        " always will)."))
    else paste0("bash ", trimws(r$out), "  ", BASH)
  }
})
check("shell utilities", {
  if (!nzchar(BASH)) list("WARN", "skipped -- no bash")
  else {
    r <- shrun("for t in tr sort awk df cmp find mktemp; do command -v $t >/dev/null || echo $t; done\n")
    miss <- trimws(strsplit(r$out, "\n")[[1]]); miss <- miss[nzchar(miss)]
    if (length(miss)) list("FAIL", paste("missing:", paste(miss, collapse = ", ")))
    else "tr sort awk df cmp find mktemp"
  }
})

check("bash's sha256", {
  if (!nzchar(BASH)) list("WARN", "skipped -- no bash")
  else if (!file.exists(CFG_SH)) list("FAIL", paste("cannot find", CFG_SH))
  else {
    r <- shrun(sprintf(". %s\nhash_detect && printf '%%s' \"$HASH_TOOL\"\n", q(CFG_SH)))
    t <- trimws(r$out)
    if (!nzchar(t)) list("FAIL",
      "no sha256 tool -- looked for sha256sum (GNU), shasum (macOS) and openssl")
    else paste0(t, if (t != "sha256sum") "  (not GNU sha256sum; normalised by config.sh)" else "")
  }
})

# --- 6: THE cross-implementation check ---------------------------------------
cat("\ncontent identity  (R <-> bash; the protocol rests on these agreeing)\n")
source(file.path(TOOLDIR, "hash_util.R"))
check("R's sha256", {
  # Bianca's R_packages modules default to R 4.3.1, which has tools::md5sum but no
  # tools::sha256sum (measured 2026-09-02), so the external path is the NORMAL one
  # there rather than a degraded fallback. Report which is live either way.
  nm <- .HASH_IMPL$name
  if (grepl("external", nm, fixed = TRUE))
    paste0(nm, " -- one process per file, so `write` on a large tree is slower")
  else nm
})
# Content identity is sha256 of RAW BYTES, one rule for both modes (spec sec 5).
# The fixture is the point: every byte pattern below is one that a normalising
# implementation gets wrong, and the old CR-stripping identity got two of them
# wrong. A host where R and bash disagree must fail HERE, not silently exchange.
IDENTITY_CASES <- list(
  "CRLF and LF mixed"      = charToRaw("alpha\r\nbeta\ngamma\r\n"),
  # The collision that ended the CR-stripping design: these two differ by one bare
  # CR, and the old text hash called them the same file.
  "bare CR mid-line"       = charToRaw("A\rB\n"),
  "same bytes without it"  = charToRaw("AB\n"),
  # sed and awk add a trailing newline the input lacked; a byte-oriented hash must not.
  "no trailing newline"    = charToRaw("no final LF"),
  "high bytes and 0x0D"    = as.raw(c(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x00, 0x0d, 0xff)),
  "empty file"             = raw(0)
)
check("content identity (R == bash)", {
  if (!nzchar(BASH)) list("WARN", "skipped -- no bash")
  else {
    seen <- character(0); bad <- character(0)
    for (nm in names(IDENTITY_CASES)) {
      f <- file.path(tempdir(), "pf_identity.bin")
      writeBin(IDENTITY_CASES[[nm]], f)
      rh <- content_hash(f, "binary")
      bh <- trimws(shrun(sprintf(". %s\nhash_tagged_stdin < %s\n", q(CFG_SH), q(f)))$out)
      if (!identical(rh, bh)) bad <- c(bad, sprintf("%s: R %s vs bash %s", nm, rh, bh))
      seen <- c(seen, rh)
    }
    if (length(bad)) {
      list("FAIL", paste0("DISAGREE -- ", paste(bad, collapse = "; "),
                          ". Every exchange on this host is unsafe until this is fixed."))
    } else if (identical(seen[[2]], seen[[3]])) {
      list("FAIL", "a bare CR is being normalised away: 'A\\rB' and 'AB' hash the same")
    } else {
      paste0("agree on ", length(IDENTITY_CASES), " byte patterns, incl. a bare CR, ",
             "a missing final newline and an empty file")
    }
  }
})
check("C-locale ordering", {
  # The manifest's content_hash covers rows IN SORTED ORDER, so a host whose sort
  # disagrees produces a different baseline hash for a byte-identical tree (I8).
  v <- c("a.md", "A.md", "_x", "z", "Z", "analysis/b", "analysis_b")
  rs <- c_sort(v)
  if (!nzchar(BASH)) list("WARN", "skipped -- no bash")
  else {
    bs <- strsplit(shrun(sprintf("printf '%%s\\n' %s | LC_ALL=C sort\n",
                                 paste(q(v), collapse = " ")))$out, "\n")[[1]]
    if (identical(rs, trimws(bs))) "R radix sort == LC_ALL=C sort"
    else list("FAIL", paste0("DISAGREE -- R [", paste(rs, collapse = " "),
                             "] vs bash [", paste(trimws(bs), collapse = " "), "]"))
  }
})

# --- 7: line endings, the cross-platform trap --------------------------------
cat("\nline endings\n")
check("shell scripts are LF", {
  shs <- list.files(TOOLDIR, pattern = "[.]sh$", full.names = TRUE, recursive = TRUE)
  bad <- shs[vapply(shs, function(f)
    any(readBin(f, "raw", file.info(f)$size) == as.raw(13L)), logical(1))]
  if (length(bad)) list("FAIL", paste0(paste(bad, collapse = ", "),
    " contain CR. A CRLF shell script does not run on Linux. Fix: .gitattributes pins *.sh to eol=lf."))
  else paste(length(shs), "script(s), no CR bytes")
})

# --- 8-11: the baseline and the tracked tree ---------------------------------
cat("\nbaseline and tracked tree\n")
# EVERY CHECK FROM HERE DOWN READS THE CONFIG, through these three modules, and
# they read it at LOAD time. That source() was unguarded until 2026-09-06, so one
# mistyped key in sync.conf ended the run right here with a raw R traceback and
# half a screen -- in the tool whose own header promises to "report every problem
# in one pass, and the first one is rarely the only one". It cannot report the
# rest (there is nothing left to report them against), but the difference between
# stopping and falling over is the whole difference between a readiness check and
# a stack trace: say which section stopped, say why, and leave the tally standing
# so the twelve checks that DID pass are not thrown away with it.
.PF_MODS <- tryCatch({
  suppressWarnings(source(file.path(TOOLDIR, "sync_check.R")))
  source(file.path(TOOLDIR, "name_gate.R")); source(file.path(TOOLDIR, "overrides.R"))
  TRUE
}, error = function(e) conditionMessage(e))
if (!isTRUE(.PF_MODS)) {
  line("FAIL", "config-dependent checks", "not run -- the tooling cannot read sync.conf")
  cat("\n  ", .PF_MODS, "\n\n", sep = "")
  cat(sprintf("%d pass, %d warn, %d FAIL\n", OK, WARN, BAD))
  cat("STOPPED at the baseline section: every remaining check reads sync.conf.\n",
      "Fix the setting named above and run preflight again.\n", sep = "")
  quit(save = "no", status = 1L)
}
check("baseline manifest", {
  if (!file.exists(MANIFEST)) list("WARN", paste(MANIFEST, "absent -- bootstrap on Bianca and bring it here"))
  else { m <- read_manifest(MANIFEST)     # this validates header-covers-body
         paste0("epoch ", m$epoch, "  ", m$content_hash, "  (", nrow(m$rows), " rows)") }
})
check("tracked tree scan", {
  r <- snapshot_rows()
  comp <- vapply(TRACK_DIRS, function(d) sum(.subtree_of(r$path) == d), integer(1))
  paste0(nrow(r), " files (", paste(TRACK_DIRS, comp, collapse = ", "), ")")
})
check("case collisions", {
  # The secure host is Linux and distinguishes A.txt from a.txt. Windows and a
  # default macOS install do not, so a baseline holding both describes a tree that
  # cannot exist on those hosts -- surfacing later as a file reported missing
  # rather than as the naming problem it is. WARN, not FAIL: a project whose hosts
  # are all case-sensitive is entitled to such names.
  if (!exists("list_tracked")) list("FAIL", "sync_check.R did not load -- nothing was checked")
  else {
    fs <- list_tracked()
    cc <- case_collisions(fs)
    if (!length(cc)) paste(length(fs), "path(s), no two differ only in case")
    else list("WARN", paste0(length(cc), " group(s) differ only in case: ",
      paste(vapply(cc, paste, character(1), collapse = " / "), collapse = "; "),
      " -- two files on the Linux host, one on Windows and on a default macOS install"))
  }
})
check("denylist", {
  r <- snapshot_rows(); d <- r$path[.denylisted(r$path)]
  if (length(d)) list("FAIL", paste0(length(d), " model/data artefact(s) inside the tracked tree: ",
                                     paste(utils::head(d, 3L), collapse = ", "),
                                     " -- move them out of the tracked tree by hand,",
                                     " into a sensitive tree (sensitive_dir) or outside the",
                                     " project. Nothing here routes them for you."))
  else "no model/data artefacts in the tracked tree"
})
check("name gate", {
  r <- snapshot_rows(); g <- name_gate(r$path)
  if (isTRUE(g$halt)) list("FAIL", paste0(nrow(g$findings), " path(s) carry an identifier or sub-5 count; ",
                                          "names withheld here -- run postrun to see them on this host"))
  else paste(nrow(r), "paths clear M1 and M2")
})
check("override file", {
  n <- 0L; msg <- NULL
  ov <- read_overrides(warn = function(...) msg <<- paste0(...))
  n <- nrow(ov)
  if (!is.null(msg)) list("WARN", msg)
  else if (!n) "no manual overrides in force"
  else paste(n, "reviewed override row(s) in force")
})

# --- 12-14: the host's role and its writable areas ---------------------------
cat("\nhost role and workspace\n")
# sensitive_dir is a LIST, so print the WHOLE list and which of it is holding
# anything. data_raw is a generic directory name and the default, so a consumer
# host that happens to have one silently becomes the owner -- this line is the
# only place that mistake is visible before it matters.
IS_BIANCA <- length(sens_trees_holding()) > 0L
line("PASS", "host role",
     if (IS_BIANCA) paste0("SENSITIVE-TREE OWNER (", sens_state(),
                           "): authors the baseline, runs move.sh and postrun")
     else paste0("consumer (", sens_state(), "): packs pushes, stages reviews, verifies"))
line("PASS", "sensitive trees", paste(SENS_DIR, collapse = " "))
check("identifier shapes (M1)", {
  # Found on Bianca's first real run 2026-09-02: preflight said "Ready" with
  # doc/identifiers.tsv absent, and postrun then HALTed on the outbound leg. That
  # is the readiness check failing at its one job -- the file is described in its
  # own header as the one thing a new project must fill in, and its absence means
  # M1 can never fire, so nothing is checked against any identifier shape.
  #
  # The severity depends on the host. On the sensitive-tree owner this is where
  # content LEAVES, and postrun refuses outright, so an unconfigured gate is FATAL
  # before anyone gets that far. On a consumer the packer only warns, because the
  # inbound leg carries nothing out.
  #
  # name_gate.R already distinguishes the three states -- absent, present-empty,
  # present-with-rows -- and preflight simply never asked it.
  note <- name_gate_config_note()
  if (name_gate_configured()) {
    # Present but empty is a legitimate declaration ("this project has no
    # identifier shapes"), and it is a decision rather than a default, so it is
    # said out loud rather than passed over.
    if (grepl("present but empty", note, fixed = TRUE)) list("WARN", note) else note
  } else if (IS_BIANCA) {
    list("FAIL", paste(note, "This host runs the OUTBOUND leg, where postrun",
                       "refuses to run at all without it."))
  } else {
    list("WARN", paste(note, "Fatal on the host that runs postrun; here the",
                       "packer only warns, because the inbound leg carries nothing out."))
  }
})
# One check per distinct wharf, labelled. The verdict is keyed on the label (the
# key), never on the host: see pf_wharf_verdict.
for (.wf in .PF_WHARFS)
  check(paste0("wharf writable (", .wf$label, ")"),
        pf_wharf_verdict(.wf$cfg, .wf$p, .wf$label))
# T-50: a declared mount must be LIVE. The writable probe above passes on an
# unmounted mount point too -- it is an ordinary empty directory then -- so it
# cannot answer this. Only when declared: with wharf_local_mount = no there is no
# line at all, so every existing screen and count is unchanged. Not on Bianca,
# which never reads wharf_local; nor where no part of the path exists.
if (!is.null(.PF_CFG) && identical(.PF_CFG$wharf_local_mount, "yes"))
  check("wharf local mount", {
    .mp <- pf_abs(.PF_CFG$wharf_local)
    if (IS_BIANCA)
      "not checked here -- Bianca does not read wharf_local"
    else if (pf_no_ancestor(.mp))
      "not on this host -- no part of the path exists here; it is checked on the host that uses it"
    else {
      .ms <- wharf_mount_state(.mp)
      if (identical(.ms$state, "live")) paste("live:", .ms$detail)
      else list("FAIL", paste0("NOT mounted: ", .ms$detail, ". pack_transfer.R --pack and",
                               " stage_review.R refuse until it is"))
    }
  })
check("log dir writable", {
  # A READINESS CHECK MUST NOT CHANGE THE TREE IT IS CHECKING. This used to
  # dir.create() the areas it tested, which on Bianca (2026-09-02) manufactured
  # a `wharf/` under the work directory pointing at nothing -- a decoy in exactly
  # the place where dropping a bundle into the wrong one is the mistake to avoid.
  # Same rule as the dry run: look, do not touch.
  #
  # A directory that exists is probed inside itself, which is safe because the
  # config named it. One that does not exist is NOT created and NOT probed -- the
  # probe would land in some ancestor the config never mentioned, possibly /proj
  # -- so its nearest existing ancestor is checked with file.access() alone and
  # the absence is reported.
  LOGD <- if (is.null(.PF_CFG)) "archive" else dirname(.PF_CFG$log_dir)
  if (dir.exists(LOGD)) {
    tf <- file.path(LOGD, ".preflight_probe")
    ok <- isTRUE(tryCatch({ writeBin(raw(1), tf); file.exists(tf) }, error = function(e) FALSE))
    unlink(tf)
    if (ok) "exists and is writable"
    else list("FAIL", paste0("not writable: ", LOGD))
  } else {
    a <- pf_nearest(LOGD)
    if (!dir.exists(a) || file.access(a, 2L) != 0L)
      list("FAIL", paste0("not writable: ", LOGD, " (via ", a, ")"))
    else list("WARN", paste0(LOGD, " absent -- the parent is writable, but preflight",
                             " creates nothing. Check that is the path you meant."))
  }
})
check("free space", {
  if (!nzchar(BASH)) list("WARN", "skipped -- no bash")
  else {
    kb <- suppressWarnings(as.numeric(trimws(shrun("df -Pk . | awk 'NR==2{print $4}'\n")$out)))
    if (is.na(kb)) list("WARN", "df did not answer; move.sh's capacity gate will HALT here")
    else if (kb * 1024 < 2 * 64 * 1024^2)
      list("FAIL", sprintf("%.1f MiB free -- below move.sh's 64 MiB margin plus payload", kb / 1024))
    else sprintf("%.1f GiB available", kb / 1024^2)
  }
})
check("durability (fsync)", {
  if (!nzchar(BASH)) list("WARN", "skipped -- no bash")
  else {
    r <- shrun(paste0("d=$(mktemp -d); : > $d/p\n",
                      "if sync -- $d/p 2>/dev/null; then echo file\n",
                      "elif sync -- $d 2>/dev/null; then echo dir\n",
                      "elif sync 2>/dev/null; then echo global; else echo none; fi\n",
                      "rm -rf $d\n"))
    m <- trimws(r$out)
    if (m == "none") list("WARN", "no working sync(1): writes stay atomic but are NOT crash-durable")
    else paste0("sync mode '", m, "'")
  }
})

# --- 15: is there anything in flight? ----------------------------------------
cat("\nwharf\n")
# One check per distinct wharf, labelled, like the writable check above: a loose
# file at a shared wharf is a failure once, not twice.
for (.wf in .PF_WHARFS)
  check(paste0("bundles in flight (", .wf$label, ")"), {
    W <- .wf$p
    ins  <- if (dir.exists(file.path(W, "to_bianca"))) list.dirs(file.path(W, "to_bianca"), recursive = FALSE, full.names = FALSE) else character(0)
    outs <- if (dir.exists(file.path(W, "from_bianca"))) list.dirs(file.path(W, "from_bianca"), recursive = FALSE, full.names = FALSE) else character(0)
    loose <- if (dir.exists(W)) list.files(W, all.files = TRUE, no.. = TRUE) else character(0)
    loose <- loose[!(loose %in% c("to_bianca", "from_bianca"))]
    if (length(loose)) list("FAIL", paste("loose file(s) at the wharf root (always a stray):",
                                          paste(loose, collapse = ", ")))
    else if (length(ins) > 1L || length(outs) > 1L)
      list("FAIL", paste0("more than one bundle in flight (", length(ins), " inbound, ",
                          length(outs), " outbound) -- clear the oldest first"))
    else if (length(ins) || length(outs))
      list("WARN", paste0(length(ins), " inbound, ", length(outs),
                          " outbound bundle waiting: ", paste(c(ins, outs), collapse = ", ")))
    else "empty -- nothing in flight"
  })

cat(sprintf("\n%d pass, %d warn, %d FAIL\n", OK, WARN, BAD))
if (BAD) {
  cat("This host is NOT ready. Fix the FAIL lines above, then re-run.\n")
} else if (WARN) {
  cat("Ready. The warnings are usually legitimate (a subtree this host does not own).\n")
} else {
  cat("Ready.\n")
}
if (!interactive()) quit(save = "no", status = as.integer(BAD > 0L))
