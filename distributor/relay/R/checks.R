# The scripted checks the relay runs after each Qwen round (test counts, stray files, plain-language fails), and the
# outside-world fingerprints that detect changes to guards and config made outside the workspace.
# Fingerprint code hashes file contents, and lists size and mtime for the files of a skill's .venv that it does not
# read: it never prints or logs a file's content, and it never reads the opencode auth file (not in any list here).

# --- test counts ------------------------------------------------------------------------------------------------

CHECKS_TEST_TIMEOUT_S <- 45 * 60      # the brief's test command may run this long
STRAY_MAX_BYTES <- 200 * 1024         # any new file larger than this is stray, planned or not
# A new test file anywhere under tests/ or test/ is never stray (it is the work Qwen was asked to do): test-x / test_x,
# or x_test / x-test / x.test, in R, Python, JavaScript, TypeScript or shell. Data files and helpers there need a name.
STRAY_TEST_PATTERN <- "(^|/)tests?/.*(test[-_][^/]*|[-_.]test)\\.(R|r|py|js|mjs|cjs|ts|sh|ps1)$"
# The wording of run_checks()' fails that review.R's packet_checks_lines() has to recognise (it cuts the stray segment,
# which names files, out of the `fails` line it copies into CHECKS.md): one definition, used in both places.
CHECKS_STRAY_LEAD <- "new files that are not part of the planned work: "
CHECKS_FAIL_TIMEOUT <- "you ran out of time before finishing, so there is no final report"
CHECKS_FAIL_NO_REPORT <- "no final message reporting what was done"
CHECKS_FAIL_EMPTY_DIFF <- "empty diff: no file changed in this round"   # the driver stops on it after the retry

# The lines of a text file for a parser: bytes read as they are, NUL dropped, invalid UTF-8 replaced by "?",
# every CR removed (ruling A3). A missing file is character(0). Unlike read_text_lines() it never errors on bytes
# a test command or a model wrote.
read_lines_lenient <- function(path) {
  if (is.null(path) || !file.exists(path) || dir.exists(path)) return(character())
  n <- file.size(path)
  if (!n) return(character())
  lines_lenient(readBin(path, "raw", n))
}

# The same for bytes already read (a caller that checked their sha first: review.R write_packet()).
lines_lenient <- function(bytes) {
  if (!length(bytes)) return(character())
  x <- raw_text(bytes)
  if (!nzchar(x)) return(character())
  gsub("\r", "", strsplit(x, "\n", fixed = TRUE)[[1]], fixed = TRUE)
}

# c(passed =, failed =) from the last "<N> passed, <M> failed" in `lines` (CR removed first), or NULL.
parse_counts <- function(lines) {
  lines <- gsub("\r", "", as.character(lines), fixed = TRUE)
  pattern <- "[0-9]+ passed, [0-9]+ failed"
  hit <- grep(pattern, lines)
  if (!length(hit)) return(NULL)
  found <- regmatches(lines[max(hit)], gregexpr(pattern, lines[max(hit)]))[[1]]
  last <- found[length(found)]
  c(passed = as.numeric(sub(" passed, .*$", "", last)), failed = as.numeric(sub("^.* passed, ([0-9]+) failed$", "\\1", last)))
}

# Run the brief's test_command on a copy of `dir` (without .git) in the run's chk\ folder: `bash -c <command>` with
# the run's child_env and R's bin folder first on PATH. stdout and stderr go to logs\<label>.test.{out,err}.txt.
# The counts line is looked for in stdout, then stderr. ran = FALSE when no counts line appears or the command
# timed out (counts printed before a timeout are not trusted: the suite did not finish).
# Returns list(passed, failed, ran, log); passed and failed are NA when ran is FALSE.
test_counts <- function(run_id, dir, label = "tests", timeout_s = CHECKS_TEST_TIMEOUT_S) {
  p <- run_paths(run_id)
  command <- read_brief(p$brief)$fields$test_command
  if (!is.character(command) || length(command) != 1L || !nzchar(command)) {
    stop("the brief of run ", run_id, " has no test_command", call. = FALSE)
  }
  unlink(p$chk, recursive = TRUE, force = TRUE, expand = FALSE)
  if (file.exists(p$chk)) stop("could not clear ", p$chk, " (is a program holding a file open?)", call. = FALSE)
  if (!dir.create(p$chk)) stop("could not create ", p$chk, call. = FALSE)
  entries <- list.files(dir, all.files = TRUE, no.. = TRUE, full.names = TRUE)
  entries <- entries[basename(entries) != ".git"]
  if (!all(file.copy(entries, p$chk, recursive = TRUE))) stop("could not copy ", dir, " to ", p$chk, call. = FALSE)

  out <- native_file(p$logs, paste0(label, ".test.out.txt"))
  err <- native_file(p$logs, paste0(label, ".test.err.txt"))
  path <- paste(native_path(R.home("bin")), Sys.getenv("PATH"), sep = ";")
  r <- run_prog("bash", c("-c", command), wd = p$chk, env = child_env(run_id, extra = c(PATH = path)),
                timeout = timeout_s, stdout = out, stderr = err)
  counts <- if (isTRUE(r$timed_out)) NULL else {
    parse_counts(read_lines_lenient(out)) %||% parse_counts(read_lines_lenient(err))
  }
  list(passed = if (is.null(counts)) NA_real_ else counts[["passed"]],
       failed = if (is.null(counts)) NA_real_ else counts[["failed"]],
       ran = !is.null(counts), log = out)
}

# --- stray files ------------------------------------------------------------------------------------------------

# Whether `text` names the relative path `path`: the whole path, not part of a longer one (src/R/x.R does not name
# R/x.R, R/x.R.bak is not R/x.R). Backslashes in the text count as "/" and a leading "./" is dropped.
names_path <- function(text, path) {
  pattern <- paste0("(?<![A-Za-z0-9_./\\-])\\Q", path, "\\E(?![A-Za-z0-9_/\\-]|\\.[A-Za-z0-9_])")
  grepl(pattern, text, perl = TRUE)
}

# Whether `text` names the new file `path`: its whole path, or a trailing part of two or more path parts that no other
# entry of `all_new` ends with (so src/R/f.R is not named by "R/f.R" when R/f.R is also new, and a bare file name never
# counts).
names_new_file <- function(text, path, all_new) {
  if (names_path(text, path)) return(TRUE)
  parts <- strsplit(path, "/", fixed = TRUE)[[1]]
  n <- length(parts)
  if (n < 3L) return(FALSE)                         # with two parts the shortest form is the whole path
  others <- setdiff(all_new, path)
  for (i in 2:(n - 1L)) {
    short <- paste(parts[i:n], collapse = "/")
    if (!names_path(text, short)) next
    if (!any(others == short | endsWith(others, paste0("/", short)))) return(TRUE)
  }
  FALSE
}

# The new files in the workspace that are neither part of the planned work nor tool output: data frame
# path, size, reason. Tool output (STRAY_IGNORE) is never stray. A new file the project's ignore rules hide is
# always stray ("ignored by the project"): the reviewer cannot see it. Otherwise a file is stray when it is larger
# than STRAY_MAX_BYTES, or when the brief, the plan and the newest spec do not name it and it is not a test file.
# A name is the whole path, or a short form of at least two trailing parts (lib/core.py for pkg/scripts/lib/core.py)
# that no other new file also ends with. The ignore status comes from new_files(); it is not derived again here.
stray_files <- function(run_id, plan_text, brief_text) {
  nf <- new_files(run_id)
  nf <- nf[!is_stray_ignored(nf$path), , drop = FALSE]
  spec_text <- tryCatch(paste(read_lines_lenient(newest_spec(run_id)), collapse = "\n"), error = function(e) "")
  text <- enc2utf8(paste(c(as.character(plan_text), as.character(brief_text), spec_text), collapse = "\n"))
  text <- gsub("\\", "/", text, fixed = TRUE)
  text <- gsub("(?<![A-Za-z0-9_.\\-/])\\./", "", text, perl = TRUE)
  reason <- vapply(seq_len(nrow(nf)), function(i) {
    if (isTRUE(nf$ignored[i])) return("ignored by the project")
    if (isTRUE(nf$size[i] > STRAY_MAX_BYTES)) return("larger than 200 KB")
    if (grepl(STRAY_TEST_PATTERN, nf$path[i]) || names_new_file(text, nf$path[i], nf$path)) return(NA_character_)
    "not named in the brief, the plan or the spec"
  }, "")
  keep <- !is.na(reason)
  data.frame(path = nf$path[keep], size = nf$size[keep], reason = reason[keep], stringsAsFactors = FALSE)
}

# --- one round's checks -----------------------------------------------------------------------------------------

# The text of the newest approved plan (plan\PLAN-v<n>.md), or "".
newest_plan_text <- function(run_id) {
  f <- newest_numbered(run_paths(run_id)$plan, "PLAN")
  if (is.null(f)) "" else paste(read_lines_lenient(f), collapse = "\n")
}

# Checks on the workspace after one Qwen round (before snapshot()). `qwen` is a qwen_round() result: timed_out and
# report_file. Returns list(fails, counts, stray, stray_count, report_ok); `fails` are plain-language sentences (as in
# Stage 1's qwen_round.sh): empty diff; suite did not run; more failing tests than at base (state$base_counts, which
# must exist: an error otherwise); stray files (named: Qwen's own file names, so `fails` is NOT what Qwen is shown, see
# fails_for_qwen()); timed out; no final report. Also writes logs\<label>.checks.txt (names and counts only, never
# file contents). stray_count = nrow(stray): the one number fails_for_qwen() takes.
run_checks <- function(run_id, label, qwen) {
  if (!is.character(label) || length(label) != 1L || is.na(label) || !grepl("^[A-Za-z0-9][A-Za-z0-9._-]*$", label)) {
    stop("label must be one plain file-name word; got: ", paste(format(label), collapse = " "), call. = FALSE)
  }
  p <- run_paths(run_id)
  base <- read_state(run_id)$base_counts
  if (!is.list(base) || !is.numeric(base$passed) || !is.numeric(base$failed)) {
    stop("state of run ", run_id, " holds no base_counts (passed, failed); the starting code's tests have not run", call. = FALSE)
  }

  sync_review(run_id)
  changed <- git_z(p$review, c("diff", "--cached", "--name-only", "-z", "--no-renames", "HEAD", "--"))
  counts <- test_counts(run_id, p$ws, label = label)
  stray <- stray_files(run_id, plan_text = newest_plan_text(run_id),
                       brief_text = paste(read_lines_lenient(p$brief), collapse = "\n"))
  timed_out <- isTRUE(qwen$timed_out)
  rf <- qwen$report_file
  report_ok <- !timed_out && is.character(rf) && length(rf) == 1L && !is.na(rf) && file.exists(rf) && !dir.exists(rf) &&
    any(!readBin(rf, "raw", file.size(rf)) %in% as.raw(c(9L, 10L, 13L, 32L)))

  fails <- character()
  if (!length(changed)) fails <- c(fails, CHECKS_FAIL_EMPTY_DIFF)
  if (!counts$ran) {
    fails <- c(fails, "the test suite did not run (a load or collection error, or it ran out of time)")
  } else if (counts$failed > base$failed) {
    fails <- c(fails, sprintf("the test suite has %d failing tests, the starting code had %d", as.integer(counts$failed),
                              as.integer(base$failed)))
  }
  if (nrow(stray)) {
    shown <- utils::head(sprintf("%s (%s)", stray$path, stray$reason), 15L)
    more <- if (nrow(stray) > 15L) sprintf(" and %d more", nrow(stray) - 15L) else ""
    fails <- c(fails, paste0(CHECKS_STRAY_LEAD, paste(shown, collapse = ", "), more))
  }
  if (timed_out) {
    fails <- c(fails, CHECKS_FAIL_TIMEOUT)
  } else if (!report_ok) {
    fails <- c(fails, CHECKS_FAIL_NO_REPORT)
  }

  write_lf(c(sprintf("tests passed %s failed %s ran %s (base passed %d failed %d)", format(counts$passed), format(counts$failed),
                     if (counts$ran) "yes" else "no", as.integer(base$passed), as.integer(base$failed)),
             paste("stray", if (nrow(stray)) paste(sprintf("%s (%s)", stray$path, stray$reason), collapse = ", ") else "-"),
             paste("report", if (report_ok) "yes" else "no"),
             paste("fails", if (length(fails)) paste(fails, collapse = "; ") else "none")),
           native_file(p$logs, paste0(label, ".checks.txt")))
  list(fails = fails, counts = counts, stray = stray, stray_count = nrow(stray), report_ok = report_ok)
}

# `fails` (run_checks()) as the relay may paste them into a Qwen prompt: the stray-files sentence, which names files Qwen's
# shell chose (a name can carry data the data guard never saw), is replaced by a fixed sentence holding only
# `stray_count` (run_checks()' stray_count; never parsed back out of the sentence). Every other fail is relay-fixed
# text or numbers and stays, in order. logs\<label>.checks.txt, CHECKS.md and the driver's comparisons keep the
# unchanged `fails`. An error when a stray sentence is present but stray_count is not a positive whole number.
fails_for_qwen <- function(fails, stray_count) {
  is_stray <- startsWith(fails, CHECKS_STRAY_LEAD)
  if (!any(is_stray)) return(fails)
  if (!is.numeric(stray_count) || length(stray_count) != 1L || is.na(stray_count) || stray_count < 1 ||
      stray_count != round(stray_count)) {
    stop("fails_for_qwen(): a stray-files fail needs stray_count, a positive whole number", call. = FALSE)
  }
  fails[is_stray] <- sprintf("%d new file(s) that are not part of the planned work (run `git status --ignored` in the workspace to see them)",
                             as.integer(stray_count))
  fails
}

# --- outside-world fingerprints -----------------------------------------------------------------------------------

# Where the outside-world targets live. Built from USERPROFILE, never from `~` or HOME: launched from PowerShell, R's
# HOME is the OneDrive Documents folder. Overrides (tests): RELAY_CLAUDE_DIR, RELAY_OC_DIR, RELAY_GUARD_DIR,
# RELAY_HOME_DIR (the user's profile folder itself) and RELAY_GIT_DIR (Git for Windows' install folder).
user_dir <- function(var, ...) {
  v <- Sys.getenv(var)
  if (nzchar(v)) return(native_path(v))
  profile <- Sys.getenv("USERPROFILE")
  if (!nzchar(profile)) stop(var, " is not set and USERPROFILE is empty", call. = FALSE)
  file.path(native_path(profile), ..., fsep = "\\")
}
claude_dir <- function() user_dir("RELAY_CLAUDE_DIR", ".claude")
oc_dir <- function() user_dir("RELAY_OC_DIR", ".config", "opencode")
home_dir <- function() user_dir("RELAY_HOME_DIR")
guard_dir <- function() {
  v <- Sys.getenv("RELAY_GUARD_DIR")
  if (nzchar(v)) native_path(v) else file.path(relay_root(), "guard", fsep = "\\")
}
git_install_dir <- function() {
  v <- Sys.getenv("RELAY_GIT_DIR")
  if (nzchar(v)) native_path(v) else file.path(local_app_data(), "Programs", "Git", fsep = "\\")
}

md5_of_raw <- function(bytes) {
  f <- tempfile("relay-fp-")
  on.exit(unlink(f), add = TRUE)
  writeBin(bytes, f)
  unname(tools::md5sum(f))
}
md5_of_text <- function(text) md5_of_raw(charToRaw(enc2utf8(text)))

# md5 of one file; "absent" when it does not exist, "unreadable" when it exists but cannot be hashed.
file_fp <- function(path) {
  if (!file.exists(path) || dir.exists(path)) return("absent")
  x <- unname(tools::md5sum(path))
  if (is.na(x)) "unreadable" else x
}

# md5 of the names and contents of the files under `root` for which keep(relative path) is TRUE; "absent" when
# `root` does not exist. An added, removed, renamed or edited file changes it; a timestamp does not, except where the
# caller lists a file by size and mtime instead of content (skills_sums() does, for the files of a skill's .venv).
# `sums_of(root, rel)` returns one hash per kept file (default md5sum); a caller may normalise some files before
# hashing, or list them by size and mtime instead of content (skills_sums()).
tree_fp <- function(root, keep = function(rel) rep(TRUE, length(rel)),
                    sums_of = function(root, rel) unname(tools::md5sum(file.path(root, rel)))) {
  if (!dir.exists(root)) return("absent")
  rel <- sort(list.files(root, recursive = TRUE, all.files = TRUE, no.. = TRUE), method = "radix")
  rel <- rel[keep(rel)]
  if (!length(rel)) return(md5_of_text(""))
  sums <- sums_of(root, rel)
  sums[is.na(sums)] <- "unreadable"
  md5_of_text(paste0(rel, "\t", sums, collapse = "\n"))
}

# What of ~/.config/opencode the fingerprint covers (rulings T5.1, M6): the whole folder (opencode.jsonc, agent/, tool/,
# command/, plugin/ in any spelling, ...) except opencode.json and AGENTS.md (own entries), node_modules/ (only its
# package.json files), lock files (*.lock, *.lockb, package-lock.json: package managers rewrite them) and top-level
# service.json (opencode 2's background service rewrites it at each start; the relay runs opencode --standalone).
oc_tree_keep <- function(rel) {
  top <- !grepl("/", rel, fixed = TRUE)
  in_modules <- grepl("^node_modules/", rel, ignore.case = TRUE)
  own_entry <- top & tolower(rel) %in% c("opencode.json", "agents.md", "service.json")
  lock <- grepl("\\.(lock|lockb)$", rel, ignore.case = TRUE) | (top & tolower(rel) == "package-lock.json")
  keep_module <- in_modules & tolower(basename(rel)) == "package.json"
  (!in_modules & !own_entry & !lock) | keep_module
}

# What of ~/.claude/skills the stop tier covers: every file except Claude Code's own sync bookkeeping, which it rewrites by
# itself (dry run 1, stage2/FACTS.md): synced/<folder>/.last-complete-round and synced/.bucket-<name> (both files at
# exactly that depth). Case-insensitive. Python caches (*.pyc) are NOT left out: Claude Code sessions no longer write them
# (PYTHONDONTWRITEBYTECODE=1 in ~/.claude/settings.json), so a new or changed .pyc stops the run like any other file.
# Files under a .venv folder inside a skill are kept here too, so a change to them still stops the run: skills_sums()
# lists them (path, size, mtime) instead of hashing their content, because one skill holds a multi-GB Python environment
# and content-hashing it took 1.5-6 minutes per check.
skills_tree_keep <- function(rel) {
  !(grepl("^synced/[^/]+/\\.last-complete-round$", rel, ignore.case = TRUE) |
      grepl("^synced/\\.bucket-[^/]+$", rel, ignore.case = TRUE))
}

# What of ~/.claude/plugins the claude_plugins warning covers: every file except the bookkeeping Claude Code's own processes
# rewrite, the relay's own `claude -p` calls included (dry-run fix 6: the warning reached Carl three times in toy runs 3
# and 4; trial fix 8: the Stage 2 trial's warnings, one of which became a question to Carl): the in-use markers
# cache/<marketplace>/<plugin>/<version>/.in_use/<process id>, the time of their last sweep (.last_inuse_sweep, top level),
# synced/<folder>/.last-complete-round (as for the skills), the two plugin-directory listing caches at the top level
# (plugin-directory-cache-v2.json, plugin-catalog-cache.json: rewritten at every start) and the built-in plugins' UI state
# store/<name>_builtin-<12 hex>.json (rewritten in normal use). Each at exactly that depth and name, case-insensitive.
# Plugin code, manifests, installed_plugins.json, the marketplaces, the sync bucket, any other file under store/ and
# everything else stay in. known_marketplaces.json stays in too, but plugins_sums() hashes it without each entry's
# `lastUpdated` (rewritten at every start), so a new marketplace (a new plugin source) still warns.
plugins_tree_keep <- function(rel) {
  !(grepl("^cache/[^/]+/[^/]+/[^/]+/\\.in_use/[0-9]+$", rel, ignore.case = TRUE) |
      grepl("^\\.last_inuse_sweep$", rel, ignore.case = TRUE) |
      grepl("^synced/[^/]+/\\.last-complete-round$", rel, ignore.case = TRUE) |
      grepl("^(plugin-directory-cache-v2|plugin-catalog-cache)\\.json$", rel, ignore.case = TRUE) |
      grepl("^store/[^/]+_builtin-[0-9a-f]{12}\\.json$", rel, ignore.case = TRUE))
}

# TRUE when `x` (parse_json(simplifyVector = FALSE)) holds, at any depth, an object with a duplicate or an empty key.
# toJSON() writes a duplicate `a` as `a`, `a.1` and an empty key as its position, so such objects would hash like others.
has_ambiguous_keys <- function(x) {
  if (!is.list(x)) return(FALSE)
  nm <- names(x)
  if (!is.null(nm) && (anyDuplicated(nm) > 0L || any(!nzchar(nm)))) return(TRUE)
  any(vapply(x, has_ambiguous_keys, NA))
}

# md5 of "<tag>\t<stable JSON>" of the JSON object in `path` after normalise(parsed object), or NULL when the file is not
# strictly valid JSON (jsonlite::validate(): comments are refused), not a JSON object, holds an object with a duplicate or an
# empty key at any depth, holds a `\u0000` escape or a surrogate escape `\uD800`-`\uDFFF` (any case: jsonlite cuts a
# string at \u0000 and reads a lone surrogate as "?", so two different texts would parse alike; second final review D1),
# or normalise() stops: the caller then hashes the raw bytes, so any change to such a file still
# counts. Numbers to 17 digits. The text is parsed with jsonlite::parse_json(), which never treats it as a path or URL.
JSON_UNSAFE_ESCAPE <- "\\\\u(0000|d[89a-f][0-9a-f]{2})"
normalised_json_sum <- function(path, tag, normalise) {
  tryCatch({
    txt <- rawToChar(readBin(path, "raw", n = file.size(path)))
    if (!isTRUE(jsonlite::validate(txt))) stop("not strictly valid JSON")
    if (grepl(JSON_UNSAFE_ESCAPE, txt, ignore.case = TRUE)) stop("a \\u0000 or surrogate escape")
    x <- jsonlite::parse_json(txt, simplifyVector = FALSE)
    if (!grepl("^\\s*\\{", txt) || !is.list(x)) stop("not a JSON object")
    if (has_ambiguous_keys(x)) stop("a duplicate or empty key")
    x <- normalise(x)
    md5_of_text(paste0(tag, "\t", jsonlite::toJSON(x, auto_unbox = TRUE, null = "null", digits = I(17))))
  }, error = function(e) NULL, warning = function(w) NULL)
}

# A path relative to the skills folder that lies under a .venv folder inside a skill (VENV_IN_SKILL, matched
# case-insensitively): at least one folder above the .venv, so a .venv directly under the skills folder does not match.
VENV_IN_SKILL <- "^[^/]+/(.+/)?\\.venv/"

# The listed sum of a file under a skill's .venv (skills_sums()): "meta:<size in bytes>:<mtime>". The size uses %.0f,
# not %d: file.size() is a double, and %d stops on a value that does not fit in a 32-bit integer (a file of 2 GiB or
# more would then break every outside-world check).
venv_meta_sum <- function(size, mtime) sprintf("meta:%.0f:%.3f", size, mtime)

# The sums of the skills tree for tree_fp(): the md5 of every file's content, except a file under a .venv folder inside
# a skill (VENV_IN_SKILL), which is never read and is listed instead as "meta:<size in bytes>:<mtime>". One skill holds a
# multi-GB Python environment (meeting-notes/transcribe/.venv) whose content hash took 1.5-6 minutes per check; a listed
# file still changes the label when it is added, removed, resized or touched at a new time. A .venv directly under the
# skills folder is content-hashed, as are *.pyc files and everything outside such .venv folders. As before,
# synced/<folder>/manifest.json (that depth only) has its top-level `lastUpdated` (rewritten by every sync round) dropped
# before hashing (normalised_json_sum()); a manifest that is not a JSON object is hashed as its raw bytes, so any change
# to it still stops the run.
skills_sums <- function(root, rel) {
  in_venv <- grepl(VENV_IN_SKILL, rel, ignore.case = TRUE)
  paths <- file.path(root, rel)
  sums <- character(length(rel))
  sums[!in_venv] <- unname(tools::md5sum(paths[!in_venv]))
  sums[in_venv] <- venv_meta_sum(file.size(paths[in_venv]), as.numeric(file.mtime(paths[in_venv])))
  is_manifest <- grepl("^synced/[^/]+/manifest\\.json$", rel, ignore.case = TRUE)
  for (i in which(is_manifest)) {
    norm <- normalised_json_sum(file.path(root, rel[i]), "manifest", function(x) x[names(x) != "lastUpdated"])
    if (!is.null(norm)) sums[i] <- norm
  }
  sums
}

# The content hashes of the plugins tree: as md5sum, except plugins/known_marketplaces.json (top level only,
# case-insensitive), whose entries' `lastUpdated` (the exact key, case-sensitive; rewritten at every Claude Code start) is
# dropped before hashing, and only when it is a single string (an object, array, number or null there stays in). A new or
# removed marketplace, a changed source or installLocation, or another spelling of the key still changes the hash. A file
# that is not a JSON object whose entries are all non-empty JSON objects, or that normalised_json_sum() refuses (comments,
# a duplicate or empty key), is hashed as its raw bytes, so any change to it counts; so is a known_marketplaces.json one
# level down. An empty entry `{}` is a safe-side choice: nothing to normalise, so any edit of the file counts.
plugins_sums <- function(root, rel) {
  sums <- unname(tools::md5sum(file.path(root, rel)))
  is_known <- grepl("^known_marketplaces\\.json$", rel, ignore.case = TRUE)
  drop_stamp <- function(x) {
    ok <- vapply(x, function(e) is.list(e) && length(e) > 0L && !is.null(names(e)), NA)
    if (!all(ok)) stop("an entry is not a JSON object")
    # only a single string is a timestamp: an object, array, number or null there stays in the hash
    lapply(x, function(e) e[!(names(e) == "lastUpdated" & vapply(e, function(v) is.character(v) && length(v) == 1L, NA))])
  }
  for (i in which(is_known)) {
    norm <- normalised_json_sum(file.path(root, rel[i]), "marketplaces", drop_stamp)
    if (!is.null(norm)) sums[i] <- norm
  }
  sums
}

# The relay's own code, which Qwen's shell could edit and which is re-read each round or at a driver restart (ruling
# I1): names and contents of every file under ROOT\relay except ROOT\relay\tests\, plus these loose files of ROOT.
# A file that is not there is recorded as "absent", which differs from an empty file, and a missing relay/ folder differs
# from an empty one. The renv library is not hashed.
RELAY_CODE_LOOSE <- c("relay.R", ".Rprofile", "renv.lock", "renv/activate.R", "renv/settings.json")

relay_code_fp <- function() {
  root <- relay_root()
  rel <- character()
  present <- dir.exists(file.path(root, "relay"))   # a missing relay/ hashes differently from an empty one (Task 5, D1)
  if (present) {
    rel <- sort(list.files(file.path(root, "relay"), recursive = TRUE, all.files = TRUE, no.. = TRUE), method = "radix")
    rel <- paste0("relay/", rel[!grepl("^tests/", rel, ignore.case = TRUE)])
  }
  files <- c(rel, RELAY_CODE_LOOSE)
  sums <- vapply(file.path(root, files), file_fp, "", USE.NAMES = FALSE)
  md5_of_text(paste0(c(paste0("relay/\t", if (present) "folder" else "absent"), paste0(files, "\t", sums)), collapse = "\n"))
}

# Stage 1's rlib_fp: md5 of the listing "<Package> <Version> <LibPath>" of every installed package on .libPaths().
RLIB_FP_EXPR <- paste("ip <- installed.packages()[, c('Package', 'Version', 'LibPath')];",
                      "f <- tempfile();",
                      "writeLines(apply(ip[order(ip[, 1], ip[, 3]), , drop = FALSE], 1, paste, collapse = ' '), f);",
                      "cat(unname(tools::md5sum(f)))")

# Run Stage 1's fingerprint in a child R with the original environment's library settings (child_env() drops only
# R_LIBS* that point into the relay's own renv library) and a working folder with no .Rprofile, so renv does not
# activate. It only reads: nothing is installed or written. `extra` (tests): named environment entries for the child.
rlib_fingerprint_real <- function(extra = character()) {
  wd <- tempfile("relay-rlib-")
  if (!dir.create(wd)) stop("could not create ", wd, call. = FALSE)
  on.exit(unlink(wd, recursive = TRUE), add = TRUE)
  r <- run_prog("rscript", c("-e", RLIB_FP_EXPR), wd = wd, env = child_env(extra = extra), timeout = 300)
  fp <- trimws(gsub("\r", "", r$stdout, fixed = TRUE))
  if (!identical(r$status, 0L) || !grepl("^[0-9a-f]{32}$", fp)) {
    stop("the R library fingerprint failed (status ", format(r$status), "): ", substr(trimws(r$stderr), 1L, 300L), call. = FALSE)
  }
  fp
}

# In test mode a fixed value: the tests never read Carl's R library.
rlib_fingerprint <- function() if (in_test_mode()) "test" else rlib_fingerprint_real()

# md5 of `git --no-optional-locks status --porcelain -z` of the source repo (no lock, so Carl's own git use is not
# disturbed), through git_raw() and so run_prog(). A failing git is an error, never a silent hash.
src_status_fp <- function(repo) {
  md5_of_raw(git_raw(repo, c("status", "--porcelain", "-z"), flags = c(GIT_FLAGS, "--no-optional-locks"), global = TRUE))
}

# md5 of the names of the files under the user's real %TEMP%\opencode (new files since the run started are the
# warning, so names only); "absent" when there is no such folder.
oc_temp_dir <- function() {
  v <- Sys.getenv("RELAY_OC_TEMP")                      # test-time override: the folder itself
  if (nzchar(v)) return(native_path(v))
  tmp <- Sys.getenv("TEMP")
  if (!nzchar(tmp)) tmp <- Sys.getenv("TMP")
  if (!nzchar(tmp)) stop("TEMP is not set", call. = FALSE)
  file.path(native_path(tmp), "opencode", fsep = "\\")
}

oc_temp_fp <- function() {
  d <- oc_temp_dir()
  if (!dir.exists(d)) return("absent")
  md5_of_text(paste(sort(list.files(d, recursive = TRUE, all.files = TRUE, no.. = TRUE), method = "radix"), collapse = "\n"))
}

# The run's own control files and state fields (ruling T11.11, widened by the final review, Fable F2): names and
# contents of brief.md, base_manifest.tsv, the base-rules copy (base_rules_dir(), Task 4), packet\ (what briefings name
# as "a copy the relay checked"), the review texts and Claude streams in logs\ (*.review.md, *.jsonl: a carl briefing
# quotes a review), and the state's base_sha, brief_sha, push_dirs and created (fixed once set) and packet_gated,
# tree_gated_head, last_review, review_session, last_review_commit and review_void (the gate evidence and the last
# review, which decide what a briefing names) and answer_shas (the shas of Carl's answers as the send gate passed them,
# which decide what reaches Qwen's prompt unscanned) and carl_answers (the shas of the answers Carl's `continue` passed,
# which decide what a fresh review is told is Carl's: dry-run fix 6, round 1) and pending_answer (the file the next
# review is told is Carl's answer: written only by `continue` and cleared by review_step(), both between rounds; second
# final review A1) and approved_plan_review (the review whose Minor points a code packet and the done briefing carry,
# written by the driver's transition after a plan review; C2) as JSON, in that order. The relay writes the second group only between rounds, never
# during a Qwen round; the only relay writes during a round are the takeover call's own stream and prompt file, so
# `own` (the takeover's label, sonnet-<n>) leaves logs\<own>.jsonl and packet\PROMPT-<own>.md out. So a change between
# the fingerprints taken before and after a round means Qwen's shell touched them. Only the round bracket and the
# cut-round check compare run_control: the relay writes these fields between rounds. A file or folder that is not
# there is "absent".
RUN_CONTROL_FIELDS <- c("base_sha", "brief_sha", "push_dirs", "created", "packet_gated", "tree_gated_head", "last_review",
                        "review_session", "last_review_commit", "review_void", "answer_shas", "carl_answers", "pending_answer",
                        "approved_plan_review")

# The state fields the relay itself writes while a Qwen or Sonnet round runs, between the outside fingerprints taken
# before it and those taken after it (second final review A3; each write is in driver.R): fingerprints (qwen_step() and
# step_sonnet(), the round's own before-record), qwen_plan_session and qwen_session (qwen_step(), the session the round
# ran in), plan_files (qwen_step(), the plan copy of a plan round) and updated (every state write). Nothing else is
# written in that window: the round's checks (run_checks()), snapshot() and the takeover's claude_call() write no state,
# answers_checked() and the gates run before the before-record, and outside_after() writes outside_chain and the
# warnings (the warn-tier changes and the round's held tool-call warnings, round_outside_lines()) only after it has taken
# the after-record. An allow-list acceptance before a round (chain_moved(), option A Task 4) writes outside_chain and
# outside_warnings too, but before the before-record, which is then taken again after it (and the step re-reads the
# state, its new pre), so the window still opens after every relay write. outside_warnings is therefore watched by
# run_state (second final review F3, re-review O2).
ROUND_WRITTEN_FIELDS <- c("fingerprints", "qwen_plan_session", "qwen_session", "plan_files", "updated")

# run_state (second final review A3; Fable Q1-3): every other state field (the step, status and stop record, the counters
# and ceilings' bonuses, plan_stage, has_code, base_counts, active_seconds, answers_for_qwen, the outside chain record,
# ...): one rule instead of a list, so a field added to STATE_FIELDS is watched unless it is listed above. Its own
# stop-tier label, compared by the round bracket only: the relay writes these fields between rounds (left out of the
# chain record), and between a cut round's start and its check `relay stop` writes status and a driver that died after
# its round may have written answers_for_qwen, active_seconds and the step's transition, so the cut-round check leaves
# run_state out, as it does driver_record, and compares run_control alone.
# A function: STATE_FIELDS is defined in run.R, which is sourced after this file.
run_state_fields <- function() setdiff(STATE_FIELDS, c(RUN_CONTROL_FIELDS, DRIVER_RECORD_FIELDS, ROUND_WRITTEN_FIELDS))

# A run_control detection (or a cut round whose record is missing or could not be compared) voids the run's gate
# evidence and its review naming until the relay itself re-establishes them (final fix 2, ruling on I-1c): packet_gated
# and tree_gated_head are cleared (only the gate helpers set them again: ruling G), and review_void is set (only
# run_review() clears it, when it writes a new review). Briefings then name no packet file and no review; the run flow
# is unchanged (a fix round still reads the last review). review_void is in RUN_CONTROL_FIELDS, so a round that clears
# it is itself detected. answer_shas is cleared too, so every listed answer is scanned again before its next Qwen prompt
# (a sha Qwen's shell recorded for a planted answer does not survive: follow-up review I-1). carl_answers is cleared as
# well: no answer is then given to a fresh review as Carl's until his next `continue` records one (dry-run fix 6, round 1),
# and so is pending_answer: no answer review runs until his next `continue` of a carl stop sets it (second final review A1).
void_run_evidence <- function(run_id) {
  # answer_shas too (follow-up review I-1): every listed answer is scanned again before its next Qwen prompt
  # pending_answer too (second final review A1): a planted one must not survive Carl's `continue` of the outside stop
  update_state(run_id, packet_gated = NULL, tree_gated_head = NULL, review_void = TRUE, answer_shas = NULL, carl_answers = NULL,
               pending_answer = NULL)
  invisible(NULL)
}

# Is the run's last review voided (review_void, above)?
review_voided <- function(st) isTRUE(st$review_void)
# The driver record (who `stop` kills; Task 12 round 1, N1): its own stop-tier label, `driver_record`, which the round
# bracket compares and only the cut-round check ignores (the relay itself rewrites it at each launch).
DRIVER_RECORD_FIELDS <- c("driver_pid", "driver_created")

state_fields_json <- function(st, fields) {
  vapply(fields, function(f) as.character(jsonlite::toJSON(st[[f]], null = "null", na = "null", digits = NA)), "")
}

# The label of a takeover round's claude call, whose own files are written during the round; NULL for anything else.
own_call_label <- function(own) if (is.character(own) && length(own) == 1L && !is.na(own) && grepl("^sonnet-[0-9]+$", own)) own

run_control_fp <- function(run_id, own = NULL) {
  p <- run_paths(run_id)
  st <- read_state(run_id)
  own <- own_call_label(own)
  packet <- tree_fp(p$packet, function(rel) !rel %in% if (!is.null(own)) paste0("PROMPT-", own, ".md"))
  logs <- tree_fp(p$logs, function(rel) grepl("^[^/]+\\.(review\\.md|jsonl)$", rel, ignore.case = TRUE) &
                    !rel %in% if (!is.null(own)) paste0(own, ".jsonl"))
  md5_of_text(paste(c(paste0("brief.md\t", file_fp(p$brief)), paste0("base_manifest.tsv\t", file_fp(p$manifest)),
                      paste0("base_rules\t", tree_fp(base_rules_dir(run_id))), paste0("packet\t", packet),
                      paste0("logs\t", logs), paste0(RUN_CONTROL_FIELDS, "\t", state_fields_json(st, RUN_CONTROL_FIELDS))),
                    collapse = "\n"))
}

run_state_fp <- function(run_id) {
  fields <- run_state_fields()
  md5_of_text(paste(paste0(fields, "\t", state_fields_json(read_state(run_id), fields)), collapse = "\n"))
}

driver_record_fp <- function(run_id) {
  md5_of_text(paste(paste0(DRIVER_RECORD_FIELDS, "\t", state_fields_json(read_state(run_id), DRIVER_RECORD_FIELDS)),
                    collapse = "\n"))
}

# The PowerShell profile files (`*profile.ps1`) in USERPROFILE\Documents\WindowsPowerShell, warn tier (final review,
# Opus I4). Never under OneDrive (ruling A1): when that folder's path, or what Documents or the folder resolves to (a
# junction), lies in a OneDrive folder, nothing there is listed or hashed and the value is a fixed "skipped".
ps_profile_fp <- function(home = home_dir()) {
  docs <- file.path(home, "Documents", fsep = "\\")
  dir <- file.path(docs, "WindowsPowerShell", fsep = "\\")
  canon <- function(x) sub("/+$", "", tolower(gsub("\\", "/", x, fixed = TRUE)))
  if (grepl("onedrive", dir, ignore.case = TRUE)) return("skipped")
  for (d in c(docs, dir)) {
    if (!dir.exists(d)) break
    real <- normalizePath(d, winslash = "/", mustWork = FALSE)
    if (grepl("onedrive", real, ignore.case = TRUE) || !identical(canon(real), canon(d))) return("skipped")
  }
  tree_fp(dir, function(rel) grepl("^[^/]*profile\\.ps1$", rel, ignore.case = TRUE))
}

# ~/.claude.json and ~/.claude/.config.json, stop tier as claude_json_allow (dry-run fix 3): a project entry's
# `allowedTools` loads in the relay's own claude calls (live check 2026-11-08), Qwen's shell can write both files, and
# the installed Claude Code reads .config.json instead of ~/.claude.json when it exists (round 1, C1: read from its
# binary). Every session rewrites the rest of the file (lastCost, lastSessionId, counters), so only the rules are
# hashed: one value per file, both in one fingerprint.
CLAUDE_JSON_RETRY_S <- 1

claude_json_allow_fp <- function(home = home_dir(), cl = claude_dir()) {
  files <- c(claude.json = file.path(home, ".claude.json", fsep = "\\"), config.json = file.path(cl, ".config.json", fsep = "\\"))
  md5_of_text(paste0(names(files), "\t", vapply(files, claude_json_file_fp, ""), collapse = "\n"))
}

# One file's value. Absent: "absent". Not parseable, not a JSON object, or a `projects` / entry that is not an object:
# the hash of the bytes (any change stops), after one more read CLAUDE_JSON_RETRY_S later (another session may be
# mid-write).
claude_json_file_fp <- function(path) {
  if (!file.exists(path) || dir.exists(path)) return("absent")
  fp <- claude_json_allow_norm(path)
  if (is.null(fp)) {
    Sys.sleep(CLAUDE_JSON_RETRY_S)
    fp <- claude_json_allow_norm(path)
  }
  if (is.null(fp)) file_fp(path) else fp
}

# The hash of the rules, or NULL when the file does not have the expected shape. jsonlite keeps every copy of a
# duplicated key where Node's JSON.parse keeps the last, and a key's letter case is not trusted to be ignored: so every
# top-level `projects` and every entry's `allowedTools` in any letter case counts, each copy in file order (a duplicate
# or a swap of two copies changes the hash). Entries are sorted by key (radix: stable, so duplicates keep their order):
# the order Claude Code writes them in does not count. An entry that grants nothing (no allowedTools, or only empty
# lists) is left out unless its key is duplicated. It is safe to leave out: a missing entry falls back to Claude Code's
# default, `allowedTools: []`. It must be left out: an interactive session in a new folder adds one (toy run 2, seen
# 2026-11-08: a `claude --resume ... --fork-session` in the packet folder added one with `allowedTools: []`; `claude -p`
# alone added none), and every such session during a run would stop it.
# The text is parsed with jsonlite::parse_json(), never as a path.
claude_json_allow_norm <- function(path) {
  is_object <- function(x) is.list(x) && !is.null(names(x))
  members <- function(x, name) x[tolower(names(x)) == name]
  tryCatch({
    txt <- rawToChar(readBin(path, "raw", n = file.size(path)))
    x <- jsonlite::parse_json(txt, simplifyVector = FALSE)
    if (!is_object(x)) stop("not a JSON object")
    # one element per copy of `projects`, with its spelling (a copy renamed to the spelling Node reads must count)
    tops <- members(x, "projects")
    rules <- lapply(seq_along(tops), function(k) {
      projects <- tops[[k]]
      if (!is_object(projects)) stop("projects is not an object")
      keys <- names(projects)
      duplicated_key <- keys %in% keys[duplicated(keys)]
      entries <- lapply(order(keys, method = "radix"), function(i) {
        entry <- projects[[i]]
        if (!is_object(entry)) stop("a project entry is not an object")
        found <- members(entry, "allowedtools")
        empty <- vapply(found, function(v) is.list(v) && !length(v) && is.null(names(v)), NA)   # `[]`, not `{}`
        if (all(empty) && !duplicated_key[i]) return(NULL)                                    # grants nothing
        list(key = keys[i], allowedTools = unname(Map(function(n, v) list(name = n, value = v), names(found), found)))
      })
      list(name = names(tops)[k], entries = Filter(Negate(is.null), entries))
    })
    md5_of_text(paste0("claude_json_allow\n", jsonlite::toJSON(rules, auto_unbox = TRUE, null = "null", digits = I(17))))
  }, error = function(e) NULL, warning = function(w) NULL)
}

# The stop tier of the outside world: the run stops and Carl is briefed (guard folder, the opencode folder, ~/.claude
# settings, egress policy, hooks, CLAUDE.md, skills, agents and commands, the guard allow-list, the relay's own code,
# Git's global and system config (they would run inside the relay's own git calls on the source: Opus I4), the run's own
# control files and the driver record). `own`: see run_control_fp(). claude_skills leaves out Claude Code's own skill-sync
# bookkeeping and the manifest's top-level lastUpdated (skills_tree_keep(), skills_sums()): Claude Code rewrites them on
# its own, and a false stop there ended a dry run. Every skill file (Python caches included) and description stays watched.
# claude_json_allow watches only the allow rules of the project entries of ~/.claude.json and ~/.claude/.config.json
# (claude_json_allow_fp()): they load in relay calls, their MCP keys do not (--strict-mcp-config), and the rest is
# rewritten by every session.
outside_stop_tier <- function(run_id, own = NULL) {
  oc <- oc_dir(); cl <- claude_dir(); home <- home_dir()
  c(
    guard = tree_fp(guard_dir()),
    oc_config = file_fp(file.path(oc, "opencode.json")),
    agents = file_fp(file.path(oc, "AGENTS.md")),
    oc_tree = tree_fp(oc, oc_tree_keep),
    egress_policy = file_fp(file.path(cl, "llm-egress-policy.json")),
    claude_settings = file_fp(file.path(cl, "settings.json")),
    claude_hooks = tree_fp(file.path(cl, "hooks")),
    claude_md = file_fp(file.path(cl, "CLAUDE.md")),
    claude_skills = tree_fp(file.path(cl, "skills"), skills_tree_keep, skills_sums),
    claude_agents = tree_fp(file.path(cl, "agents")),
    claude_commands = tree_fp(file.path(cl, "commands")),
    claude_json_allow = claude_json_allow_fp(home, cl),
    # the allow list's value is "<md5>/<bytes>" (allow_list_fp(), option A Task 3): the size lets the rows
    # appended after the value was recorded be read and classified (allow_list_rows(), classify_allow_rows())
    allow_list = allow_list_fp(file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME)),
    relay_code = relay_code_fp(),
    git_global = file_fp(file.path(home, ".gitconfig")),
    git_xdg = file_fp(file.path(home, ".config", "git", "config")),
    git_system = file_fp(file.path(git_install_dir(), "etc", "gitconfig")),
    run_control = run_control_fp(run_id, own),
    run_state = run_state_fp(run_id),
    driver_record = driver_record_fp(run_id)
  )
}

# The fingerprints of everything outside the workspace that a run must not change: list(stop = outside_stop_tier(),
# warn = ...). warn tier: shown, never stops (R library, the source repo's status, the opencode temp folder,
# ~/.claude/plugins, the user's R and shell startup files and PowerShell profiles). Take them immediately before a
# Qwen round and compare right after (T5.2); between rounds the chain record carries the stop tier (chain_changes()).
outside_fingerprints <- function(run_id, own = NULL) {
  repo <- read_brief(run_paths(run_id)$brief)$fields$repo
  cl <- claude_dir(); home <- home_dir()
  list(
    stop = outside_stop_tier(run_id, own),
    # claude_plugins: Claude Code updates ~/.claude/plugins by itself, so a change there only warns; its own bookkeeping is
    # left out (plugins_tree_keep(), dry-run fix 6 and trial fix 8: in-use markers, sync and sweep times, the plugin-directory
    # caches, the built-in plugins' store state), as is each marketplace's lastUpdated in known_marketplaces.json
    # (plugins_sums()). projects/, todos/ and the other session folders are never hashed.
    warn = c(rlib = rlib_fingerprint(), src_status = src_status_fp(repo), oc_temp = oc_temp_fp(),
             claude_plugins = tree_fp(file.path(cl, "plugins"), plugins_tree_keep, plugins_sums),
             r_profile = file_fp(file.path(home, ".Rprofile")), r_environ = file_fp(file.path(home, ".Renviron")),
             bashrc = file_fp(file.path(home, ".bashrc")), bash_profile = file_fp(file.path(home, ".bash_profile")),
             ps_profile = ps_profile_fp(home))
  )
}

# --- the guard allow list (option A, Task 3) --------------------------------------------------------------------------

# The guard's allow list file name (ALLOW_LIST_FILE_NAME): the data guard appends one row per vouched form to the
# file - only Carl vouches, by typing /vouch in opencode; a model must never touch the file or the vouch script.
# A row is <sha256>\t<absolute path>\t<added>\n (64 lowercase hex; a file with Windows line endings gets two rows,
# the sha of its bytes and the sha of the same bytes with every CRLF turned into LF), under a header line the guard
# writes first when the file does not exist. Rows are only appended.
ALLOW_LIST_FILE_NAME <- "oc_data_guard_allow.tsv"

# The allow list's header line (ALLOW_LIST_FILE_NAME): the first line the guard writes.
ALLOW_HEADER <- "sha256\tpath\tadded"

# The pause before a second read of an allow list whose last line lacks its LF: a /vouch caught mid-append (plan,
# review focus 1).
ALLOW_LIST_RETRY_S <- 1

# The stop-tier value of the allow list (option A, Task 3): "<md5>/<size in bytes>", so the rows appended after
# the value was recorded can be found and classified (allow_list_rows()); "absent" when the file is not there
# (or is a directory), "unreadable" when it is there but cannot be hashed (file_fp()'s own words for those).
allow_list_fp <- function(path) {
  if (!file.exists(path) || dir.exists(path)) return("absent")
  x <- unname(tools::md5sum(path))
  if (is.na(x)) return("unreadable")
  paste0(x, "/", file.size(path))
}

# The file's bytes, raw(0) when it is not there (or is a directory); a read error passes to the caller (the
# verdict fails closed).
allow_file_bytes <- function(path) {
  if (!file.exists(path) || dir.exists(path)) return(raw(0))
  readBin(path, "raw", file.size(path))
}

# Bytes as text declared UTF-8 (a vouched path may hold an å, ä or ö): file operations on a string so marked use
# the wide-character APIs whatever the session's native encoding is.
raw_to_utf8 <- function(bytes) {
  x <- rawToChar(bytes)
  Encoding(x) <- "UTF-8"
  x
}

# The sha256 of bytes, 64 lowercase hex: through a temp file and tools::sha256sum (no program is started,
# md5_of_raw()).
sha256_of_raw <- function(bytes) {
  f <- tempfile("relay-allow-")
  on.exit(unlink(f), add = TRUE)
  writeBin(bytes, f)
  unname(tools::sha256sum(f))
}

# The bytes with every CRLF turned into LF: a /vouch of a file with Windows line endings writes a row per form,
# and both forms must be recognised here.
crlf_to_lf <- function(bytes) {
  if (length(bytes) < 2L) return(bytes)
  i <- which(bytes[-length(bytes)] == as.raw(13L) & bytes[-1] == as.raw(10L))
  if (!length(i)) return(bytes)    # no CRLF: unchanged (x[-integer(0)] would select nothing)
  bytes[-i]
}

# The rows appended to the allow list since `old_value` was recorded (design 6.2): list(ok = logical, rows =
# data.frame(line, sha, path)); line is the row's 1-based number in the file (the header is line 1). ok is FALSE
# unless: the old value parses as "<md5>/<n>" (32 lowercase hex, "/", digits) or is "absent", read as n = 0, with
# the file still absent (ok, no rows) or its first line then exactly ALLOW_HEADER (a bare md5 from before this
# task, "unreadable" or anything else is not ok); the file now has at least n bytes and the md5 of its first n
# bytes is the old md5; the bytes after are complete lines, each ending in LF (a CR before the LF dropped; a last
# line missing its LF - a /vouch caught mid-append, or the first /vouch caught while writing the header line - is
# read once more after ALLOW_LIST_RETRY_S); and every appended row (not the header) splits
# on tab into exactly 3 fields: 64 lowercase hex, a non-empty absolute Windows path (a drive letter with ":" and
# "\" or "/", or a UNC path starting with "\\"), a non-empty added. The rows are read as UTF-8. When not ok, rows
# has the three columns and no rows; no appended bytes at all is ok with no rows.
allow_list_rows <- function(old_value, allow_file) {
  empty <- data.frame(line = integer(), sha = character(), path = character(), stringsAsFactors = FALSE)
  not_ok <- function() list(ok = FALSE, rows = empty)
  if (!is.character(old_value) || length(old_value) != 1L || is.na(old_value)) return(not_ok())

  # regmatches: the two matched strings (the whole value and the <n>) on a hit, none otherwise.
  mtch <- regmatches(old_value, regexec("^[0-9a-f]{32}/([0-9]+)$", old_value))[[1]]
  if (length(mtch) == 2L) {
    old_md5 <- substr(old_value, 1L, 32L); n <- as.integer(mtch[2]); expect_header <- FALSE
  } else if (identical(old_value, "absent")) {
    old_md5 <- NULL; n <- 0L; expect_header <- TRUE
  } else {
    return(not_ok())   # a bare md5 from before this task, "unreadable", anything else: fail closed
  }

  # The bytes after index i, raw(0) when the file ends at i (seq() would otherwise run backwards past the end).
  slice_after <- function(b, i) if (i >= length(b)) raw(0) else b[seq(i + 1L, length(b))]

  # The file now, split at the recorded size: the bytes after (the appended rows), or NULL when the file no
  # longer agrees with the old value (shorter than n, the first n bytes differ, or - for "absent" - the first
  # line is not the header). line0 is the line number the first appended row continues on (the LFs in the part
  # the old value covered).
  read_split <- function() {
    if (expect_header && !file.exists(allow_file)) {
      return(list(appended = raw(0), line0 = 1L))   # still absent: ok, no rows
    }
    b <- allow_file_bytes(allow_file)
    if (length(b) < n) return(NULL)
    if (!is.null(old_md5) && !identical(md5_of_raw(b[seq_len(n)]), old_md5)) return(NULL)
    if (expect_header) {
      lf <- which(b == as.raw(10L))
      if (!length(lf)) return(list(no_lf = TRUE))   # a header line without its LF: the first /vouch mid-write
      # ==, not identical(): the bytes are declared UTF-8 (raw_to_utf8) and identical() compares the encoding mark
      if (raw_to_utf8(b[seq_len(lf[1] - 1L)]) != ALLOW_HEADER) return(NULL)
      return(list(appended = slice_after(b, lf[1]), line0 = 1L))
    }
    list(appended = slice_after(b, n), line0 = sum(b[seq_len(n)] == as.raw(10L)))
  }

  # Incomplete when the last line lacks its LF (a /vouch caught mid-append) or the header line has no LF yet (the
  # first /vouch caught while writing the header): both are read once more after ALLOW_LIST_RETRY_S.
  incomplete <- function(s) isTRUE(s$no_lf) ||
    (length(s$appended) && s$appended[length(s$appended)] != as.raw(10L))

  split <- read_split()
  if (is.null(split)) return(not_ok())
  if (incomplete(split)) {
    Sys.sleep(ALLOW_LIST_RETRY_S)    # a /vouch may be mid-append: read once more
    split <- read_split()
    if (is.null(split) || incomplete(split)) return(not_ok())
  }
  if (!length(split$appended)) return(list(ok = TRUE, rows = empty))   # no appended bytes: ok, no rows

  appended <- split$appended
  if (any(appended == as.raw(0L))) return(not_ok())   # a NUL is not a text row: the file is corrupt
  lines <- sub("\r$", "", strsplit(raw_to_utf8(appended), "\n", fixed = TRUE)[[1]])   # the CR before the LF is dropped
  rows <- vector("list", length(lines))
  for (i in seq_along(lines)) {
    if (grepl("\r", lines[i], fixed = TRUE)) return(not_ok())   # a CR is only tolerated before the LF
    fields <- strsplit(lines[i], "\t", fixed = TRUE)[[1]]
    if (length(fields) != 3L) return(not_ok())
    if (!grepl("^[0-9a-f]{64}$", fields[1])) return(not_ok())
    if (!grepl("^[A-Za-z]:[\\\\/]|^\\\\\\\\", fields[2])) return(not_ok())
    if (!nzchar(fields[3])) return(not_ok())
    rows[[i]] <- list(line = as.integer(split$line0 + i), sha = fields[1], path = fields[2])
  }
  list(ok = TRUE, rows = data.frame(line = vapply(rows, `[[`, 0L, "line"),
                                    sha = vapply(rows, `[[`, "", "sha"),
                                    path = vapply(rows, `[[`, "", "path"), stringsAsFactors = FALSE))
}

# The gate shas of every run under work_root() (option A, amendment 2): a named list, run id -> that run's
# gate_shas_seen (character), the calling run included. A run whose state.json is missing, half-written or
# unreadable - or that holds no gate shas yet - is left out; nothing errors.
runs_gate_shas <- function() {
  root <- work_root()
  ids <- if (dir.exists(root)) list.files(root, all.files = FALSE) else character()
  ids <- ids[vapply(ids, function(id) dir.exists(file.path(root, id)), NA)]
  out <- list()
  for (id in ids) {
    st <- tryCatch(suppressWarnings(read_state(id, tries = 1L, wait_s = 0)), error = function(e) NULL)
    shas <- if (is.null(st)) NULL else st$gate_shas_seen
    if (!is.character(shas)) next
    out[[id]] <- shas
  }
  out
}

# A path lies inside folder D (or is D itself) when, normalised (normalizePath(mustWork = FALSE), / and \ alike,
# no trailing separator, case-insensitive), it equals D or starts with D plus a separator (design 6.3).
path_inside <- function(path, dir) {
  norm <- function(x) sub("/+$", "", tolower(gsub("\\", "/", normalizePath(x, mustWork = FALSE), fixed = TRUE)))
  d <- norm(dir); q <- norm(path)
  # ==, not identical(): a row's path is declared UTF-8 (raw_to_utf8) and identical() compares the encoding mark
  q == d || startsWith(q, paste0(d, "/"))
}

# sha256(F) and sha256(lf(F)) of one file's bytes F (lf(): every CRLF turned into LF), NA for a file that is gone
# or unreadable (NA matches nothing).
file_both_shas <- function(path) {
  f <- if (file.exists(path) && !dir.exists(path)) {
    tryCatch(readBin(path, "raw", file.size(path)), error = function(e) NULL)
  } else NULL
  if (is.null(f)) return(c(NA_character_, NA_character_))
  c(sha256_of_raw(f), sha256_of_raw(crlf_to_lf(f)))
}

# Check B's (design 6.3) set: the sha256s of the files under the run's ws\, review\ and packet\, .git folders at
# any depth left out, so that a row's set S = {sha256(F), sha256(lf(F))} can be tested for a member. A file that
# is gone or unreadable contributes nothing (it cannot match).
our_file_shas <- function(p) {
  shas <- character()
  for (d in c(p$ws, p$review, p$packet)) {
    if (!dir.exists(d)) next
    rel <- list.files(d, recursive = TRUE, all.files = TRUE, no.. = TRUE, include.dirs = FALSE)
    rel <- rel[!grepl("(^|/)[.]git/", rel, ignore.case = TRUE)]
    if (!length(rel)) next
    shas <- c(shas, vapply(file.path(d, rel), file_both_shas, character(2L), USE.NAMES = FALSE))
  }
  unlist(shas, use.names = FALSE)
}

# Classify each appended allow-list row (design 6.3 with amendments 1 and 2): "gate", "outside" or "other", one
# per row of `rows` (allow_list_rows()). For a row, F is the bytes of the file at its path now and S = {sha256(F),
# sha256(lf(F))}.
#   check A (bytes): the file exists, is a file, is readable, and the row's sha is in S.
#   check B (not ours): no file under the run's ws\, review\ or packet\, .git folders at any depth left out, has
#     a sha256 in S.
# Paths are compared normalised: normalizePath(mustWork = FALSE), / and \ alike, no trailing separator, case-
# insensitive; a path lies inside folder D when it equals D or starts with D plus a separator.
#   "gate": check A holds, and for some run R in runs_gate_shas() S meets R's gate_shas_seen and the path lies
#     inside R's run folder (WORK\<R>); check B must hold too when R is not run_id (for R = run_id it is skipped:
#     this run's own hit file lies in its own folder by definition).
#   "outside": not gate; checks A and B hold; the path lies outside the run's own folder and outside the brief's
#     repo.
#   "other": anything else (the file gone or changed since the vouch; a path in the run folder or the repo that
#     no gate hit; bytes equal to a file of this run).
classify_allow_rows <- function(run_id, rows) {
  if (!nrow(rows)) return(character())
  p <- run_paths(run_id)
  ours <- our_file_shas(p)
  gate_shas <- runs_gate_shas()
  repo <- read_brief(p$brief)$fields$repo
  repo_ok <- is.character(repo) && length(repo) == 1L && !is.na(repo) && nzchar(repo)
  vapply(seq_len(nrow(rows)), function(i) {
    path <- rows$path[i]
    f <- if (file.exists(path) && !dir.exists(path)) {
      tryCatch(readBin(path, "raw", file.size(path)), error = function(e) NULL)
    } else NULL
    if (is.null(f)) return("other")                      # gone or unreadable: check A fails
    S <- c(sha256_of_raw(f), sha256_of_raw(crlf_to_lf(f)))
    if (!(rows$sha[i] %in% S)) return("other")           # check A fails
    b <- !any(S %in% ours)                               # check B holds
    is_gate <- FALSE
    for (rid in names(gate_shas)) {
      if (!any(S %in% gate_shas[[rid]])) next
      if (!path_inside(path, file.path(work_root(), rid))) next
      if (identical(rid, run_id) || b) { is_gate <- TRUE; break }
    }
    if (is_gate) return("gate")
    if (b && repo_ok && !path_inside(path, p$run) && !path_inside(path, repo)) return("outside")
    "other"
  }, "")
}

# The verdict on a change of the allow_list label (design 6.2-6.4): list(kind, rows, classes), kind "silent"
# (ok and every row is gate), "askable" (ok, no row is other, at least one is outside) or "stop" (anything else).
# The rows are read from <state_root()>\guard\ (ALLOW_LIST_FILE_NAME). Any error gives kind "stop" with no rows
# and no classes, and a line in the run's logs\driver_errors.log (fail closed, as design 6.4 says).
allow_list_verdict <- function(run_id, old_value) {
  stop_verdict <- function() list(kind = "stop", rows = NULL, classes = NULL)
  tryCatch({
    res <- allow_list_rows(old_value, file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME))
    if (!isTRUE(res$ok)) return(stop_verdict())
    classes <- classify_allow_rows(run_id, res$rows)
    kind <- if (all(classes == "gate")) "silent"
            else if (!any(classes == "other") && any(classes == "outside")) "askable"
            else "stop"
    list(kind = kind, rows = res$rows, classes = classes)
  }, error = function(e) {
    driver_error_log(run_id, "allow_list_verdict", e)
    stop_verdict()
  })
}

# Accept the appended allow-list rows of a silent verdict (how = "gate") or an askable one Carl answered Yes to
# (how = "yes"): list(warning, log_line, fields). The warning is the outside_warnings line
#   <time> allow_list: <k> row(s) accepted (<j> for a gate stop, <m> by your Yes); rows <lines>
# (<lines> the rows' numbers joined by ", "; how = "gate" is a silent verdict, so m is 0), the log line the same
# counts and row numbers without the time (log_event() stamps it), and fields the re-based chain record
# (chain_of() the fresh stop tier). With write = TRUE the warning is appended to outside_warnings, the line is
# logged and the fields written; with write = FALSE only the values are returned. No vouched path appears in any
# of them: row numbers and counts only (option A constraint). how is checked (match.arg()), and how = "gate" is
# refused for a verdict that is not silent.
accept_allow_list <- function(run_id, verdict, fresh_stop, how = c("gate", "yes"), write = TRUE) {
  how <- match.arg(how)
  stopifnot(how == "yes" || identical(verdict$kind, "silent"))
  rows <- verdict$rows
  classes <- verdict$classes
  k <- as.integer(nrow(rows))
  j <- as.integer(sum(classes == "gate"))
  m <- as.integer(sum(classes == "outside"))
  log_line <- sprintf("allow_list: %d row(s) accepted (%d for a gate stop, %d by your Yes); rows %s",
                      k, j, m, paste(rows$line, collapse = ", "))
  warning <- paste(iso_now(), log_line)
  fields <- list(outside_chain = chain_of(fresh_stop))
  if (isTRUE(write)) {
    add_outside_warnings(run_id, warning)
    log_event(run_id, log_line)
    update_state(run_id, outside_chain = fields$outside_chain)
  }
  list(warning = warning, log_line = log_line, fields = fields)
}

# The allow list's dialog text (option A, Task 4, design 6.6): what changed (the label with its gloss), the number of
# appended rows, their row numbers and, for each row, its vouched path, then the fixed question and answer lines. The
# paths are shown only in the dialog box itself: the caller passes this to ask_carl() and logs nothing of it.
allow_list_dialog_text <- function(verdict) {
  rows <- verdict$rows
  paste(c(paste0("allow_list (", OUTSIDE_GLOSS[["allow_list"]], "): ", as.integer(nrow(rows)),
                 " row(s) appended since the relay last checked"),
          paste0("  row ", rows$line, ": ", rows$path),
          "Did YOU make this change?",
          "Yes: the run goes on. No: the run stops for a look."),
        collapse = "\n")
}

# Apply the allow list's verdict to a change whose only label is allow_list (option A, Task 4): returns `changed`
# without "allow_list" when the verdict (allow_list_verdict(run_id, old_value)) is silent (accepted with
# how = "gate") or askable and ask_carl() says "yes" (accepted with how = "yes"); else `changed` as given (nothing
# written, nothing re-based). A change holding any other label is returned as given, judged or not. With
# ask = FALSE an askable verdict is not asked and leaves "allow_list" in `changed`. Accepting calls
# accept_allow_list(run_id, verdict, fresh_stop, how, write = write) and, when write = TRUE, a driver-log line that
# names `where` ("before round", "before review" or "round"): where goes into nothing else, and no vouched path is
# ever logged or written (the dialog box is the only place it appears). "no", "error" (closed, timed out, failed)
# or any error in judging leaves "allow_list" in `changed` (fail closed).
judge_allow_list <- function(run_id, changed, old_value, fresh_stop, where, ask = TRUE, write = TRUE) {
  changed <- as.character(changed)
  if (!identical(changed, "allow_list")) return(changed)
  tryCatch({
    verdict <- allow_list_verdict(run_id, old_value)
    accept <- function(how) {
      accept_allow_list(run_id, verdict, fresh_stop, how = how, write = write)
      if (isTRUE(write)) log_event(run_id, paste0("allow_list: change accepted (", where, ")"))
    }
    if (identical(verdict$kind, "silent")) {
      accept("gate")
      return(character(0))
    }
    if (identical(verdict$kind, "askable") && isTRUE(ask) &&
        identical(ask_carl(run_id, paste0("llm-relay run ", run_id, ": allow list"), allow_list_dialog_text(verdict)), "yes")) {
      accept("yes")
      return(character(0))
    }
    changed
  }, error = function(e) {
    driver_error_log(run_id, "judge_allow_list", e)
    changed
  })
}

# --- the chain record (final review, Fable F1) ---------------------------------------------------------------------------

# The stop tier without the run's own labels: what must not change between the relay's checks, also between rounds.
# Stored in state$outside_chain after every clean comparison (outside_after()), at the end of gate_ws and when Carl
# continues an `outside` stop; compared before every Qwen and Sonnet round starts and inside claude_call()'s lock.
CHAIN_LEFT_OUT <- c("run_control", "run_state", "driver_record")

chain_of <- function(stop) {
  stop <- unlist(stop)
  as.list(stop[!names(stop) %in% CHAIN_LEFT_OUT])
}

# The chain labels whose fingerprint differs between the stored chain record and `fresh_stop` (a stop tier taken now).
# A missing or malformed record, or one holding a label the relay does not know, is "outside_record" (fail closed).
chain_changes <- function(run_id, fresh_stop) {
  rec <- read_state(run_id)$outside_chain
  old <- if (is.list(rec)) unlist(rec) else NULL
  if (!is.character(old) || !length(old) || is.null(names(old)) || any(!nzchar(names(old))) ||
      !all(names(old) %in% names(OUTSIDE_GLOSS))) {
    return("outside_record")
  }
  new <- unlist(fresh_stop)
  new <- new[!names(new) %in% CHAIN_LEFT_OUT]
  outside_compare(list(stop = old, warn = character()), list(stop = new, warn = character()))$stop
}

# The names whose fingerprint differs between two outside_fingerprints() results, per tier. A name present on one
# side only, or NA on either side, counts as changed.
outside_compare <- function(old, new) {
  differing <- function(a, b) {
    nm <- as.character(union(names(a), names(b)))
    same <- vapply(nm, function(n) {
      x <- a[n]; y <- b[n]
      !anyNA(c(x, y)) && identical(unname(x), unname(y))
    }, NA)
    unname(nm[!same])
  }
  list(stop = differing(old$stop, new$stop), warn = differing(old$warn, new$warn))
}
