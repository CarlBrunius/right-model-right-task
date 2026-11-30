# The workspace Qwen works in (a local clone, no remote), the separate review snapshot repo the reviewer reads, the
# .relay\ files, new-file detection and diffs. What lands in review\ and in a diff is what Claude can read, so this
# file decides part of what leaves the machine: review\ holds only files git lists in the workspace (tracked, or
# untracked and not ignored) minus left_out() files. A path not tracked at base is left out when STRAY_IGNORE matches
# it or when the ignore rules ignore it, the current rules or the rules at base (ruling C1), whether or not Qwen
# added it to the index. Qwen's shell can write ws\.git\config, so every git call on ws\ checks it first (I1).

# Tool-created paths: never copied into review\, never shown in diff hunks, never counted as stray work (Task 5).
# Regular expressions over paths relative to the workspace, with "/" separators. (Rulings T4.1, T4.3, T5.4.)
STRAY_IGNORE <- c(
  "(^|/)\\.Rproj\\.user/",
  "(^|/)\\.Rhistory$",
  "(^|/)[^/]+\\.Rcheck/",
  "^src/[^/]*\\.(o|so|dll)$",
  "^[^/]+\\.tar\\.gz$",
  "^tests/testthat/_snaps/",
  "^\\.relay/",
  "(^|/)\\.venv/",
  "(^|/)__pycache__/",
  "(^|/)\\.pytest_cache/",
  "(^|/)\\.hypothesis/",
  "(^|/)\\.ruff_cache/",
  "(^|/)Rplots\\.pdf$"
)

is_stray_ignored <- function(paths) {
  hit <- rep(FALSE, length(paths))
  for (pattern in STRAY_IGNORE) hit <- hit | grepl(pattern, paths)
  hit
}

# What qwen_round.sh:76 kept out of the review repo's index, plus .relay/ (written to review\.git\info\exclude).
# sync_review() stages with --force, so these lines do not filter what is staged; what reaches review\ is decided
# by the copy step (what sync_review() copies).
REVIEW_EXCLUDES <- c(".review/", ".venv/", "__pycache__/", ".pytest_cache/", ".Rproj.user/", ".relay/")

# review\.git\info\attributes (highest precedence): a .gitattributes copied from the workspace cannot turn hunks into
# "Binary files differ" (-diff), run a filter (the global config has git-lfs filters) or rewrite line endings. (M1)
REVIEW_ATTRIBUTES <- "* !diff !filter !text !eol !working-tree-encoding"

# The files the relay writes into ws\.relay\ (refresh_relay_files(), and PROMPT.md, the prompt of a long Qwen round,
# Task 7); anything else Qwen writes there is a new file.
RELAY_FILES <- c(".relay/BRIEF.md", ".relay/SPEC.md", ".relay/PLAN.md", ".relay/PROMPT.md")

# --- running git ------------------------------------------------------------------------------------------------

# Every git call here carries the source/clone flags (ruling A4) and pins identity, signing and hooks so that the
# user's global git config cannot change what is committed. --literal-pathspecs: a file name is never a glob.
# core.fsmonitor=false: no fsmonitor hook runs, from whatever config it comes (I1). --no-replace-objects: a replace
# ref Qwen makes in ws\.git (`git replace <base> HEAD`) cannot redefine what "tracked at base" means (N3). The colour
# and diff-format keys are pinned so that no config scope (ws\.git\config included) changes the output the parsers
# and the gate read: no colour codes, `a/` and `b/` prefixes, paths from the top, no signature lines in `git log`.
GIT_FLAGS <- c("--literal-pathspecs", "--no-replace-objects", GIT_SOURCE_FLAGS,
               "-c", "commit.gpgsign=false", "-c", "core.hooksPath=NUL", "-c", "user.name=relay",
               "-c", "user.email=relay@localhost", "-c", "core.autocrlf=false", "-c", "core.fsmonitor=false",
               "-c", "color.ui=never", "-c", "color.diff=never", "-c", "diff.noprefix=false",
               "-c", "diff.mnemonicPrefix=false", "-c", "diff.srcPrefix=a/", "-c", "diff.dstPrefix=b/",
               "-c", "diff.relative=false", "-c", "log.showSignature=false")

# Git's global and system config are left out of every relay git call on ws\, review\ and base_rules\ (final review,
# Opus I4 and parked X1-a): a filter, textconv or hook path in ~/.gitconfig, ~/.config/git/config or Git's own
# etc\gitconfig (Qwen's shell can write all three) would otherwise run inside the relay's own git calls, outside any
# Qwen-round bracket. Only the calls on the source repo keep them (git_raw(global = TRUE)): source_excludes_file()
# needs the global core.excludesFile, and the source is Carl's repo, read as he reads it.
GIT_ISOLATED_ENV <- c(GIT_CONFIG_GLOBAL = "NUL", GIT_CONFIG_NOSYSTEM = "1")

# Config keys in ws\.git\config (or an included or worktree config) that would make the relay's git calls on ws\ run
# a program or look at another tree. Qwen's shell can write that file; the relay sets nothing there itself (it
# passes core.hooksPath with -c). Ruling I1; a driver name may hold dots (diff.a.b.textconv), hence ".+".
WS_CONFIG_REFUSED <- paste0("^(filter\\.|diff\\..+\\.(textconv|command)$|include\\.|includeif\\.|",
                            "core\\.(worktree|fsmonitor|hookspath|sshcommand|pager|editor|askpass|attributesfile|",
                            "excludesfile)$|alias\\.)")

# Refuse a workspace whose own git config (scopes local and worktree) holds a WS_CONFIG_REFUSED key: an error naming
# the key, which the driver turns into a harness stop.
check_ws_config <- function(ws) {
  x <- git_z(ws, c("config", "--list", "--show-scope", "--name-only", "-z"))   # scope, name, scope, name, ...
  if (length(x) %% 2L != 0L) stop("unexpected `git config --list --show-scope -z` output in ", ws, call. = FALSE)
  scope <- x[seq_along(x) %% 2L == 1L]; key <- x[seq_along(x) %% 2L == 0L]
  bad <- key[scope %in% c("local", "worktree") & grepl(WS_CONFIG_REFUSED, key, ignore.case = TRUE)]
  if (length(bad)) {
    stop("the workspace's git config holds ", paste(unique(bad), collapse = ", "), " (in ", ws,
         "\\.git); the relay runs no git there until it is removed", call. = FALSE)
  }
  invisible(TRUE)
}

# Run git in `dir`; stdout and stderr go to temporary files, never through a captured text stream (NUL bytes, non-UTF-8 bytes).
# Returns stdout as raw bytes; a status outside `ok` is an error naming the command's first arguments and git's
# stderr. `ws = TRUE` (every call on the workspace): check_ws_config() first. `flags`: check-ignore takes no
# --literal-pathspecs. `global = FALSE` (the default; every call on ws\, review\, base_rules\ and the clone): git runs
# with GIT_ISOLATED_ENV, so neither its global nor its system config is read; `global = TRUE` only for the source repo.
# `env_extra`: more variables for git (take_branch()'s temporary GIT_INDEX_FILE).
git_raw <- function(dir, args, ws = FALSE, ok = 0L, flags = GIT_FLAGS, global = FALSE, env_extra = character()) {
  if (ws) check_ws_config(dir)
  out <- tempfile("relay-git-out-"); err <- tempfile("relay-git-err-")
  on.exit(unlink(c(out, err)), add = TRUE)
  env <- if (isTRUE(global)) child_env(extra = env_extra) else child_env(extra = c(GIT_ISOLATED_ENV, env_extra))
  r <- run_prog("git", c(flags, "-C", dir, args), wd = dir, env = env, stdout = out, stderr = err)
  if (!isTRUE(r$status %in% ok)) {
    msg <- tryCatch(trimws(rawToChar(readBin(err, "raw", max(file.size(err), 1L))[seq_len(min(file.size(err), 2000L))])),
                    error = function(e) "")
    stop("git ", paste(utils::head(args, 4), collapse = " "), " failed (status ", format(r$status), ") in ", dir,
         if (nzchar(msg)) paste0(": ", msg), call. = FALSE)
  }
  readBin(out, "raw", max(file.size(out), 1L))[seq_len(file.size(out))]
}

# Bytes to one UTF-8 string: NUL bytes dropped, invalid UTF-8 replaced by "?".
raw_text <- function(raw) {
  raw <- raw[raw != as.raw(0)]
  x <- rawToChar(raw)
  Encoding(x) <- "UTF-8"
  iconv(x, "UTF-8", "UTF-8", sub = "?")
}

# `...` (ws, ok, flags, global) go to git_raw().
git_lines <- function(dir, args, ...) {
  x <- raw_text(git_raw(dir, args, ...))
  if (!nzchar(x)) return(character())
  sub("\r$", "", strsplit(x, "\n", fixed = TRUE)[[1]])
}

git_one <- function(dir, args, ...) {
  x <- git_lines(dir, args, ...)
  if (length(x) != 1L) stop("git ", paste(utils::head(args, 4), collapse = " "), " in ", dir, ": expected one line, got ", length(x), call. = FALSE)
  trimws(x)
}

# NUL-separated output (`-z`) as a character vector (empty tokens dropped).
git_z <- function(dir, args, ...) {
  raw <- git_raw(dir, args, ...)
  if (!length(raw)) return(character())
  ends <- c(which(raw == as.raw(0)), length(raw) + 1L)
  starts <- c(1L, utils::head(ends, -1L) + 1L)
  keep <- ends > starts
  vapply(which(keep), function(i) raw_text(raw[starts[i]:(ends[i] - 1L)]), "")
}

add_exclude <- function(git_dir, lines) {
  path <- file.path(git_dir, "info", "exclude")
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  have <- if (file.exists(path)) read_text_lines(path) else character()
  write_lf(c(have, setdiff(lines, have)), path)
}

# The commit the workspace was cut at, as a full sha: state$base_sha, set by make_workspace() (the base in the
# brief may be a name; this is the commit it named then).
base_sha <- function(run_id) {
  sha <- read_state(run_id)$base_sha
  if (!is.character(sha) || length(sha) != 1L || !grepl("^[0-9a-f]{40}$", sha)) {
    stop("state of run ", run_id, " holds no base_sha; make_workspace() has not run", call. = FALSE)
  }
  sha
}

# The ignore rules at base, kept out of ws\ (where Qwen can edit them): a scratch repo in the run folder holding
# base's .gitignore files at their paths and the source's .git\info\exclude. Written by make_workspace().
base_rules_dir <- function(run_id) file.path(run_paths(run_id)$run, "base_rules", fsep = "\\")

# Which of `paths` the ignore rules of the repo at `dir` match, with `git check-ignore --no-index`: whether a path
# is in the index (force-added, committed) does not matter. check-ignore takes no pathspec magic, so
# --literal-pathspecs is left off (it matches the names as given; nothing is globbed). It exits 1 when nothing is
# ignored. Output git quoted (a control character in a name) would match no asked path: that is an error, never a
# silent "not ignored".
check_ignore <- function(dir, paths, ws = FALSE) {
  hit <- unlist(lapply(chunk_paths(paths), function(chunk) {
    git_lines(dir, c("check-ignore", "--no-index", "--", chunk), ws = ws, ok = 0:1,
              flags = GIT_FLAGS[GIT_FLAGS != "--literal-pathspecs"])
  }), use.names = FALSE)
  if (!all(hit %in% paths)) {
    stop("could not match `git check-ignore` output to the paths asked about in ", dir, ", first: ",
         setdiff(hit, paths)[1], call. = FALSE)
  }
  paths %in% hit
}

# Ruling C1: ignored under the current rules in ws\ OR under the rules at base.
ignored_either <- function(run_id, paths) {
  check_ignore(run_paths(run_id)$ws, paths, ws = TRUE) | check_ignore(base_rules_dir(run_id), paths)
}

# Which of `paths` (relative, "/" separators) stay out of review\ and out of diff hunks: everything under .relay\
# (the relay's own files) and, for a path NOT tracked at base, a STRAY_IGNORE match (tool output) or a path the
# ignore rules ignore now or at base (ruling C1). A path tracked at base is project content and stays visible (a
# testthat _snaps/ file Qwen edits, a file the project committed despite its .gitignore).
left_out <- function(run_id, paths) {
  p <- run_paths(run_id)
  at_base <- paths %in% git_z(p$ws, c("ls-tree", "-r", "-z", "--name-only", base_sha(run_id)), ws = TRUE)
  out <- grepl("^\\.relay/", paths) | (!at_base & is_stray_ignored(paths))
  ask <- !out & !at_base
  out[ask] <- ignored_either(run_id, paths[ask])
  out
}

# The files behind paths git lists in ws\: a listed folder (an untracked nested repo "sub/", or a gitlink "sub" Qwen
# git-added) is replaced by the files under it, minus .git. Returns list(path, from): from[k] is the index of the
# listed path that path[k] came from. A folder whose full path is 258 characters or more is an error: R sees it but
# cannot list it (258-259), so its files would be missing without a sound (N4); from 260 R cannot see it at all.
expand_listed <- function(ws, paths) {
  stem <- sub("/$", "", paths)
  parts <- lapply(seq_along(paths), function(k) {
    top <- file.path(ws, stem[k])
    if (!dir.exists(top)) return(paths[k])
    inside <- list.files(top, recursive = TRUE, all.files = TRUE, no.. = TRUE, include.dirs = TRUE)
    inside <- inside[!grepl("(^|/)\\.git(/|$)", inside)]
    is_dir <- dir.exists(file.path(top, inside))
    long <- c(top, file.path(top, inside[is_dir]))
    long <- long[nchar(long) >= 258L]
    if (length(long)) {
      stop("a folder in the workspace is too long for R to list (", nchar(long[1]), " characters): ", long[1],
           "; a path over 257 characters needs Windows' LongPathsEnabled = 1", call. = FALSE)
    }
    inside <- inside[!is_dir]
    if (length(inside)) paste0(stem[k], "/", inside) else character()
  })
  list(path = as.character(unlist(parts)), from = rep(seq_along(paths), lengths(parts)))
}

# Stop when R cannot see a path git lists (silently dropping it would hide it from the review or the stray check).
must_see <- function(ws, paths) {
  unseen <- paths[!file.exists(file.path(ws, paths))]
  if (length(unseen)) {
    stop(length(unseen), " path(s) git lists in the workspace cannot be seen from R, first: ", unseen[1],
         " (", nchar(file.path(ws, unseen[1])), " characters; a path over 260 characters needs Windows' ",
         "LongPathsEnabled = 1)", call. = FALSE)
  }
  invisible(paths)
}

# --- the workspace and the review repo -----------------------------------------------------------------------------

# The bytes of the source repo's effective core.excludesFile (ruling N2): the configured file (any scope; a relative
# value is taken from the repo's top folder), else git's default ($XDG_CONFIG_HOME/git/ignore, else
# %USERPROFILE%\.config\git\ignore) when it exists, else nothing. A configured file the relay cannot read is an error
# naming it: git would skip it silently, and so would the leak.
source_excludes_file <- function(repo) {
  set <- git_lines(repo, c("config", "--path", "--get", "core.excludesFile"), ok = 0:1, global = TRUE)   # exit 1: unset
  if (length(set)) {
    path <- set[length(set)]
    if (!grepl("^([A-Za-z]:)?[/\\\\]", path)) path <- file.path(repo, path)
    bytes <- if (file.exists(path) && !dir.exists(path)) {
      tryCatch(readBin(path, "raw", file.size(path)), error = function(e) NULL)
    }
    if (is.null(bytes)) stop("the source repo's core.excludesFile cannot be read: ", path, call. = FALSE)
    return(bytes)
  }
  xdg <- Sys.getenv("XDG_CONFIG_HOME")
  path <- if (nzchar(xdg)) file.path(xdg, "git", "ignore") else file.path(Sys.getenv("USERPROFILE"), ".config", "git", "ignore")
  if (file.exists(path) && !dir.exists(path)) readBin(path, "raw", file.size(path)) else raw()
}

# Clone the brief's repo at its base commit into ws\ (detached, no remote, nothing shared with the source), then
# make review\ a separate repo holding the base tree as its one commit "base". The source repo is only read.
make_workspace <- function(run_id) {
  p <- run_paths(run_id)
  f <- read_brief(p$brief)$fields
  if (grepl("^-", f$base)) stop("base looks like an option: ", f$base, call. = FALSE)
  base <- git_one(f$repo, c("rev-parse", "--verify", "--quiet", paste0(f$base, "^{commit}")), global = TRUE)
  if (!grepl("^[0-9a-f]{40}$", base)) stop("base did not resolve to a commit sha: ", base, call. = FALSE)

  src_exclude <- git_one(f$repo, c("rev-parse", "--path-format=absolute", "--git-path", "info/exclude"), global = TRUE)
  excl <- if (file.exists(src_exclude)) readBin(src_exclude, "raw", file.size(src_exclude)) else raw()
  # N2: the excludes file goes ahead of info/exclude, which outranks it. NB1: git skips a UTF-8 BOM only at the very
  # start of a file, so each part loses its own leading BOM and ends with a newline before the next part starts.
  rule_part <- function(b) {
    if (length(b) >= 3L && identical(b[1:3], as.raw(c(0xEF, 0xBB, 0xBF)))) b <- b[-(1:3)]
    if (length(b) && b[length(b)] != as.raw(10L)) b <- c(b, as.raw(10L))
    b
  }
  excl <- c(rule_part(source_excludes_file(f$repo)), rule_part(excl))

  git_raw(p$run, c("clone", "-c", "core.autocrlf=false", "-c", "core.longpaths=true", "--no-hardlinks",
                   "--no-checkout", "--", f$repo, p$ws))
  git_raw(p$ws, c("checkout", "-q", "--detach", base), ws = TRUE)
  git_raw(p$ws, c("remote", "remove", "origin"), ws = TRUE)
  if (!identical(git_one(p$ws, c("rev-parse", "HEAD"), ws = TRUE), base)) stop("the workspace is not at ", base, call. = FALSE)

  # Ignore rules (rulings C1, N2): ws\ gets the source's excludes file and info/exclude (`excl`) plus the anchored
  # /.relay/ (M3); the rules at base (`excl` and base's .gitignore files) go to base_rules_dir(), out of the workspace.
  rules <- base_rules_dir(run_id)
  dir.create(rules, showWarnings = FALSE)
  git_raw(rules, c("init", "-q"))
  for (g in c(file.path(p$ws, ".git"), file.path(rules, ".git"))) {
    dir.create(file.path(g, "info"), showWarnings = FALSE)
    writeBin(excl, file.path(g, "info", "exclude"))
  }
  add_exclude(file.path(p$ws, ".git"), "/.relay/")
  tree <- git_z(p$ws, c("ls-tree", "-r", "-z", "--full-tree", base), ws = TRUE)   # "<mode> <type> <sha>\t<path>"
  meta <- sub("\t.*$", "", tree); path <- sub("^[^\t]*\t", "", tree)
  for (k in which(tolower(basename(path)) == ".gitignore" & grepl("^100(644|755) blob [0-9a-f]{40}$", meta))) {
    target <- file.path(rules, path[k])
    dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)
    writeBin(git_raw(p$ws, c("cat-file", "blob", sub("^.* ", "", meta[k])), ws = TRUE), target)
  }
  update_state(run_id, base_sha = base)

  git_raw(p$review, c("init", "-q"))
  for (kv in list(c("core.autocrlf", "false"), c("core.longpaths", "true"), c("user.name", "relay"),
                  c("user.email", "relay@localhost"), c("commit.gpgsign", "false"), c("core.hooksPath", "NUL"))) {
    git_raw(p$review, c("config", "--local", kv[1], kv[2]))
  }
  add_exclude(file.path(p$review, ".git"), REVIEW_EXCLUDES)
  write_lf(REVIEW_ATTRIBUTES, file.path(p$review, ".git", "info", "attributes"))
  sync_review(run_id)
  git_raw(p$review, c("commit", "-q", "--allow-empty", "-m", "base"))
  invisible(base)
}

# Put the brief, the newest spec and the newest plan (if there is one) into ws\.relay\ as BRIEF.md, SPEC.md,
# PLAN.md. .relay\ is excluded from the workspace's git, so it never counts as a change. With no plan file yet,
# an existing .relay\PLAN.md (Qwen's own draft in a plan step) is left alone.
refresh_relay_files <- function(run_id) {
  p <- run_paths(run_id)
  if (!dir.exists(p$ws)) stop("no workspace for run ", run_id, ": ", p$ws, call. = FALSE)
  rel <- native_file(p$ws, ".relay")
  dir.create(rel, showWarnings = FALSE)
  copy <- function(from, name) {
    if (!isTRUE(file.copy(from, native_file(rel, name), overwrite = TRUE))) stop("could not copy ", from, " to ", rel, call. = FALSE)
  }
  copy(p$brief, "BRIEF.md")
  copy(newest_spec(run_id), "SPEC.md")
  plan <- newest_numbered(p$plan, "PLAN")
  if (!is.null(plan)) copy(plan, "PLAN.md")
  invisible(rel)
}

# Make review\ a copy of the workspace and stage it (no commit). The copy step decides what is in review\: what
# `git ls-files --cached --others --exclude-standard` lists in ws\ (a listed folder, a nested repo or gitlink,
# expanded into its files), minus anything under a .git folder and minus left_out() files (.relay\; for paths not
# tracked at base, STRAY_IGNORE matches and files the current rules or the rules at base ignore, even when Qwen
# force-added them). A tracked file deleted in the workspace (`ls-files --deleted`) is deleted here; any other
# listed path R cannot see is an error. Staging uses --force so that a base-tracked file the review repo's
# copied .gitignore matches is still staged; REVIEW_EXCLUDES filters nothing that the copy step let through.
sync_review <- function(run_id) {
  p <- run_paths(run_id)
  if (!dir.exists(file.path(p$review, ".git"))) {
    stop("review repo missing at ", p$review, " (no .git folder); nothing was wiped", call. = FALSE)
  }
  listed <- unique(git_z(p$ws, c("ls-files", "-z", "--cached", "--others", "--exclude-standard"), ws = TRUE))
  unsafe <- grepl("(^|/)\\.\\.(/|$)|^/|^[A-Za-z]:|\\\\", listed)
  if (any(unsafe)) stop("git listed a path that is not a plain relative path: ", listed[unsafe][1], call. = FALSE)
  rel <- expand_listed(p$ws, listed[!grepl("(^|/)\\.git(/|$)", listed, ignore.case = TRUE)])$path
  rel <- rel[!left_out(run_id, rel)]
  rel <- must_see(p$ws, rel[!rel %in% git_z(p$ws, c("ls-files", "-z", "--deleted"), ws = TRUE)])

  old <- list.files(p$review, all.files = TRUE, no.. = TRUE, full.names = TRUE)
  old <- old[basename(old) != ".git"]
  unlink(old, recursive = TRUE, force = TRUE, expand = FALSE)   # expand = FALSE: a name like a[1].txt is not a glob
  if (any(file.exists(old))) stop("could not clear ", p$review, " (is a program holding a file open?)", call. = FALSE)

  if (length(rel)) {
    dest <- file.path(p$review, rel)
    for (d in unique(dirname(dest))) dir.create(d, recursive = TRUE, showWarnings = FALSE)
    ok <- file.copy(file.path(p$ws, rel), dest, overwrite = TRUE)
    if (!all(ok)) stop("could not copy ", sum(!ok), " file(s) into the review repo, first: ", rel[!ok][1], call. = FALSE)
  }
  git_raw(p$review, c("add", "-A", "--force"))
  invisible(rel)
}

# One commit per round (call it after the checks and any retry): sync, then commit `label`, empty if need be.
snapshot <- function(run_id, label) {
  p <- run_paths(run_id)
  if (!is.character(label) || length(label) != 1L || is.na(label) || !nzchar(label)) stop("label must be one non-empty string", call. = FALSE)
  sync_review(run_id)
  parent <- git_one(p$review, c("rev-parse", "HEAD"))
  git_raw(p$review, c("commit", "-q", "--allow-empty", "-m", label))
  list(commit = git_one(p$review, c("rev-parse", "HEAD")), parent = parent)
}

# --- new files ----------------------------------------------------------------------------------------------------

# Files in the workspace that are not at base: added since base (committed, staged or not; a rename counts as
# new under its new name), plus untracked files and ignored files. `ignored = TRUE` when git status reports the
# file ignored or the current rules or the rules at base ignore it, index membership aside (ruling C1): such files
# never reach review\ or a diff, but the stray check must see them. A listed folder (nested repo, gitlink) is
# expanded into its files; a listed path R cannot see is an error. The relay's RELAY_FILES are left out; anything
# else Qwen writes under .relay\ is new. Returns a data frame: path ("/" separators), size (bytes), ignored.
new_files <- function(run_id) {
  p <- run_paths(run_id)
  base <- base_sha(run_id)
  # --ignore-submodules=dirty (N1): git neither looks inside a gitlinked repo (whose own config it would obey) nor
  # lets .gitmodules or diff.ignoreSubmodules hide a gitlink; `A sub` is still listed and expanded below.
  ns <- git_z(p$ws, c("diff", "--name-status", "-z", "--no-renames", "--no-ext-diff", "--ignore-submodules=dirty",
                      base, "--"), ws = TRUE)
  if (length(ns) %% 2L != 0L) stop("unexpected `git diff --name-status -z` output (", length(ns), " tokens)", call. = FALSE)
  added <- ns[seq_along(ns) %% 2L == 0L][ns[seq_along(ns) %% 2L == 1L] == "A"]

  st <- git_z(p$ws, c("status", "--porcelain", "-z", "--untracked-files=all", "--ignored", "--ignore-submodules=dirty"),
              ws = TRUE)
  take <- logical(length(st))
  i <- 1L
  while (i <= length(st)) {
    xy <- substr(st[i], 1L, 2L)
    take[i] <- xy %in% c("??", "!!")
    i <- i + if (grepl("[RC]", xy)) 2L else 1L      # a rename or copy entry carries its old path as a second token
  }
  paths <- c(added, substring(st[take], 4L))
  ignored <- c(rep(FALSE, length(added)), startsWith(st[take], "!!"))

  ex <- expand_listed(p$ws, paths)
  paths <- ex$path; ignored <- ignored[ex$from]
  keep <- !paths %in% RELAY_FILES & !duplicated(paths)
  paths <- must_see(p$ws, paths[keep]); ignored <- ignored[keep] | ignored_either(run_id, paths)
  o <- order(paths)
  data.frame(path = paths[o], size = as.numeric(file.size(file.path(p$ws, paths[o]))), ignored = ignored[o],
             stringsAsFactors = FALSE)
}

# --- diffs ---------------------------------------------------------------------------------------------------------

# Split paths into groups whose command line stays well under Windows' 32,767-character limit.
chunk_paths <- function(paths, max_chars = 8000L) {
  if (!length(paths)) return(list())
  size <- nchar(paths, type = "bytes") + 3L
  unname(split(paths, (cumsum(size) - size) %/% max_chars))
}

# The text the reviewer gets as DIFF.txt, from the review repo: a BASE/HEAD line, `git log --oneline -1`, the
# full `git diff --stat=160`, then the hunks (15 lines of context) of the changed paths minus `exclude` (the stray
# files) and minus every left_out() path (.relay\; for paths not tracked at base, STRAY_IGNORE matches and paths the
# current or the base ignore rules match). Excluded paths appear in the stat only. `hide` paths (a governed source's
# changed paths outside push_dirs) appear in neither: the stat is taken over the other changed paths. When nothing
# is left to show the hunk section is empty (never the whole diff). `from = "base"` is the review repo's root commit.
diff_text <- function(run_id, from, to = "HEAD", exclude = character(), hide = character()) {
  p <- run_paths(run_id)
  resolve <- function(rev) {
    if (!is.character(rev) || length(rev) != 1L || is.na(rev) || !nzchar(rev) || grepl("^-|[[:cntrl:]]", rev)) {
      stop("not a usable revision: ", paste(format(rev), collapse = " "), call. = FALSE)
    }
    sha <- tryCatch(git_one(p$review, c("rev-parse", "--verify", "--quiet", paste0(rev, "^{commit}"))), error = function(e) "")
    if (!grepl("^[0-9a-f]{40}$", sha)) stop("revision does not name a commit in the review repo: ", rev, call. = FALSE)
    sha
  }
  to_sha <- resolve(to)
  from_sha <- if (identical(from, "base")) git_one(p$review, c("rev-list", "--max-parents=0", to_sha)) else resolve(from)

  changed <- git_z(p$review, c("diff", "--name-only", "-z", "--no-renames", "--no-ext-diff", from_sha, to_sha, "--"))
  hide <- gsub("\\\\", "/", hide)
  stat <- if (!length(hide)) {
    git_lines(p$review, c("diff", "--no-color", "--no-ext-diff", "--no-renames", "--stat=160", from_sha, to_sha, "--"))
  } else {
    # The stat of the changed paths that are not hidden, one git call per chunk; the chunks' summary lines are added up.
    parts <- lapply(chunk_paths(setdiff(changed, hide)), function(chunk) {
      git_lines(p$review, c("diff", "--no-color", "--no-ext-diff", "--no-renames", "--stat=160", from_sha, to_sha, "--", chunk))
    })
    parts <- parts[lengths(parts) > 0L]
    n <- function(pattern) sum(vapply(parts, function(x) {
      m <- regmatches(x[length(x)], regexec(pattern, x[length(x)]))[[1]]
      if (length(m) == 2L) as.numeric(m[2]) else 0
    }, 0))
    files <- n("([0-9]+) files? changed"); ins <- n("([0-9]+) insertions?\\(\\+\\)"); del <- n("([0-9]+) deletions?\\(-\\)")
    if (!length(parts)) character() else c(unlist(lapply(parts, function(x) x[-length(x)])),
      paste0(sprintf(" %d file%s changed", files, if (files == 1) "" else "s"),
             if (ins > 0) sprintf(", %d insertion%s(+)", ins, if (ins == 1) "" else "s"),
             if (del > 0) sprintf(", %d deletion%s(-)", del, if (del == 1) "" else "s")))
  }
  show <- setdiff(changed[!left_out(run_id, changed)], gsub("\\\\", "/", c(exclude, hide)))
  hunks <- unlist(lapply(chunk_paths(show), function(chunk) {
    git_lines(p$review, c("diff", "-U15", "--no-color", "--no-ext-diff", "--no-textconv", "--no-renames",
                          from_sha, to_sha, "--", chunk))
  }), use.names = FALSE)
  if (is.null(hunks)) hunks <- character()

  c(sprintf("BASE: %s  HEAD: %s", from_sha, to_sha), "",
    git_lines(p$review, c("log", "--oneline", "--no-decorate", "-1", to_sha)), "",
    stat, "",
    hunks)
}

# --- taking the work into the source repo (dry-run fix 6, Part C) ----------------------------------------------------

# Does refs/heads/<branch> exist in the source repo `repo`?
source_branch_exists <- function(repo, branch) {
  length(git_lines(repo, c("rev-parse", "--verify", "--quiet", paste0("refs/heads/", branch)), ok = 0:1,
                   flags = TAKE_GIT_FLAGS)) > 0L
}

# Branches below refs/heads/<branch>/ in `repo` (each would block refs/heads/<branch>).
source_branches_below <- function(repo, branch) {
  git_lines(repo, c("for-each-ref", "--format=%(refname)", paste0("refs/heads/", branch, "/")), flags = TAKE_GIT_FLAGS)
}

# git flags for every take call on the source repo: the relay's flags, no optional locks, and no split index (a repo-local
# core.splitIndex would make the temporary index write sharedindex.* into the source's .git; round 1, M1).
TAKE_GIT_FLAGS <- c("--no-optional-locks", GIT_FLAGS, "-c", "core.splitIndex=false")

# Said (counts only) in take's output and commit message when stray files were left out (second final review B2).
TAKE_STRAY_SENTENCE <- paste("%d new file(s) the reviewer saw only by name (stray: not part of the planned work, or larger than 200 KB)",
                             "were left out, because no reviewer read them; copy them by hand from the clone if you want them",
                             "(list: logs/take_stray_files.txt in the run folder).")

# Said (counts only) in take's output and commit message when changed paths outside push_dirs were left at base (round 1,
# I3): the reviewer never saw them, so they are not part of the approved tree.
TAKE_OUTSIDE_SENTENCE <- paste("%d changed file(s) outside the shared folders were left at the base version, because no reviewer",
                               "saw them; copy them by hand from the clone if you want them (list: logs/outside_push_dirs.txt in",
                               "the run folder).")

# The source repo's own identity for the take commit, read with its normal config (local, global, system), read only
# (round 1, M6): c(name, email), each NA when unset.
source_identity <- function(repo) {
  get <- function(key) {
    x <- git_lines(repo, c("config", "--get", key), ok = 0:1, global = TRUE,
                   flags = c("--no-optional-locks", "--no-replace-objects", GIT_SOURCE_FLAGS))
    if (length(x) && nzchar(x[length(x)])) x[length(x)] else NA_character_
  }
  c(name = get("user.name"), email = get("user.email"))
}

# The only write to a source repo, made for `relay take` (cmd_take(); Carl runs it, never the driver). Creates
# refs/heads/<branch> in `repo` holding one commit whose parent is the run's base commit and whose tree is base's tree with
# every path the review repo changed between its root commit (base) and `reviewed` set to `reviewed`'s content, or
# removed: the tree the last review saw, on the source's own base. A path outside push_dirs (a governed source) keeps
# base's version: no reviewer saw it (round 1, I3); its names go to logs\outside_push_dirs.txt only, and the message says
# how many (TAKE_OUTSIDE_SENTENCE).
# Each changed file is stored by a real `git add` (rounds 1 and 2, I2 and N1): the review repo's bytes are written into a
# temporary work tree and checked against the review blob's sha (no filters; fail closed), then added into the temporary
# index read from base under base's attributes (`--attr-source=<base>`, plus the repo's .git/info/attributes) with
# core.filemode off: text=auto and eol attributes normalise line endings, a blob already committed with CRLF stays CRLF,
# and a changed file keeps base's mode (the review repo has no executable bit), as `git add` in the source would do;
# core.autocrlf stays pinned off and the global config shut out, as in every relay git call. Refusals, before anything is
# written (list(refuse = <why>)): nothing a reviewer saw changed (every change outside push_dirs, or none at all: round 2,
# N2), a changed path that base holds as a link or a submodule, or one with a filter (LFS) or a working-tree encoding set
# at base (git add must never run a filter).
# A stray file (stray_files(): an unplanned new file or a new file over the size cap, which the review packet only named)
# is left out the same way (second final review B2): its names go to logs\take_stray_files.txt only, and the message
# says how many (TAKE_STRAY_SENTENCE).
# Built in a temporary index (GIT_INDEX_FILE) and work tree (GIT_WORK_TREE), so the source's index, working tree, HEAD,
# current branch, stash and config are never touched: only objects, the branch and its reflog are added. The branch is created only if it does not
# exist (update-ref against the zero sha). git runs with TAKE_GIT_FLAGS, without the global and system config: no hooks,
# no signing. Author and committer are `identity` (source_identity()). The message names the run, the review file
# (`review_name`) and the base commit and ends with the trailer `Relay-Run: <run id>`.
# Returns list(commit, outside = the number of paths outside push_dirs left at base, stray = the number of stray files
# left out).
take_branch <- function(run_id, repo, branch, reviewed, review_name, identity) {
  p <- run_paths(run_id)
  st <- read_state(run_id)
  base <- base_sha(run_id)
  flags <- TAKE_GIT_FLAGS
  src <- function(args, ...) git_raw(repo, args, flags = flags, ...)
  root <- git_one(p$review, c("rev-list", "--max-parents=0", reviewed))
  x <- git_z(p$review, c("diff-tree", "-r", "-z", "--no-renames", "--no-ext-diff", root, reviewed))
  if (length(x) %% 2L != 0L) stop("unexpected `git diff-tree -z` output in the review repo", call. = FALSE)
  meta <- strsplit(sub("^:", "", x[seq_along(x) %% 2L == 1L]), " ", fixed = TRUE)
  path <- x[seq_along(x) %% 2L == 0L]
  status <- vapply(meta, `[`, "", 5L); blob <- vapply(meta, `[`, "", 4L)
  if (!all(status %in% c("A", "M", "D", "T"))) stop("the review repo's change holds an unexpected status", call. = FALSE)

  outside <- outside_push_dirs(st, path)                 # never shown to a reviewer: left at base (I3)
  if (!is.null(st$push_dirs)) write_lf(outside, native_file(p$logs, "outside_push_dirs.txt"))
  # Stray files (unplanned new files, new files over the size cap): the review packet named them in CHECKS.md and left
  # their hunks out of DIFF.txt, so no reviewer read them; left at base too (second final review B2). The clone equals the
  # reviewed tree here (cmd_take() checked), so stray_files() lists what the last review's packet listed.
  stray <- setdiff(intersect(stray_files(run_id, plan_text = newest_plan_text(run_id),
                                         brief_text = paste(read_lines_lenient(p$brief), collapse = "\n"))$path, path), outside)
  write_lf(stray, native_file(p$logs, "take_stray_files.txt"))
  take <- !path %in% c(outside, stray)
  path <- path[take]; status <- status[take]; blob <- blob[take]
  if (!length(path)) {                                   # nothing a reviewer saw changed (round 2, N2)
    return(list(refuse = if (length(stray)) {
      sprintf(paste("nothing to take: all %d changed file(s) are stray (new files the reviewer saw only by name)%s, and no",
                    "reviewer read them; copy them by hand from the clone if you want them (list: logs/take_stray_files.txt",
                    "in the run folder%s)"), length(outside) + length(stray),
              if (length(outside)) " or outside the shared folders" else "",
              if (length(outside)) ", and logs/outside_push_dirs.txt" else "")
    } else if (length(outside)) {
      sprintf(paste("nothing to take: all %d changed file(s) are outside the shared folders and no reviewer saw them; copy",
                    "them by hand from the clone if you want them (list: logs/outside_push_dirs.txt in the run folder)"), length(outside))
    } else "nothing to take: the approved tree does not differ from the run's base commit"))
  }
  gone <- status == "D"
  keep <- which(!gone)

  at_base <- git_z(repo, c("ls-tree", "-r", "-z", "--full-tree", base), flags = flags)   # "<mode> <type> <sha>\t<path>"
  base_mode <- stats::setNames(sub(" .*$", "", at_base), sub("^[^\t]*\t", "", at_base))
  if (any(path %in% names(base_mode) & !base_mode[path] %in% c("100644", "100755"))) {
    return(list(refuse = "a changed path is a link or a submodule at the base commit, which take cannot store as the clone holds it"))
  }
  attrs <- unlist(lapply(chunk_paths(path[keep]), function(chunk) {
    git_z(repo, c("check-attr", "-z", paste0("--source=", base), "filter", "working-tree-encoding", "--", chunk), flags = flags)
  }), use.names = FALSE)                                 # path, attribute, value, ...
  values <- attrs[seq_along(attrs) %% 3L == 0L]
  if (any(!values %in% c("unspecified", "unset"))) {
    return(list(refuse = "a changed path has a filter or a working-tree encoding set at the base commit (.gitattributes), and take runs no filter"))
  }

  tmp <- tempfile("relay-take-")
  dir.create(tmp)
  on.exit(unlink(tmp, recursive = TRUE, force = TRUE), add = TRUE)
  index <- c(GIT_INDEX_FILE = file.path(tmp, "index", fsep = "\\"))
  src(c("read-tree", base), env_extra = index)
  for (chunk in chunk_paths(path[gone])) src(c("update-index", "--force-remove", "--", chunk), env_extra = index)
  if (length(keep)) {
    # The approved bytes in a temporary work tree, each checked against the review blob's sha (no filters; fail closed) ...
    wt <- file.path(tmp, "wt", fsep = "\\")
    files <- file.path(wt, path[keep])
    for (d in unique(dirname(files))) dir.create(d, recursive = TRUE, showWarnings = FALSE)
    for (k in seq_along(keep)) writeBin(git_raw(p$review, c("cat-file", "blob", blob[keep[k]])), files[k])
    raw_sha <- as.character(unlist(lapply(chunk_paths(files), function(chunk) {
      sub("\r$", "", strsplit(raw_text(src(c("hash-object", "--no-filters", "--", chunk))), "\n", fixed = TRUE)[[1]])
    }), use.names = FALSE))
    if (!identical(raw_sha, blob[keep])) stop("a blob copied from the review repo did not have the review repo's sha", call. = FALSE)
    # ... then a real `git add` into the temporary index read from base (round 2, N1): base's attributes, the CRLF a blob in
    # that index already holds, and base's mode (core.filemode off) are kept as `git add` in the source keeps them. --force:
    # which files are taken was decided by the review, not by ignore rules.
    git_dir <- git_one(repo, c("rev-parse", "--absolute-git-dir"), flags = flags)
    tree_env <- c(index, GIT_DIR = native_path(git_dir), GIT_WORK_TREE = wt)
    for (chunk in chunk_paths(path[keep])) {
      git_raw(wt, c("add", "--force", "--", chunk), env_extra = tree_env,
              flags = c(flags, "-c", "core.filemode=false", "-c", "core.symlinks=false", paste0("--attr-source=", base)))
    }
  }
  tree <- git_one(repo, "write-tree", flags = flags, env_extra = index)
  message <- c(paste("relay take: run", run_id),
               sprintf("The tree the last Opus review approved (logs/%s in the run folder), as one commit on the run's base commit %s.",
                       review_name, base),
               if (length(outside)) sprintf(TAKE_OUTSIDE_SENTENCE, length(outside)),
               if (length(stray)) sprintf(TAKE_STRAY_SENTENCE, length(stray)),
               paste("Relay-Run:", run_id))
  who <- c(GIT_AUTHOR_NAME = identity[["name"]], GIT_AUTHOR_EMAIL = identity[["email"]],
           GIT_COMMITTER_NAME = identity[["name"]], GIT_COMMITTER_EMAIL = identity[["email"]])
  commit <- git_one(repo, c("commit-tree", tree, "-p", base, as.vector(rbind("-m", message))), flags = flags, env_extra = who)
  src(c("update-ref", "-m", "relay take", paste0("refs/heads/", branch), commit, strrep("0", nchar(commit))))
  list(commit = commit, outside = length(outside), stray = length(stray))
}
