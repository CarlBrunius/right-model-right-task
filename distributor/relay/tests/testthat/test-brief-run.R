# Task 3: the task brief (read and validated), the run folder, state.json, runs.tsv, the driver log, spec versions.

# One throwaway source repository for the whole file (read-only for the code under test). Tests that need a
# spec file inside it write it into the working tree (untracked).
repo <- make_git_repo(file.path(withr::local_tempdir(), "src"),
                      files = list("README.md" = "toy repository", "docs/spec.md" = "relative spec"))

local_work <- function(env = parent.frame()) {
  withr::local_envvar(RELAY_WORK = file.path(withr::local_tempdir(.local_envir = env), "work"),
                      .local_envir = env)
}

brief_in <- function(..., env = parent.frame()) {
  fixture_brief(repo, withr::local_tempdir(.local_envir = env), ...)
}

problems_for <- function(...) validate_brief(read_brief(brief_in(..., env = parent.frame())))

# --- read_brief / validate_brief -----------------------------------------------------------------------------

test_that("a valid brief parses", {
  b <- read_brief(brief_in())
  expect_equal(b$fields$plan_stage, "yes")
  expect_equal(b$fields$id, "toy-task")
  expect_equal(b$fields$test_command, 'Rscript -e "testthat::test_local()"')
  expect_named(b$sections, c("goal", "done_when", "out_of_scope", "stop_and_ask"))
  expect_match(b$sections$stop_and_ask, "T-11")
  expect_match(b$sections$done_when, "add_one(1)", fixed = TRUE)
  expect_true(file.exists(b$path))
  expect_length(validate_brief(b), 0)
})

test_that("each missing required key is reported by name", {
  for (key in c("id", "repo", "base", "class", "spec", "plan_stage", "test_command", "lane")) {
    expect_match(problems_for(drop = key), paste0("^", key, ":"), all = FALSE, info = key)
  }
})

test_that("an empty value is reported like a missing key", {
  expect_match(problems_for(set = list(test_command = "")), "^test_command:", all = FALSE)
})

test_that("a wrong lane is reported", {
  expect_match(problems_for(set = list(lane = "stage1")), "^lane:", all = FALSE)
})

test_that("id, plan_stage and test_command are checked", {
  expect_match(problems_for(set = list(id = "Bad_ID")), "^id:", all = FALSE)
  expect_match(problems_for(set = list(id = "-leading")), "^id:", all = FALSE)   # run ids must start with a letter/digit
  expect_match(problems_for(set = list(plan_stage = "maybe")), "^plan_stage:", all = FALSE)
  expect_length(problems_for(set = list(id = "a1-b2", plan_stage = "no")), 0)
  expect_length(problems_for(set = list(id = strrep("a", 40))), 0)
  expect_match(problems_for(set = list(id = strrep("a", 41))), "^id:", all = FALSE)   # the id is part of a Windows path
})

test_that("a key that is not a brief field is reported, including other spellings of class", {
  # CLASS/Class would otherwise sit beside `class: a` unnoticed (fields$class stays "a")
  expect_match(problems_for(add = "CLASS: d"), "^CLASS: is not a brief field", all = FALSE)
  expect_match(problems_for(add = "Class: c"), "^Class: is not a brief field", all = FALSE)
  expect_match(problems_for(add = "klass: d"), "^klass: is not a brief field", all = FALSE)
  expect_match(problems_for(add = "note: free text"), "^note: is not a brief field", all = FALSE)
  expect_match(problems_for(set = list(class = "a"), add = "CLASS: d"), "CLASS", all = FALSE)
})

test_that("repo must be an absolute path", {
  expect_match(problems_for(set = list(repo = "src")), "^repo: must be an absolute path", all = FALSE)
  expect_match(problems_for(set = list(repo = ".")), "^repo: must be an absolute path", all = FALSE)
  expect_match(problems_for(set = list(repo = "/Users/x")), "^repo: must be an absolute path", all = FALSE)   # "this drive"
  expect_match(problems_for(set = list(repo = "\\Users\\x")), "^repo: must be an absolute path", all = FALSE)
})

test_that("a field line after the header's first blank line is reported, not silently ignored", {
  # The parser stops the header at the first blank line, so `class: d` below it would leave class = a.
  stray <- "^header: .*after the header's first blank line"
  expect_match(problems_for(body = c("class: d", "", "## Goal", "g")), stray, all = FALSE)
  expect_match(problems_for(add = c("   ", "class: d")), stray, all = FALSE)        # a whitespace-only line is that blank line
  expect_match(problems_for(body = c("CLASS: d", "## Goal", "g")), stray, all = FALSE)
  expect_match(problems_for(body = c("  Lane : other", "## Goal", "g")), stray, all = FALSE)
  expect_match(problems_for(body = c("text", "", "test_command: x", "## Goal", "g")), stray, all = FALSE)
  # the same text is allowed where it cannot be mistaken for the header: in a code fence, or inside a section
  expect_length(problems_for(body = c("```", "class: d", "```", "## Goal", "g")), 0)
  expect_length(problems_for(body = c("## Goal", "class: d")), 0)
  expect_length(problems_for(body = c("## Goal", "g", "", "## Out of scope", "lane: relay")), 0)
  expect_length(problems_for(body = c("Some introduction", "", "## Goal", "g")), 0)
  expect_length(problems_for(body = c("classify the data", "## Goal", "g")), 0)       # not a `class:` line
})

test_that("control, line-break look-alike and bidi characters in a header line are refused", {
  boundary <- "^header: line [0-9]+ of the header contains a control"
  for (ch in list(intToUtf8(0x2028), intToUtf8(0x2029), intToUtf8(0x85), "\v", "\f", "\033", "\001", "\177",
                  intToUtf8(0x202E), intToUtf8(0x2066), intToUtf8(0x9F))) {
    p <- problems_for(set = list(test_command = paste0("Rscript -e 1", ch, "class: d")))
    expect_match(p, boundary, all = FALSE, info = sprintf("U+%04X", utf8ToInt(ch)))
    expect_false(any(grepl(BRIEF_BAD_CHARS, p, perl = TRUE)))                        # and the problem text is clean
  }
  expect_length(problems_for(set = list(test_command = "Rscript\t-e 1")), 0)           # a tab is fine
  expect_length(problems_for(set = list(test_command = "Rscript -e \"cat('café')\"")), 0)   # so is ordinary non-ASCII
})

test_that("a repo that is missing, not a git repo, or only inside one is reported", {
  expect_match(problems_for(set = list(repo = file.path(tempdir(), "no-such-repo"))), "^repo:", all = FALSE)
  plain <- withr::local_tempdir()
  expect_match(problems_for(set = list(repo = plain)), "^repo:", all = FALSE)
  expect_match(problems_for(set = list(repo = file.path(repo$dir, "docs"))), "^repo:", all = FALSE)
})

test_that("a base that does not resolve is reported", {
  p <- problems_for(set = list(base = strrep("0", 40)))
  expect_match(p, "^base:", all = FALSE)
  expect_match(problems_for(set = list(base = "no-such-branch")), "^base:", all = FALSE)
  expect_match(problems_for(set = list(base = "--help")), "^base:", all = FALSE)   # never passed to git as an option
  expect_length(problems_for(set = list(base = "HEAD")), 0)                     # any rev that names a commit
})

test_that("a base that names a tree, not a commit, is reported", {
  tree <- trimws(run_prog("git", c("-C", repo$dir, "rev-parse", "HEAD^{tree}"), wd = repo$dir)$stdout)
  expect_match(problems_for(set = list(base = tree)), "^base:", all = FALSE)
})

test_that("class must be exactly one of a b c d, once, with nothing else on the line", {
  expect_length(problems_for(set = list(class = "a")), 0)
  expect_length(problems_for(set = list(class = "b")), 0)     # a non-a class is the gate's refusal (Task 6), not a brief problem
  expect_length(problems_for(set = list(class = "  d  ")), 0)
  expect_match(problems_for(set = list(class = "e")), "^class:", all = FALSE)
  expect_match(problems_for(set = list(class = "A")), "^class:", all = FALSE)
  expect_match(problems_for(set = list(class = '"a"')), "^class:", all = FALSE)
  expect_match(problems_for(set = list(class = "'a'")), "^class:", all = FALSE)
  expect_match(problems_for(set = list(class = "a # decided in the interview")), "^class:", all = FALSE)
  expect_match(problems_for(set = list(class = "")), "^class:", all = FALSE)
  expect_match(problems_for(set = list(class = "ab")), "^class:", all = FALSE)
  expect_match(problems_for(add = "class: b"), "^class:", all = FALSE)      # duplicate key
  expect_match(problems_for(add = "class: a"), "duplicate", all = FALSE)
})

test_that("a duplicate key and a header line that is not key: value are reported", {
  expect_match(problems_for(add = "lane: relay"), "duplicate", all = FALSE)
  expect_match(problems_for(add = "this is not a key value line"), "^header:", all = FALSE)
})

test_that("spec must be below, an existing file in the repo, or an absolute path", {
  expect_match(problems_for(set = list(spec = "docs/missing.md")), "^spec:", all = FALSE)
  expect_match(problems_for(set = list(spec = "../outside.md")), "^spec:", all = FALSE)
  expect_match(problems_for(set = list(spec = "docs")), "^spec:", all = FALSE)            # a folder is not a spec
  expect_length(problems_for(set = list(spec = "docs/spec.md")), 0)
  abs_spec <- file.path(withr::local_tempdir(), "abs-spec.md")
  writeLines("absolute spec", abs_spec)
  expect_length(problems_for(set = list(spec = abs_spec)), 0)
  expect_match(problems_for(set = list(spec = "below"), body = character()), "^spec:", all = FALSE)   # nothing below
})

test_that("a CRLF brief parses like an LF brief", {
  lf <- read_brief(brief_in(eol = "\n"))
  crlf <- read_brief(brief_in(eol = "\r\n"))
  expect_identical(crlf$fields, lf$fields)
  expect_identical(crlf$sections, lf$sections)
  expect_false(any(grepl("\r", unlist(crlf$fields))))
  expect_false(any(grepl("\r", unlist(crlf$sections))))
  expect_length(validate_brief(crlf), 0)
})

test_that("a byte-order mark is ignored and a file that is not UTF-8 is refused", {
  path <- brief_in()
  bytes <- readBin(path, "raw", file.size(path))
  with_bom <- file.path(dirname(path), "bom.md")
  writeBin(c(as.raw(c(0xef, 0xbb, 0xbf)), bytes), with_bom)
  expect_identical(read_brief(with_bom)$fields, read_brief(path)$fields)
  bad <- file.path(dirname(path), "latin1.md")
  writeBin(c(bytes, as.raw(c(0x20, 0xe5, 0x0a))), bad)   # a lone 0xE5: Latin-1 "a with ring", invalid UTF-8
  expect_error(read_brief(bad), "UTF-8")
})

test_that("a file with a NUL byte is refused, not silently cut at it", {
  path <- brief_in(set = list(class = "a"))
  bytes <- readBin(path, "raw", file.size(path))
  at <- which(bytes == charToRaw("\n"))[1]                       # in the first header line
  nul <- file.path(dirname(path), "nul.md")
  writeBin(c(bytes[seq_len(at - 1L)], as.raw(0), charToRaw(" # really d"), bytes[at:length(bytes)]), nul)
  expect_error(read_brief(nul), "NUL")
})

test_that("a heading inside a code fence does not start a section", {
  b <- read_brief(brief_in(body = c("## Goal", "Example:", "```", "## Done when", "```", "", "## Done when", "real")))
  expect_match(b$sections$goal, "## Done when", fixed = TRUE)
  expect_equal(b$sections$done_when, "real")
})

# --- run ids and paths ---------------------------------------------------------------------------------------

test_that("run_paths accepts only [A-Za-z0-9][A-Za-z0-9_-]* and refuses Windows device names", {
  for (ok in c("r1", "toy-task-20261030T1234", "toy-task-20261030T1234-2", "a_b", "Z", "nul-20261030T1234")) {
    expect_no_error(run_paths(ok))
  }
  for (bad in c("x.", "x..", ".x", "a.b", "-x", "_x", "a b", "a:b", "a/b", "a\\b", "a*", "caf\u00e9", "",
                "NUL", "nul", "Con", "PRN", "aux", "COM1", "com9", "LPT1", "lpt9")) {
    expect_error(run_paths(bad), "run id", info = bad)
  }
  expect_error(run_paths(NA_character_), "run id")
  expect_error(run_paths(NULL), "run id")
})

# --- new_run --------------------------------------------------------------------------------------------------

test_that("new_run creates the folder layout, brief.md and spec-v1", {
  local_work()
  brief <- brief_in()
  id <- new_run(brief)
  p <- run_paths(id)
  expect_true(all(dir.exists(unlist(p[c("ws", "review", "rlib", "tmp", "spec", "logs", "briefings", "answers",
                                        "plan")]))))
  expect_true(file.exists(file.path(p$spec, "spec-v1.md")))
  expect_equal(read_state(id)$step, "gate_ws")
  expect_true(file.exists(p$brief))
  expect_identical(read_brief(p$brief)$fields, read_brief(brief)$fields)
  expect_match(id, "^toy-task-[0-9]{8}T[0-9]{4}(-[0-9]+)?$")
})

# The personnummer regex of the opencode data guard, copied verbatim from guard/oc_data_guard.js:97 (read-only
# reference; the guard itself is neither imported nor edited).
GUARD_PERSONNUMMER <- "(?<![0-9])((?:19|20)[0-9]{6}|[0-9]{6})[-+]?([0-9]{4})(?![0-9])"

test_that("a run id never matches the data guard's personnummer shape (dry-run fix 5, B)", {
  # 2026-11-12 21:40 made the old id `toy-task-20261112-2140`, which passes the guard's Luhn check and blocked
  # every tool output naming the run folder (toy run 5)
  at <- as.POSIXct("2026-11-12 21:40:00", tz = "UTC")
  expect_match("toy-task-20261112-2140", GUARD_PERSONNUMMER, perl = TRUE)   # the old form is what the guard saw
  local_work()
  id <- new_run(brief_in(), now = at)
  expect_identical(id, "toy-task-20261112T2140")
  expect_false(grepl(GUARD_PERSONNUMMER, id, perl = TRUE))
  id2 <- new_run(brief_in(), now = at)                                       # a taken id gets the suffix
  expect_identical(id2, "toy-task-20261112T2140-2")
  expect_false(grepl(GUARD_PERSONNUMMER, id2, perl = TRUE))
  expect_no_error(run_paths(id))
})

test_that("no minute of a day gives a run id in the personnummer shape, with or without a suffix", {
  minutes <- as.POSIXct("2026-11-12 00:00:00", tz = "UTC") + 60 * (0:1439)
  ids <- run_id_base("toy-task", minutes)
  expect_length(unique(ids), 1440L)
  expect_match(ids, "^toy-task-20261112T[0-9]{4}$")
  expect_false(any(grepl(GUARD_PERSONNUMMER, ids, perl = TRUE)))
  expect_false(any(grepl(GUARD_PERSONNUMMER, paste0(ids, "-2"), perl = TRUE)))
  # the guard's shape is real: the same minutes in the old form match for some of them
  old <- paste0("toy-task-", format(minutes, "%Y%m%d-%H%M"))
  expect_true(any(grepl(GUARD_PERSONNUMMER, old, perl = TRUE)))
})

test_that("with spec: below, spec-v1 is the brief's text after its header", {
  local_work()
  b <- read_brief(brief_in())
  id <- new_run(b$path)
  spec <- readLines(file.path(run_paths(id)$spec, "spec-v1.md"), warn = FALSE)
  expect_identical(spec[1], "## Goal")
  expect_match(paste(spec, collapse = "\n"), "T-11", fixed = TRUE)
  expect_false(any(grepl("^(id|repo|base|class|lane):", spec)))
})

test_that("a spec file in the repo is copied with LF endings; the source repo is only read", {
  local_work()
  writeBin(charToRaw("first line\r\nsecond line\r\n"), file.path(repo$dir, "docs", "spec.md"))
  list_repo <- function() list.files(repo$dir, recursive = TRUE, all.files = TRUE, include.dirs = TRUE)
  before <- list(files = list_repo(), mtimes = file.mtime(file.path(repo$dir, list_repo())))
  id <- new_run(brief_in(set = list(spec = "docs/spec.md")))
  raw <- readBin(file.path(run_paths(id)$spec, "spec-v1.md"), "raw", 1000)
  expect_identical(rawToChar(raw), "first line\nsecond line\n")
  after <- list(files = list_repo(), mtimes = file.mtime(file.path(repo$dir, list_repo())))
  expect_identical(after, before)
})

test_that("new_run records brief_sha, the fresh state, and refuses an invalid brief without creating anything", {
  local_work()
  id <- new_run(brief_in())
  st <- read_state(id)
  p <- run_paths(id)
  expect_identical(st$brief_sha, file_sha256(p$brief))
  expect_match(st$brief_sha, "^[0-9a-f]{64}$")
  expect_equal(st$run_id, id)
  expect_equal(st$brief, p$brief)
  expect_identical(st$plan_stage, TRUE)
  expect_equal(st$status, "running")
  before <- list.files(work_root())
  expect_error(new_run(brief_in(set = list(class = "A"))), "class")
  expect_identical(list.files(work_root()), before)
})

test_that("new_run takes plan_stage from the brief", {
  local_work()
  expect_identical(read_state(new_run(brief_in(set = list(plan_stage = "no"))))$plan_stage, FALSE)
})

test_that("run ids are unique for the same brief in the same minute", {
  local_work()
  brief <- brief_in()
  now <- as.POSIXct("2026-10-30 12:34:56")
  ids <- c(new_run(brief, now = now), new_run(brief, now = now), new_run(brief, now = now))
  expect_identical(ids, c("toy-task-20261030T1234", "toy-task-20261030T1234-2", "toy-task-20261030T1234-3"))
  expect_true(all(dir.exists(vapply(ids, function(i) run_paths(i)$run, ""))))
  expect_false(identical(new_run(brief), new_run(brief)))   # and with the real clock
})

test_that("generated run ids are safe even for a brief id that is a Windows device name", {
  local_work()
  id <- new_run(brief_in(set = list(id = "nul")), now = as.POSIXct("2026-10-30 12:34:00"))
  expect_equal(id, "nul-20261030T1234")
  expect_true(dir.exists(run_paths(id)$run))
})

# --- sha256 and write_lf ---------------------------------------------------------------------------------------

test_that("file_sha256 gives the SHA-256 of the file's bytes", {
  f <- withr::local_tempfile()
  writeBin(charToRaw("abc"), f)
  expect_identical(file_sha256(f), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  expect_error(file_sha256(file.path(dirname(f), "missing.bin")), "file not found")
  # no program is started: a broken Node must not break hashing (or new_run)
  withr::local_envvar(RELAY_FAKE_NODE = file.path(dirname(f), "no-such-node-fake.R"))
  expect_identical(file_sha256(f), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
  local_work()
  expect_no_error(new_run(brief_in()))
})

test_that("write_lf writes UTF-8 with LF endings and a final newline", {
  f <- withr::local_tempfile()
  write_lf(c("caf\u00e9", "x\r\ny\r", "z"), f)
  raw <- readBin(f, "raw", 100)
  expect_identical(raw, c(charToRaw("caf"), as.raw(c(0xc3, 0xa9)), charToRaw("\nx\ny\nz\n")))
  write_lf("one\ntwo\n", f)
  expect_identical(rawToChar(readBin(f, "raw", 100)), "one\ntwo\n")   # no second newline added
})

# --- state ------------------------------------------------------------------------------------------------------

STATE_FIELDS_EXPECTED <- c("run_id", "brief", "brief_sha", "plan_stage", "step", "status", "plan_version",
  "fix_round", "plan_revisions", "bonus", "has_code", "qwen_plan_session", "qwen_session", "review_session",
  "last_review_commit", "last_review", "base_counts", "fingerprints", "active_seconds", "briefing_count", "stop",
  "pending_answer", "answers_for_qwen", "driver_pid", "created", "updated", "push_dirs", "outside_warnings",
  "plan_files", "base_sha", "tree_gated_head", "packet_gated", "driver_created", "base_unscannable", "outside_chain", "review_void", "answer_shas",
  "carl_answers", "approved_plan_review")

test_that("a new run's state has exactly the shared fields (plus T3.2's) with their starting values", {
  local_work()
  st <- read_state(new_run(brief_in()))
  expect_setequal(names(st), STATE_FIELDS_EXPECTED)
  expect_identical(c(st$plan_version, st$fix_round, st$plan_revisions, st$briefing_count, st$plan_files),
                   rep(0L, 5))
  expect_identical(st$bonus, list(revise = 0L, hours = 0L))
  expect_false(st$has_code)
  expect_equal(st$active_seconds, 0)                          # JSON has one number type: 0 reads back as integer
  expect_identical(st$answers_for_qwen, character(0))
  expect_identical(st$outside_warnings, character(0))
  expect_null(st$push_dirs); expect_null(st$stop); expect_null(st$driver_pid); expect_null(st$qwen_session)
  expect_match(st$created, "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$")
  expect_match(st$updated, "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$")
})

test_that("write_state round-trips every field type and sets updated", {
  local_work()
  id <- new_run(brief_in())
  st <- read_state(id)
  st$updated <- "1999-01-01T00:00:00Z"
  st$step <- "review"
  st$stop <- list(kind = "ceiling", resume_step = "plan_revise", briefing = NULL, n = 2L, what = "revisions")
  st$base_counts <- list(passed = 12L, failed = 0L)
  st$fingerprints <- list(guard = "abc", oc_temp = "def")
  st$push_dirs <- c("analysis", "src", "doc")
  st$outside_warnings <- c("one", "two: with colon")
  st$active_seconds <- 1234.56789012345                       # more than jsonlite's default 4 digits
  st$qwen_session <- "ses_abc"
  write_state(id, st)
  back <- read_state(id)
  expect_identical(back$stop$what, "revisions")
  expect_true("briefing" %in% names(back$stop)); expect_null(back$stop$briefing)
  expect_identical(back$stop$n, 2L)
  expect_identical(back$base_counts, list(passed = 12L, failed = 0L))
  expect_identical(back$fingerprints, list(guard = "abc", oc_temp = "def"))
  expect_identical(back$push_dirs, c("analysis", "src", "doc"))
  expect_identical(back$outside_warnings, c("one", "two: with colon"))
  expect_identical(back$active_seconds, 1234.56789012345)
  expect_identical(back$qwen_session, "ses_abc")
  expect_identical(back$step, "review")
  expect_false(identical(back$updated, "1999-01-01T00:00:00Z"))
  expect_match(back$updated, "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$")
})

test_that("write_state leaves no temporary file behind and refuses another run's state", {
  local_work()
  id <- new_run(brief_in()); id2 <- new_run(brief_in(), now = as.POSIXct("2026-01-01 00:00:00"))
  write_state(id, read_state(id))
  expect_identical(sort(list.files(run_paths(id)$run, pattern = "state")), "state.json")
  expect_error(write_state(id, read_state(id2)), "run_id")
})

test_that("the atomic write retries a failing rename, then gives up loudly and keeps the old file", {
  f <- file.path(withr::local_tempdir(), "state.json")
  writeLines("old", f)
  calls <- 0L
  flaky <- function(from, to) { calls <<- calls + 1L; if (calls <= 2L) FALSE else file.rename(from, to) }
  write_atomic("new\n", f, rename = flaky, wait_s = 0)
  expect_equal(calls, 3L)
  expect_identical(readLines(f), "new")
  expect_identical(list.files(dirname(f)), "state.json")

  calls <- 0L
  never <- function(from, to) { calls <<- calls + 1L; FALSE }
  expect_error(write_atomic("newer\n", f, rename = never, wait_s = 0), "state.json")
  expect_equal(calls, 5L)
  expect_identical(readLines(f), "new")                        # the previous content survives
  expect_identical(list.files(dirname(f)), "state.json")      # and the temporary file is removed

  warns <- function(from, to) { warning("sharing violation on state.json"); FALSE }
  expect_error(write_atomic("newer\n", f, rename = warns, tries = 2L, wait_s = 0), "sharing violation")   # the cause is reported
})

test_that("update_state is a read-modify-write of named fields and never writes a stale copy", {
  local_work()
  id <- new_run(brief_in())
  stale <- read_state(id)
  update_state(id, step = "plan", plan_version = 1L)
  st <- update_state(id, fix_round = 2L, bonus = list(revise = 1L, hours = 0L))
  expect_equal(st$step, "plan")                               # the first update survived the second
  expect_equal(st$fix_round, 2L)
  expect_identical(read_state(id), st)                        # returns what it wrote
  expect_equal(stale$step, "gate_ws")                         # the stale copy is untouched (and never written)
  # a field set to NULL stays a field, with value NULL
  update_state(id, last_review = "C:\\x\\review.txt")
  st <- update_state(id, last_review = NULL)
  expect_true("last_review" %in% names(st)); expect_null(st$last_review)
})

test_that("update_state rejects unknown and unnamed fields and cannot change the run id", {
  local_work()
  id <- new_run(brief_in())
  expect_error(update_state(id, stpe = "plan"), "stpe")
  expect_error(update_state(id, "plan"), "named")
  expect_error(update_state(id, run_id = "other"), "named")   # binds update_state's own run_id argument: no field is left
  expect_error(update_state(id, updated = "1999-01-01T00:00:00Z"), "read-only")
  expect_identical(read_state(id)$run_id, id)
  expect_error(update_state(id), "nothing", ignore.case = TRUE)
  expect_error(read_state("no-such-run-20260101-0000"), "state")
})

test_that("read_state's retry muffles the Permission-denied warning of a read during a rename; other warnings pass (M9)", {
  local_work()
  id <- new_run(brief_in())
  real <- read_text_lines
  n <- 0L
  mock_relay_fn("read_text_lines", function(path, ...) {
    n <<- n + 1L
    if (n == 1L) { warning("cannot open file 'state.json': Permission denied"); stop("cannot open the connection") }
    real(path, ...)
  })
  expect_no_warning(st <- read_state(id, wait_s = 0))
  expect_equal(st$run_id, id); expect_equal(n, 2L)
  mock_relay_fn("read_text_lines", function(path, ...) { warning("some other warning"); real(path, ...) })
  expect_warning(read_state(id), "some other warning")
})

# --- runs.tsv and the driver log ---------------------------------------------------------------------------------

test_that("RUNS_COLUMNS is the shared column list", {
  expect_identical(RUNS_COLUMNS, c("run_id", "step", "label", "attempt", "role", "model", "session", "rc",
    "seconds", "queue_wait_s", "input", "cache_write", "cache_read", "output", "reasoning", "turns", "outcome",
    "counted", "note"))
})

test_that("log_row writes RUNS_COLUMNS in order with NA for missing", {
  local_work()
  id <- new_run(brief_in())
  log_row(id, list(step = "plan", run_id = id, role = "qwen", seconds = 12.5, note = "a\tb\nc"))
  log_row(id, list(run_id = id, step = "review", rc = 0L))
  lines <- readLines(run_paths(id)$runs_tsv)
  expect_length(lines, 3)
  expect_identical(strsplit(lines[1], "\t")[[1]], RUNS_COLUMNS)
  row1 <- strsplit(lines[2], "\t", fixed = TRUE)[[1]]
  expect_length(row1, length(RUNS_COLUMNS))                   # the tab and newline in `note` did not add columns
  names(row1) <- RUNS_COLUMNS
  expect_equal(unname(row1[c("run_id", "step", "role", "seconds", "note")]), c(id, "plan", "qwen", "12.5", "a b c"))
  expect_equal(unname(row1[c("label", "attempt", "model", "turns")]), rep("NA", 4))
  tsv <- utils::read.delim(run_paths(id)$runs_tsv, quote = "", na.strings = "NA", stringsAsFactors = FALSE)
  expect_equal(nrow(tsv), 2); expect_equal(tsv$step, c("plan", "review")); expect_equal(tsv$rc, c(NA, 0))
})

test_that("log_row rejects columns that are not RUNS_COLUMNS and values that are not single", {
  local_work()
  id <- new_run(brief_in())
  expect_error(log_row(id, list(run_id = id, bogus = 1)), "bogus")
  expect_error(log_row(id, list(run_id = id, step = c("a", "b"))), "step")
  expect_error(log_row(id, list("unnamed")), "named")
  expect_false(file.exists(run_paths(id)$runs_tsv))           # nothing was written by the failed calls
})

test_that("log_event appends timestamped lines to the driver log", {
  local_work()
  id <- new_run(brief_in())
  log_event(id, "driver started RELAY_TEST=1")
  log_event(id, "two\nlines")
  lines <- readLines(run_paths(id)$driver_log)
  expect_length(lines, 2)
  expect_match(lines[1], "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z driver started RELAY_TEST=1$")
  expect_match(lines[2], " two lines$")
  expect_false(as.raw(13) %in% readBin(run_paths(id)$driver_log, "raw", file.size(run_paths(id)$driver_log)))
})

# --- spec versions ----------------------------------------------------------------------------------------------

test_that("newest_spec returns the highest numbered spec-v<k>.md", {
  local_work()
  id <- new_run(brief_in())
  p <- run_paths(id)
  expect_equal(newest_spec(id), file.path(p$spec, "spec-v1.md", fsep = "\\"))
  for (f in c("spec-v2.md", "spec-v9.md", "spec-v10.md", "spec-v11.md.bak", "spec-vx.md", "notes.md")) {
    writeLines("x", file.path(p$spec, f))
  }
  expect_equal(newest_spec(id), file.path(p$spec, "spec-v10.md", fsep = "\\"))
  unlink(file.path(p$spec, list.files(p$spec)))
  expect_error(newest_spec(id), "spec")
})
