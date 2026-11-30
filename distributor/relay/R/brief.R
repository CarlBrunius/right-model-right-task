# The task brief (spec 6.2): `key: value` header lines up to the first blank line, then Markdown sections.
# read_brief() only parses; validate_brief() returns every problem as one "<key>: <what is wrong>" line.
# The source repo named in a brief is only read (git rev-parse, a file copy of the spec); nothing is written to it.

BRIEF_REQUIRED_KEYS <- c("id", "repo", "base", "class", "spec", "plan_stage", "test_command", "lane")

# Longest brief id: the run folder name adds up to 18 characters (-yyyymmddTHHMM is 14, a collision suffix up to -999 is 4 more) to it.
BRIEF_ID_MAX_CHARS <- 40L

# Every git call on a source repo or a clone carries these (ruling A4): no quoted non-ASCII paths, long paths.
GIT_SOURCE_FLAGS <- c("-c", "core.quotepath=false", "-c", "core.longpaths=true")

# The lines of a text file: UTF-8 only (anything else is refused, never guessed), BOM and every CR removed.
read_text_lines <- function(path) {
  if (!file.exists(path) || dir.exists(path)) stop("file not found: ", path, call. = FALSE)
  # readLines() silently cuts a line at an embedded NUL ("class: a<NUL> # really d" would read as "class: a")
  if (as.raw(0) %in% readBin(path, "raw", file.size(path))) stop(path, " contains a NUL byte; it is not a text file", call. = FALSE)
  lines <- readLines(path, warn = FALSE, encoding = "UTF-8")
  if (!all(validUTF8(lines))) stop(path, " is not valid UTF-8; save it as UTF-8", call. = FALSE)
  if (length(lines)) lines[1] <- sub(paste0("^", intToUtf8(0xFEFF)), "", lines[1])   # byte-order mark
  sub("\r+$", "", lines)
}

# Characters refused in a header line (PCRE class): C0 controls except tab (NUL..BS, VT, FF, CR..US), DEL, C1
# controls (U+0080-U+009F, includes NEL), U+2028/U+2029 (line and paragraph separators), bidi controls.  (*UTF) makes PCRE read ASCII-only text as UTF too.
BRIEF_BAD_CHARS <- "(*UTF)[\\x00-\\x08\\x0B-\\x1F\\x7F\\x{80}-\\x{9F}\\x{2028}\\x{2029}\\x{202A}-\\x{202E}\\x{2066}-\\x{2069}]"

# Parse a brief. Returns list(fields, sections, path, body, lines, bad_lines, bad_chars, stray_lines):
#   fields    named list of trimmed strings, one entry per header line (a repeated key stays repeated, so
#             validate_brief() can report it); sections: named list keyed by the slug of each `## Heading`
#             (`goal`, `done_when`, `out_of_scope`, `stop_and_ask`), text trimmed of blank lines at both ends;
#   body      the lines after the header (leading blank lines dropped): what `spec: below` copies;
#   lines     every line of the brief as read, so new_run() copies exactly what was validated;
#   bad_lines header lines that are not `key: value`; bad_chars the positions (in the header) of lines holding a
#   character from BRIEF_BAD_CHARS; stray_lines body lines that look like a brief field before the first heading.
# Blank lines before the header are skipped. A `## ` line inside a code fence does not start a section.
read_brief <- function(path) {
  lines <- read_text_lines(path)
  nonblank <- which(nzchar(trimws(lines)))
  if (!length(nonblank)) return(list(fields = list(), sections = list(), path = path, body = character(),
                                     lines = lines, bad_lines = character(), bad_chars = integer(),
                                     stray_lines = character()))
  first <- nonblank[1]
  gap <- which(!nzchar(trimws(lines)) & seq_along(lines) > first)[1]
  header_end <- if (is.na(gap)) length(lines) else gap - 1L
  header <- lines[first:header_end]
  body <- if (is.na(gap)) character() else lines[seq_len(length(lines) - gap) + gap]
  while (length(body) && !nzchar(trimws(body[1]))) body <- body[-1]
  while (length(body) && !nzchar(trimws(body[length(body)]))) body <- body[-length(body)]

  parsed <- regmatches(header, regexec("^([A-Za-z_][A-Za-z0-9_]*):(.*)$", header))
  ok <- lengths(parsed) == 3L
  keys <- vapply(parsed[ok], function(m) m[2], "")
  vals <- trimws(vapply(parsed[ok], function(m) m[3], ""))
  fields <- stats::setNames(as.list(vals), keys)

  # Header lines that could be read two ways: a line-break look-alike or control character hides a second line
  # (`test_command: x<U+2028>class: d`) or terminal escapes in a value that is echoed or printed later.
  bad_chars <- which(grepl(BRIEF_BAD_CHARS, header, perl = TRUE))

  sections <- list(); current <- NULL; in_fence <- FALSE; stray <- character()
  stray_pattern <- paste0("^\\s*(", paste(BRIEF_REQUIRED_KEYS, collapse = "|"), ")\\s*:")
  for (ln in body) {
    if (grepl("^ {0,3}(```|~~~)", ln)) {
      in_fence <- !in_fence
    } else if (is.null(current) && !in_fence && grepl(stray_pattern, ln, ignore.case = TRUE)) {
      stray <- c(stray, ln)   # a field line after the header's blank line would be ignored by the parser
    } else if (!in_fence && grepl("^##[ \t]+\\S", ln)) {
      title <- trimws(sub("^##[ \t]+", "", ln))
      current <- gsub("^_+|_+$", "", gsub("[^a-z0-9]+", "_", tolower(title)))
      if (!nzchar(current)) current <- "untitled"
      if (is.null(sections[[current]])) sections[[current]] <- character()
      next
    }
    if (!is.null(current)) sections[[current]] <- c(sections[[current]], ln)
  }
  sections <- lapply(sections, function(x) {
    while (length(x) && !nzchar(trimws(x[1]))) x <- x[-1]
    while (length(x) && !nzchar(trimws(x[length(x)]))) x <- x[-length(x)]
    paste(x, collapse = "\n")
  })
  list(fields = fields, sections = sections, path = path, body = body, lines = lines, bad_lines = header[!ok],
       bad_chars = bad_chars, stray_lines = stray)
}

git_source <- function(repo, args) run_prog("git", c(GIT_SOURCE_FLAGS, "-C", repo, args), wd = repo)

is_absolute_path <- function(x) grepl("^([A-Za-z]:[\\\\/]|\\\\\\\\|/)", x)

# A drive-letter or UNC path. A single leading '/' is not enough: on Windows it means "this drive".
is_drive_or_unc_path <- function(x) grepl("^([A-Za-z]:[\\\\/]|\\\\\\\\)", x)

# Every problem with a brief, as a character vector (empty = valid). A `class` other than `a` is not a problem
# here: the gate refuses it (Task 6) so that Carl gets a briefing instead of a silent skip.
validate_brief <- function(b) {
  f <- b$fields
  problems <- character()
  # A problem line never carries a raw control or line-break character (or escape sequence) from the brief.
  add <- function(key, what) problems <<- c(problems, gsub(BRIEF_BAD_CHARS, "?", paste0(key, ": ", what), perl = TRUE))
  if (length(b$bad_lines)) {
    add("header", paste0("line is not 'key: value': ", b$bad_lines))
  }
  for (i in b$bad_chars) {
    add("header", paste0("line ", i, " of the header contains a control, line-break or bidirectional-text character; remove it"))
  }
  for (ln in b$stray_lines) {
    add("header", paste0("'", trimws(ln), "' comes after the header's first blank line and would be ignored; ",
                         "put every key: value line in the header (no blank line inside it)"))
  }
  for (key in unique(names(f)[duplicated(names(f))])) add(key, "duplicate key (each key may appear once)")
  value <- function(key) {   # NULL when the key is missing, repeated or empty (already reported)
    i <- which(names(f) == key)
    if (length(i) != 1L) return(NULL)
    if (!nzchar(f[[i]])) return(NULL)
    f[[i]]
  }
  # The field list is closed (spec 6.2). Keys are compared case-sensitively, so `CLASS: d` next to `class: a` is an
  # unknown key, not a second class line that would be silently ignored; this also catches typos such as `klass`.
  for (key in unique(setdiff(names(f), BRIEF_REQUIRED_KEYS))) {
    add(key, paste0("is not a brief field (fields: ", paste(BRIEF_REQUIRED_KEYS, collapse = ", "), "; keys are lower case)"))
  }
  for (key in BRIEF_REQUIRED_KEYS) {
    if (!key %in% names(f)) add(key, "missing") else if (!nzchar(f[[which(names(f) == key)[1]]])) add(key, "empty value")
  }

  id <- value("id")
  if (!is.null(id) && !(grepl("^[a-z0-9-]+$", id) && grepl("^[a-z0-9]", id) && nchar(id) <= BRIEF_ID_MAX_CHARS)) {
    add("id", paste0("must match ^[a-z0-9-]+$, start with a letter or digit and have at most ",
                     BRIEF_ID_MAX_CHARS, " characters (it is part of a Windows path); got '", id, "'"))
  }
  cls <- value("class")
  if (!is.null(cls) && !cls %in% c("a", "b", "c", "d")) {
    add("class", paste0("must be exactly one of a, b, c, d (lower case, nothing else on the line); got '", cls, "'"))
  }
  plan_stage <- value("plan_stage")
  if (!is.null(plan_stage) && !plan_stage %in% c("yes", "no")) {
    add("plan_stage", paste0("must be yes or no; got '", plan_stage, "'"))
  }
  lane <- value("lane")
  if (!is.null(lane) && !identical(lane, "relay")) add("lane", paste0("must be relay; got '", lane, "'"))

  repo <- value("repo")
  repo_ok <- FALSE
  if (!is.null(repo)) {
    if (!is_drive_or_unc_path(repo)) {
      add("repo", paste0("must be an absolute path with a drive letter or a UNC path; got '", repo, "'"))
    } else if (!dir.exists(repo)) {
      add("repo", paste0("is not an existing folder: ", repo))
    } else {
      r <- git_source(repo, c("rev-parse", "--is-inside-work-tree", "--show-prefix"))
      out <- trimws(strsplit(r$stdout, "\n", fixed = TRUE)[[1]])
      if (!identical(r$status, 0L) || !length(out) || !identical(out[1], "true")) {
        add("repo", paste0("is not a git working tree: ", repo))
      } else if (length(out) > 1L && nzchar(out[2])) {
        add("repo", paste0("is inside a git repository but is not its top folder: ", repo))
      } else {
        repo_ok <- TRUE
      }
    }
  }
  base <- value("base")
  if (!is.null(base) && repo_ok) {
    if (grepl("^-|[[:space:][:cntrl:]]", base)) {
      add("base", paste0("is not a commit name: '", base, "'"))
    } else {
      r <- git_source(repo, c("rev-parse", "--verify", "--quiet", paste0(base, "^{commit}")))
      if (!identical(r$status, 0L)) add("base", paste0("does not name a commit in ", repo, ": ", base))
    }
  }

  spec <- value("spec")
  if (!is.null(spec)) {
    if (identical(spec, "below")) {
      if (!length(b$body)) add("spec", "is 'below' but the brief has no text after its header")
    } else if (is_absolute_path(spec)) {
      if (!file.exists(spec) || dir.exists(spec)) add("spec", paste0("is not an existing file: ", spec))
    } else if (any(strsplit(spec, "[\\\\/]")[[1]] == "..")) {
      add("spec", paste0("must not leave the repo ('..'): ", spec))
    } else if (!is.null(repo) && dir.exists(repo)) {
      target <- file.path(repo, spec)
      if (!file.exists(target) || dir.exists(target)) add("spec", paste0("is not a file in the repo: ", spec))
    }
  }
  problems
}
