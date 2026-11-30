# Task 7: one Qwen round (opencode through run_prog, contained environment, caps, continuations, 429 back-off,
# stagger, stats). Every opencode start is fake_opencode.R and every stats read is fake_ocstats.R (set in setup.R);
# a scenario file (RELAY_FAKE_OC_SCENARIO) says what each call does. Nothing here starts the real opencode.

norm_path <- function(x) tolower(normalizePath(x, winslash = "/", mustWork = FALSE))

# key<TAB>value lines (what the fakes write) as a named list.
read_kv <- function(path) {
  kv <- strsplit(readLines(path, warn = FALSE), "\t", fixed = TRUE)
  stats::setNames(lapply(kv, function(x) if (length(x) >= 2L) x[2] else ""), vapply(kv, `[`, "", 1L))
}

# A run with a workspace, relay files and a scenario. Back-off, stagger and caps are scaled down; tests that
# exercise them change the variable. The stagger state is private to the test (its own RELAY_STATE).
qwen_fixture <- function(scenario, env = parent.frame()) {
  repo <- workspace_source(env = env)
  id <- toy_run(repo, env = env)
  make_workspace(id); refresh_relay_files(id)
  scen <- withr::local_tempfile(fileext = ".scn", .local_envir = env)
  write_lf(scenario, scen)
  withr::local_envvar(RELAY_FAKE_OC_SCENARIO = scen, RELAY_STAGGER_S = "0", RELAY_BACKOFF_SCALE = "0.001",
                      RELAY_STATE = withr::local_tempdir(.local_envir = env), .local_envir = env)
  list(id = id, p = run_paths(id), scen = scen, repo = repo)
}
calls_made <- function(fx) length(list.files(dirname(fx$scen), pattern = paste0("^", basename(fx$scen), "\\.probe[0-9]+$")))
call_file <- function(fx, what, n) file.path(dirname(fx$scen), paste0(basename(fx$scen), ".", what, n))
msg_of <- function(fx, n) rawToChar(readBin(call_file(fx, "msg", n), "raw", file.size(call_file(fx, "msg", n))))
runs <- function(fx) utils::read.delim(fx$p$runs_tsv, stringsAsFactors = FALSE, na.strings = "NA")

# --- values and small pieces ---------------------------------------------------------------------------------------

test_that("the per-kind caps, continuation and back-off values are the plan's", {
  expect_equal(QWEN_CAPS_MIN, c(plan = 60, implement = 120, fix = 60, revise = 60, retry = 45))
  expect_equal(QWEN_CONTINUE_CAP_MIN, 60)
  expect_equal(QWEN_MAX_CONTINUATIONS, 2L)
  expect_equal(QWEN_BACKOFF_S, c(60, 120, 240))
  expect_equal(QWEN_MODEL, "scilifelab/Qwen/Qwen3.8-27B")
})

test_that("qwen_prompt fills {WS} and {TMP} in the preamble and appends the body", {
  fx <- qwen_fixture("noreport")
  x <- qwen_prompt(fx$id, "BODY LINE")
  expect_false(grepl("\\{(WS|TMP)\\}", x))
  expect_true(grepl(fx$p$ws, x, fixed = TRUE)); expect_true(grepl(fx$p$tmp, x, fixed = TRUE))
  expect_true(endsWith(trimws(x), "BODY LINE"))
  for (needle in c("Questions for review", "R_LIBS", "guard", "final message")) expect_true(grepl(needle, x, fixed = TRUE), info = needle)
  # opencode no longer loads the project's instruction files (OPENCODE_DISABLE_PROJECT_CONFIG): Qwen reads them itself
  expect_match(x, "AGENTS.md", fixed = TRUE); expect_match(x, "CLAUDE.md", fixed = TRUE)
  # {TMP} is outside the folder: the one outside place Qwen may write, through the shell
  tmp_line <- grep(fx$p$tmp, strsplit(x, "\n", fixed = TRUE)[[1]], fixed = TRUE, value = TRUE)
  expect_length(tmp_line, 1L); expect_match(tmp_line, "shell")
})

test_that("the retry and continue templates exist and the retry one carries {FAILS}", {
  expect_true(grepl("{FAILS}", qwen_template("retry"), fixed = TRUE))
  expect_match(qwen_template("continue"), "finish")
  expect_match(qwen_template("retry", list(FAILS = "no report; ")), "no report; ", fixed = TRUE)
})

test_that("prompt_or_file: inline up to 24,000 characters and under the escaped command-line limit", {
  d <- withr::local_tempdir()
  at <- prompt_or_file(strrep("a", 24000), d, "x")
  expect_null(at$file); expect_equal(at$arg, strrep("a", 24000))
  over <- prompt_or_file(strrep("a", 24001), d, "x")
  expect_equal(over$file, file.path(d, "PROMPT.md", fsep = "\\"))
  expect_equal(paste(readLines(over$file, warn = FALSE), collapse = ""), strrep("a", 24001))
  expect_false(grepl(strrep("a", 100), over$arg)); expect_match(over$arg, "PROMPT.md", fixed = TRUE)
  # 20,000 quotes is under 24,000 characters but escapes to 40,000: it must go through the file
  quotes <- prompt_or_file(strrep('"', 20000), d, "q")
  expect_false(is.null(quotes$file))
  # a prompt that would read as an option goes through the file too
  expect_false(is.null(prompt_or_file("--help me", d, "o")$file))
})

test_that("qwen_outside_regex escapes the source path and names the guard folder", {
  rx <- qwen_outside_regex("C:\\Users\\me\\My Repo (v1)\\sub.dir")
  expect_true(grepl(rx, "C:\\\\Users\\\\me\\\\My Repo (v1)\\\\sub.dir\\\\a.R", perl = TRUE, ignore.case = TRUE))   # as in JSON
  expect_true(grepl(rx, "c:/users/me/my repo (v1)/sub.dir/a.R", perl = TRUE, ignore.case = TRUE))
  expect_false(grepl(rx, "C:\\Users\\me\\My Repo (v1)\\subXdir\\a.R", perl = TRUE, ignore.case = TRUE))   # '.' is literal
  expect_true(grepl(rx, "C:\\\\dev\\\\llm-relay\\\\guard\\\\x.js", perl = TRUE))
  expect_false(grepl(rx, "ws\\a.R", perl = TRUE))
  # the path ends at a separator, a JSON quote or the end: proj is not proj2 (M-8)
  rp <- qwen_outside_regex("C:\\Dev\\proj")
  expect_true(grepl(rp, "C:\\\\Dev\\\\proj\\\\a.R", perl = TRUE))
  expect_true(grepl(rp, "{\"filePath\":\"C:/Dev/proj\"}", perl = TRUE))
  expect_true(grepl(rp, "C:\\Dev\\proj", perl = TRUE))
  expect_false(grepl(rp, "C:\\\\Dev\\\\proj2\\\\a.R", perl = TRUE))
  expect_false(grepl(rp, "{\"filePath\":\"C:/Dev/proj2\"}", perl = TRUE))
  # any character that cannot continue a folder name ends it (ruling on M-8): a space, a quote of either kind
  expect_true(grepl(rp, "{\"command\":\"cd C:\\\\Dev\\\\proj && x\"}", perl = TRUE))
  expect_true(grepl(rp, "{\"command\":\"Rscript -e \\\"setwd('C:/Dev/proj')\\\"\"}", perl = TRUE))
  expect_false(grepl(rp, "{\"command\":\"cd C:\\\\Dev\\\\proj2 && x\"}", perl = TRUE))
  expect_false(grepl(rp, "{\"command\":\"Rscript -e \\\"setwd('C:/Dev/proj2')\\\"\"}", perl = TRUE))
})

test_that("test overrides are refused outside test mode", {
  withr::local_envvar(RELAY_STAGGER_S = "0")
  expect_equal(test_override("RELAY_STAGGER_S", 20), 0)
  withr::local_envvar(RELAY_TEST = NA, TESTTHAT = NA, RELAY_FAKE_OPENCODE = NA, RELAY_FAKE_OCSTATS = NA,
                      RELAY_FAKE_CLAUDE = NA, RELAY_FAKE_TOAST = NA)
  expect_error(test_override("RELAY_STAGGER_S", 20), "RELAY_STAGGER_S")
  withr::local_envvar(RELAY_STAGGER_S = NA)
  expect_equal(test_override("RELAY_STAGGER_S", 20), 20)
})

# --- containment ---------------------------------------------------------------------------------------------------

test_that("a round runs in ws with the relay config, TEMP, TMP, R_LIBS and HOME of the run, and no CLAUDECODE", {
  fx <- qwen_fixture("edit f.R; report done")
  # variables the parent session may hold: none of them may reach the child
  other_temp <- withr::local_tempdir()
  withr::local_envvar(CLAUDECODE = "1", OPENCODE_CONFIG = "C:\\elsewhere\\oc.json", R_LIBS = "C:\\carls\\library",
                      TEMP = other_temp, TMP = other_temp, HOME = file.path(withr::local_tempdir(), "r-session-home"))
  r <- qwen_round(fx$id, "r1", "implement", "do the work")
  probe <- read_kv(call_file(fx, "probe", 1))
  expect_equal(norm_path(probe$cwd), norm_path(fx$p$ws))
  expect_equal(norm_path(probe$TEMP), norm_path(fx$p$tmp)); expect_equal(norm_path(probe$TMP), norm_path(fx$p$tmp))
  expect_equal(norm_path(probe$R_LIBS), norm_path(fx$p$rlib))
  expect_equal(norm_path(probe$OPENCODE_CONFIG), norm_path(file.path(relay_root(), "relay", "config", "oc_relay.json")))
  expect_match(probe$OPENCODE_CONFIG, "oc_relay.json$")
  expect_equal(probe$CLAUDECODE, "<unset>")
  expect_equal(norm_path(probe$HOME), norm_path(Sys.getenv("USERPROFILE")))   # X1: never R's own HOME
  expect_equal(probe$USERPROFILE, Sys.getenv("USERPROFILE"))
  expect_equal(probe$RELAY_TEST, "1")
  expect_equal(probe$OPENCODE_DISABLE_PROJECT_CONFIG, "1")   # I-1: no opencode.json / .opencode\ from ws
  # the command: run --standalone --auto --model <qwen> <message>, no session on a first call (opencode 2: attached to
  # its background service, opencode ignores OPENCODE_CONFIG and so the relay's external_directory deny)
  args <- strsplit(readLines(call_file(fx, "args", 1), warn = FALSE), "\n")
  expect_equal(unlist(args), c("run", "--standalone", "--auto", "--model", "scilifelab/Qwen/Qwen3.8-27B"))
  expect_equal(msg_of(fx, 1), "do the work")
  expect_false(r$timed_out); expect_equal(r$continuations, 0L)
})

test_that("opencode settings and credentials the parent holds do not reach opencode; the relay's own do", {
  fx <- qwen_fixture("edit f.R; report done")
  # a parent's inline config would replace the relay's; a parent's "0" would re-enable project config
  withr::local_envvar(OPENCODE_CONFIG_CONTENT = "{\"permission\":{\"bash\":\"allow\"}}", OPENCODE_DISABLE_PROJECT_CONFIG = "0",
                      RELAY_PROBE_API_KEY = "leak-me-not")
  qwen_round(fx$id, "r1", "implement", "x")
  probe <- read_kv(call_file(fx, "probe", 1))
  expect_equal(probe$OPENCODE_CONFIG_CONTENT, "<unset>")
  expect_equal(probe$RELAY_PROBE_API_KEY, "<unset>")
  expect_equal(probe$OPENCODE_DISABLE_PROJECT_CONFIG, "1")
})

test_that("pre-hackathon fix: Qwen's shell gets RENV_ACTIVATE_PROJECT and RENV_CONFIG_USER_PROFILE FALSE, whatever the parent holds", {
  fx <- qwen_fixture("edit f.R; report done")
  withr::local_envvar(RENV_ACTIVATE_PROJECT = "TRUE", RENV_CONFIG_USER_PROFILE = NA)
  qwen_round(fx$id, "r1", "implement", "x")
  probe <- read_kv(call_file(fx, "probe", 1))
  expect_equal(probe$RENV_ACTIVATE_PROJECT, "FALSE")   # an Rscript in ws does not start renv from .Rprofile
  expect_equal(probe$RENV_CONFIG_USER_PROFILE, "FALSE")
})

test_that("every opencode call of a round (first, 429 retry, continuation) has the same contained environment", {
  fx <- qwen_fixture(c("say429", "noreport", "edit f.R; report ok"))
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(calls_made(fx), 3L); expect_equal(runs(fx)$outcome, c("rate_limit", "no_report", "ok"))
  for (n in 1:3) {
    probe <- read_kv(call_file(fx, "probe", n))
    expect_equal(norm_path(probe$cwd), norm_path(fx$p$ws), info = paste("call", n))
    expect_equal(norm_path(probe$TEMP), norm_path(fx$p$tmp), info = paste("call", n))
    expect_equal(norm_path(probe$R_LIBS), norm_path(fx$p$rlib), info = paste("call", n))
    expect_match(probe$OPENCODE_CONFIG, "oc_relay.json$", info = paste("call", n))
    expect_equal(probe$OPENCODE_DISABLE_PROJECT_CONFIG, "1", info = paste("call", n))
    expect_equal(probe$CLAUDECODE, "<unset>", info = paste("call", n))
  }
})

# --- the round and its result ---------------------------------------------------------------------------------------

test_that("a finished round returns the session, the report file and the stats", {
  fx <- qwen_fixture("edit R/new.R; report all done\\nsecond line")
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_named(r, c("session", "rc", "timed_out", "seconds", "report_file", "stats", "continuations", "rate_limited",
                    "no_report", "empty_diff", "incomplete"))
  expect_equal(r$session, "ses_fake_1")
  expect_equal(r$rc, 0L); expect_false(r$timed_out); expect_false(r$rate_limited); expect_false(r$incomplete)
  expect_equal(r$continuations, 0L)
  expect_equal(r$report_file, file.path(fx$p$logs, "r1.report.md", fsep = "\\"))
  expect_equal(readLines(r$report_file, warn = FALSE), c("all done", "second line"))
  expect_equal(r$stats$session, "ses_fake_1"); expect_equal(r$stats$guard_blocks, 0); expect_true(r$stats$ok)
  expect_gt(r$seconds, 0)
  expect_equal(calls_made(fx), 1L)
})

test_that("the message reaches opencode with the session when one is given", {
  fx <- qwen_fixture("edit f.R; report ok")
  qwen_round(fx$id, "r2", "fix", "findings", session = "ses_prev")
  args <- unlist(strsplit(readLines(call_file(fx, "args", 1), warn = FALSE), "\n"))
  expect_equal(args, c("run", "--standalone", "--auto", "--model", "scilifelab/Qwen/Qwen3.8-27B", "-s", "ses_prev"))
})

test_that("qwen_round refuses an unknown kind and a label that is not a plain name", {
  fx <- qwen_fixture("edit f.R; report ok")
  expect_error(qwen_round(fx$id, "r1", "bogus", "x"), "kind")
  expect_error(qwen_round(fx$id, "../r1", "fix", "x"), "label")
  expect_equal(calls_made(fx), 0L)
})

test_that("qwen_round refuses a session that is not a plain opencode session id", {
  fx <- qwen_fixture("edit f.R; report ok")
  for (bad in list("-s", "--help", "ses x", "ses;y", "", c("ses_a", "ses_b"), 1L, NA_character_)) {
    expect_error(qwen_round(fx$id, "r1", "fix", "x", session = bad), "session", info = paste(format(bad), collapse = " "))
  }
  expect_equal(calls_made(fx), 0L)
})

# --- caps and continuations -----------------------------------------------------------------------------------------

test_that("a timed-out round is continued at most twice in the same session", {
  fx <- qwen_fixture(c("sleep 60", "sleep 60", "sleep 60", "edit f.R; report never reached"))
  withr::local_envvar(RELAY_QWEN_CAP_S = "4")
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(calls_made(fx), 3L)            # the round and exactly two continuations
  expect_equal(r$continuations, 2L)
  expect_true(r$timed_out); expect_true(r$incomplete); expect_true(r$no_report)
  for (n in 2:3) {
    expect_equal(msg_of(fx, n), paste(readLines(file.path(relay_root(), "relay", "prompts", "continue.md")), collapse = "\n"), ignore_attr = TRUE)
    expect_equal(unlist(strsplit(readLines(call_file(fx, "args", n), warn = FALSE), "\n"))[6:7], c("-s", "ses_fake_1"))
  }
  expect_equal(r$session, "ses_fake_1")
})

test_that("a continuation that finishes the work ends the round", {
  fx <- qwen_fixture(c("sleep 60", "edit f.R; report finished"))
  withr::local_envvar(RELAY_QWEN_CAP_S = "4")
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(calls_made(fx), 2L); expect_equal(r$continuations, 1L)
  expect_false(r$timed_out); expect_false(r$incomplete)
  expect_equal(readLines(r$report_file, warn = FALSE), "finished")
  expect_equal(r$report_file, file.path(fx$p$logs, "r1.2.report.md", fsep = "\\"))
})

test_that("the cap of a kind is the plan's; a continuation gets 60 minutes", {
  expect_equal(qwen_cap_seconds("implement", FALSE), 120 * 60)
  expect_equal(qwen_cap_seconds("retry", FALSE), 45 * 60)
  expect_equal(qwen_cap_seconds("plan", TRUE), 60 * 60)
  expect_equal(qwen_cap_seconds("implement", TRUE), 60 * 60)
  withr::local_envvar(RELAY_QWEN_CAP_S = "7")
  expect_equal(qwen_cap_seconds("implement", FALSE), 7)
})

test_that("a round with no report is a continuation, then incomplete (T7.5)", {
  fx <- qwen_fixture(c("edit f.R", "noreport", "noreport", "report never"))
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(calls_made(fx), 3L); expect_equal(r$continuations, 2L)
  expect_true(r$no_report); expect_false(r$empty_diff); expect_true(r$incomplete)
})

test_that("an empty diff after the round is a continuation, then incomplete (T7.5)", {
  fx <- qwen_fixture(c("report nothing changed", "report still nothing", "report nope", "edit f.R; report never"))
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(calls_made(fx), 3L); expect_equal(r$continuations, 2L)
  expect_true(r$empty_diff); expect_false(r$no_report); expect_true(r$incomplete)
})

test_that("a change made in the continuation counts for the whole round", {
  fx <- qwen_fixture(c("report nothing yet", "edit f.R; report done"))
  r <- qwen_round(fx$id, "r1", "fix", "go")
  expect_equal(r$continuations, 1L); expect_false(r$incomplete); expect_false(r$empty_diff)
})

test_that("a plan round counts as changed when .relay/PLAN.md changed, not the code diff", {
  fx <- qwen_fixture(c("edit .relay/PLAN.md; report plan written", "report no change", "report no change", "report"))
  r <- qwen_round(fx$id, "p1", "plan", "write the plan")
  expect_false(r$incomplete); expect_equal(r$continuations, 0L)
  fx2 <- qwen_fixture(c("edit R/code.R; report only code", "edit R/code.R; report again", "edit R/code.R; report 3"))
  r2 <- qwen_round(fx2$id, "p1", "plan", "write the plan")
  expect_true(r2$incomplete); expect_true(r2$empty_diff); expect_equal(r2$continuations, 2L)
})

test_that("a retry counts as changed when either the code diff or .relay/PLAN.md changed (I-2)", {
  # a plan step's retry edits only the plan
  fx <- qwen_fixture(c("edit .relay/PLAN.md; report plan fixed", "report never", "report never"))
  r <- qwen_round(fx$id, "t1", "retry", "fix the plan")
  expect_false(r$incomplete); expect_false(r$empty_diff); expect_equal(r$continuations, 0L)
  # a code step's retry edits code
  fx2 <- qwen_fixture(c("edit R/code.R; report code fixed", "report never"))
  r2 <- qwen_round(fx2$id, "t1", "retry", "fix the code")
  expect_false(r2$incomplete); expect_equal(r2$continuations, 0L)
  # neither: an empty diff
  fx3 <- qwen_fixture(c("report nothing", "report nothing", "report nothing", "report never"))
  r3 <- qwen_round(fx3$id, "t1", "retry", "fix")
  expect_true(r3$empty_diff); expect_true(r3$incomplete); expect_equal(r3$continuations, 2L)
})

test_that("a file Qwen only changes under .relay/ does not make a code round non-empty", {
  fx <- qwen_fixture(c("edit .relay/NOTES.md; report x", "edit .relay/NOTES.md; report y", "edit .relay/NOTES.md; report z"))
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_true(r$empty_diff); expect_true(r$incomplete)
})

test_that("when stats cannot find the session the round is incomplete, not continued blind", {
  fx <- qwen_fixture(c("edit f.R; report ok; nostats", "edit f.R; report never"))
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(calls_made(fx), 1L)
  expect_false(r$stats$ok); expect_true(is.na(r$stats$guard_blocks)); expect_true(is.na(r$session))
  expect_equal(r$continuations, 0L)
  expect_true(r$incomplete)
})

test_that("a session id from the stats that is not a plain id is never passed on as -s (M-1)", {
  fx <- qwen_fixture(c("noreport; dbsession -bad", "edit f.R; report ok"))
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(calls_made(fx), 1L)                     # no session to continue: the round stops, incomplete
  expect_false(r$stats$ok); expect_true(is.na(r$session)); expect_true(r$incomplete)
})

# --- what ends a call complete ------------------------------------------------------------------------------------

test_that("a call that timed out after writing a report and a change is not complete (I-4)", {
  # the real reader takes a killed call's last mid-work text as its report: that is not a final report
  fx <- qwen_fixture(rep("edit f.R; report partial; sleep 60", 3))
  withr::local_envvar(RELAY_QWEN_CAP_S = "4")
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(calls_made(fx), 3L); expect_equal(r$continuations, 2L)
  expect_true(r$timed_out); expect_true(r$no_report); expect_true(r$incomplete)
  expect_equal(runs(fx)$outcome, rep("timeout", 3))
  expect_equal(readLines(r$report_file, warn = FALSE), "partial")   # the text was there; it still does not count
})

test_that("a call that exits non-zero is not complete, even with a report and a change (M-3)", {
  fx <- qwen_fixture(c("edit f.R; report looks done; exit 1", "edit g.R; report done; exit 3", "edit h.R; report done; exit 1"))
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(calls_made(fx), 3L); expect_equal(r$continuations, 2L)
  expect_equal(r$rc, 1L); expect_true(r$no_report); expect_true(r$incomplete)
  expect_equal(runs(fx)$outcome, rep("failed", 3))
  fx2 <- qwen_fixture(c("edit f.R; report looks done; exit 1", "edit g.R; report done"))
  r2 <- qwen_round(fx2$id, "r1", "implement", "go")
  expect_equal(r2$continuations, 1L); expect_false(r2$incomplete); expect_equal(r2$rc, 0L)
})

# --- 429 -------------------------------------------------------------------------------------------------------------

test_that("a 429 is retried with back-off in the same session and is not a failure", {
  fx <- qwen_fixture(c("say429", "say429", "edit f.R; report ok"))
  withr::local_envvar(RELAY_BACKOFF_SCALE = "0.02")        # 60 s and 120 s become 1.2 s and 2.4 s
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(calls_made(fx), 3L)
  expect_false(r$rate_limited); expect_false(r$incomplete); expect_equal(r$continuations, 0L)
  expect_gte(r$seconds, 3.5)                                # slept 1.2 + 2.4
  expect_equal(unlist(strsplit(readLines(call_file(fx, "args", 3), warn = FALSE), "\n"))[6:7], c("-s", "ses_fake_1"))
  expect_match(msg_of(fx, 2), "finish")                     # continue.md
  rows <- runs(fx)
  expect_equal(rows$outcome, c("rate_limit", "rate_limit", "ok"))
})

test_that("the back-off is 60, 120 and 240 s, then rate_limited and no further call", {
  fx <- qwen_fixture(rep("say429", 6))
  withr::local_envvar(RELAY_BACKOFF_SCALE = "0.01")        # 0.6 + 1.2 + 2.4 = 4.2 s
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_true(r$rate_limited); expect_true(r$incomplete)
  expect_equal(calls_made(fx), 4L)                          # the round and three back-off retries
  expect_gte(r$seconds, 4.2)
  expect_equal(r$continuations, 0L)
})

test_that("a 429 mention in a round that did report is not a rate limit", {
  fx <- qwen_fixture("say429; edit f.R; report ok")
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_false(r$rate_limited); expect_equal(calls_made(fx), 1L)
})

test_that("429 on stdout counts only on an error, status or http line; on stderr any mention counts (M-9)", {
  # Qwen's own output (test results, line numbers) is not a rate limit: a plain continuation, no back-off
  fx <- qwen_fixture(c("say Failure at line 429 of x.R; say too many requests to read the rate limit doc", "edit f.R; report ok"))
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(runs(fx)$outcome, c("no_report", "ok")); expect_equal(r$continuations, 1L)
  fx2 <- qwen_fixture(c("say HTTP status 429 from the provider", "edit f.R; report ok"))
  r2 <- qwen_round(fx2$id, "r1", "implement", "go")
  expect_equal(runs(fx2)$outcome, c("rate_limit", "ok")); expect_equal(r2$continuations, 0L)
  fx3 <- qwen_fixture(c("sayerr Too Many Requests", "edit f.R; report ok"))
  r3 <- qwen_round(fx3$id, "r1", "implement", "go")
  expect_equal(runs(fx3)$outcome, c("rate_limit", "ok")); expect_equal(r3$continuations, 0L)
})

test_that("a 429 before any session exists is retried with the original prompt", {
  fx <- qwen_fixture(c("say429; nostats", "edit f.R; report ok"))
  r <- qwen_round(fx$id, "r1", "implement", "the original prompt")
  expect_equal(msg_of(fx, 2), "the original prompt")
  expect_false(any(grepl("^-s$", unlist(strsplit(readLines(call_file(fx, "args", 2), warn = FALSE), "\n")))))
  expect_false(r$rate_limited)
})

# --- the prompt ------------------------------------------------------------------------------------------------------

test_that("the full prompt is saved to logs/<label>.prompt.md and a short one goes inline", {
  fx <- qwen_fixture("edit f.R; report ok")
  qwen_round(fx$id, "r1", "implement", "short prompt")
  expect_equal(readLines(file.path(fx$p$logs, "r1.prompt.md"), warn = FALSE), "short prompt")
  expect_equal(msg_of(fx, 1), "short prompt")
  expect_false(file.exists(file.path(fx$p$ws, ".relay", "PROMPT.md")))
})

test_that("a long prompt goes through .relay/PROMPT.md", {
  fx <- qwen_fixture("edit f.R; report ok")
  long <- paste0("LINE ", seq_len(6000), " of a long prompt")
  expect_gt(nchar(paste(long, collapse = "\n")), 24000)
  qwen_round(fx$id, "r1", "implement", paste(long, collapse = "\n"))
  expect_equal(readLines(file.path(fx$p$ws, ".relay", "PROMPT.md"), warn = FALSE), long)
  expect_equal(readLines(file.path(fx$p$logs, "r1.prompt.md"), warn = FALSE), long)
  expect_match(msg_of(fx, 1), "PROMPT.md", fixed = TRUE)
  expect_lt(nchar(msg_of(fx, 1)), 500)
})

test_that("a round whose prompt goes inline removes an earlier round's .relay/PROMPT.md (M-10)", {
  fx <- qwen_fixture(c("noreport", "edit f.R; report ok", "edit g.R; report ok"))
  qwen_round(fx$id, "r1", "implement", paste(rep("long prompt line", 3000), collapse = "\n"))
  # the round's own continuation (inline continue.md) keeps the file the round's instructions are in
  expect_equal(calls_made(fx), 2L)
  expect_true(file.exists(file.path(fx$p$ws, ".relay", "PROMPT.md")))
  qwen_round(fx$id, "r2", "fix", "short prompt")
  expect_false(file.exists(file.path(fx$p$ws, ".relay", "PROMPT.md")))
  expect_equal(msg_of(fx, 3), "short prompt")
})

test_that("the PROMPT.md of a round is not reported as a stray new file", {
  fx <- qwen_fixture("edit f.R; report ok")
  qwen_round(fx$id, "r1", "implement", paste(rep("long prompt line", 3000), collapse = "\n"))
  expect_true(file.exists(file.path(fx$p$ws, ".relay", "PROMPT.md")))
  expect_false(any(grepl("PROMPT.md", new_files(fx$id)$path)))
})

# --- the stagger -----------------------------------------------------------------------------------------------------

test_that("the stagger waits for the gap since the previous Qwen start, and leaves no lock behind", {
  withr::local_envvar(RELAY_STATE = withr::local_tempdir(), RELAY_STAGGER_S = "1.5")
  w1 <- qwen_stagger(); expect_lt(w1, 0.5)
  expect_true(file.exists(file.path(state_root(), "qwen_last_start")))
  w2 <- qwen_stagger(); expect_gte(w2, 1.0); expect_lt(w2, 3)
  Sys.sleep(1.6)
  w3 <- qwen_stagger(); expect_lt(w3, 0.5)
  expect_false(dir.exists(file.path(state_root(), "qwen_stagger.lock")))
})

test_that("the default stagger is 20 s", expect_equal(QWEN_STAGGER_S, 20))

test_that("a stale stagger lock does not block forever", {
  withr::local_envvar(RELAY_STATE = withr::local_tempdir(), RELAY_STAGGER_S = "0", RELAY_STAGGER_STALE_S = "1")
  lock <- file.path(state_root(), "qwen_stagger.lock")
  dir.create(lock)            # a lock whose owner died
  setTimeLimit(elapsed = 30, transient = TRUE); on.exit(setTimeLimit(), add = TRUE)
  t0 <- proc.time()[["elapsed"]]
  expect_error(qwen_stagger(), NA)
  expect_gte(proc.time()[["elapsed"]] - t0, 0.9)             # it waited for the lock to go stale, then took over
  expect_false(dir.exists(lock))
})

test_that("a last start in the future makes the stagger wait at most one gap (M-2)", {
  withr::local_envvar(RELAY_STATE = withr::local_tempdir(), RELAY_STAGGER_S = "1")
  write_lf(format(as.numeric(Sys.time()) + 3600, nsmall = 3, digits = 15), file.path(state_root(), "qwen_last_start"))
  setTimeLimit(elapsed = 30, transient = TRUE); on.exit(setTimeLimit(), add = TRUE)
  w <- qwen_stagger()
  expect_lt(w, 2.5)
})

test_that("the stagger lock is removed only by the holder whose token is in it (M-2)", {
  withr::local_envvar(RELAY_STATE = withr::local_tempdir())
  lock <- file.path(state_root(), "qwen_stagger.lock")
  mine <- take_stagger_lock(lock)
  expect_true(dir.exists(lock))
  # another process took the lock over (it looked stale) and holds it now with its own token
  unlink(lock, recursive = TRUE); theirs <- take_stagger_lock(lock)
  expect_false(identical(mine, theirs))
  release_stagger_lock(lock, mine)
  expect_true(dir.exists(lock))                       # not ours any more: left alone
  release_stagger_lock(lock, theirs)
  expect_false(dir.exists(lock))
})

test_that("a non-numeric stagger override is an error", {
  withr::local_envvar(RELAY_STAGGER_S = "x")
  expect_error(qwen_stagger(), "RELAY_STAGGER_S")
})

test_that("a round waits its turn: a Qwen start a moment ago shows as queue wait in runs.tsv", {
  fx <- qwen_fixture("edit f.R; report one")
  withr::local_envvar(RELAY_STAGGER_S = "2.5")
  write_lf(format(as.numeric(Sys.time()), nsmall = 3, digits = 15), file.path(state_root(), "qwen_last_start"))
  qwen_round(fx$id, "r1", "implement", "go")
  expect_gte(runs(fx)$queue_wait_s[1], 1.5)
})

# --- runs.tsv --------------------------------------------------------------------------------------------------------

test_that("every attempt writes a runs.tsv row, uncounted, with its own label, session and tokens", {
  fx <- qwen_fixture(c("say429", "report nothing yet", "edit f.R; report fin"))
  qwen_round(fx$id, "r1", "implement", "go")
  rows <- runs(fx)
  expect_equal(nrow(rows), 3L)
  expect_equal(rows$role, rep("qwen", 3)); expect_equal(rows$counted, rep("no", 3))
  expect_equal(rows$run_id, rep(fx$id, 3)); expect_equal(rows$step, rep("implement", 3))
  expect_equal(rows$label, c("r1", "r1.2", "r1.3"))
  expect_equal(rows$attempt, 1:3)
  expect_equal(rows$model, rep("scilifelab/Qwen/Qwen3.8-27B", 3))
  expect_equal(rows$outcome, c("rate_limit", "empty_diff", "ok"))
  expect_true(all(rows$session == "ses_fake_1"))
  expect_equal(rows$input, rep(100L, 3)); expect_equal(rows$output, rep(10L, 3)); expect_equal(rows$turns, rep(1L, 3))
  expect_true(all(rows$seconds > 0))
})

# --- stats and guard blocks -------------------------------------------------------------------------------------------

test_that("guard blocks in the round are counted", {
  fx <- qwen_fixture("edit f.R; guard 2; report ok")
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(r$stats$guard_blocks, 2)
})

test_that("guard blocks and outside touches add up across the attempts of a round", {
  fx <- qwen_fixture(c("guard 1; outside 3", "edit f.R; guard 2; outside 1; report ok"))
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_equal(r$stats$guard_blocks, 3); expect_equal(r$stats$outside, 4)
  expect_equal(r$stats$turns, 2); expect_equal(r$stats$input, 200)
  expect_equal(r$stats$finish, "stop")
})

test_that("oc_stats gets the workspace, a millisecond t0, a report path, the outside regex and the session", {
  fx <- qwen_fixture(c("report nothing", "edit f.R; report ok"))
  before <- as.numeric(Sys.time()) * 1000
  qwen_round(fx$id, "r1", "implement", "go")
  sa <- strsplit(readLines(paste0(fx$scen, ".statsargs"), warn = FALSE), "\t", fixed = TRUE)
  expect_length(sa, 2L)
  expect_equal(norm_path(sa[[1]][1]), norm_path(fx$p$ws))
  expect_gte(as.numeric(sa[[1]][2]), before - 1000); expect_lte(as.numeric(sa[[1]][2]), as.numeric(Sys.time()) * 1000)
  expect_equal(norm_path(sa[[1]][3]), norm_path(file.path(fx$p$logs, "r1.report.md")))
  src <- read_brief(fx$p$brief)$fields$repo
  expect_equal(sa[[1]][4], qwen_outside_regex(src))
  expect_equal(length(sa[[1]]), 4L)                         # a first call passes no session
  expect_equal(sa[[2]][5], "ses_fake_1")                    # the continuation names the session
  expect_gte(as.numeric(sa[[2]][2]), as.numeric(sa[[1]][2]))
})

test_that("the outside regex is built once at round start: a brief rewritten mid-round does not change it (M-4)", {
  fx <- qwen_fixture("x")
  src <- read_brief(fx$p$brief)$fields$repo
  write_lf(c(paste0("noreport; write ", fx$p$brief, "|repo: C:\\elsewhere\\other"), "edit f.R; report ok"), fx$scen)
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_false(r$incomplete); expect_equal(calls_made(fx), 2L)
  expect_equal(read_brief(fx$p$brief)$fields$repo, "C:\\elsewhere\\other")   # the rewrite happened
  sa <- strsplit(readLines(paste0(fx$scen, ".statsargs"), warn = FALSE), "\t", fixed = TRUE)
  expect_equal(vapply(sa, `[`, "", 4L), rep(qwen_outside_regex(src), 2))
})

test_that("an attempt whose stats read errors still writes its runs.tsv row, then the error stops the round (M-4)", {
  fx <- qwen_fixture("edit f.R; report ok")
  withr::local_envvar(RELAY_FAKE_OCSTATS = file.path(withr::local_tempdir(), "no_such_reader.R"))
  expect_error(qwen_round(fx$id, "r1", "implement", "go"), "RELAY_FAKE_OCSTATS")
  rows <- runs(fx)
  expect_equal(nrow(rows), 1L); expect_equal(rows$outcome, "error"); expect_equal(rows$label, "r1")
  expect_true(is.na(rows$input))
})

test_that("parse_stats_row reads the nine columns, with ? as NA", {
  s <- parse_stats_row("ses_1\t3\t10\t5\t2\t7\tstop\t1\t4\r\n")
  expect_equal(s$session, "ses_1"); expect_equal(s$turns, 3); expect_equal(s$cache_read, 7)
  expect_equal(s$finish, "stop"); expect_equal(s$outside, 1); expect_equal(s$guard_blocks, 4); expect_true(s$ok)
  bad <- parse_stats_row("?\t?\t?\t?\t?\t?\tno_session\t?\t?\n")
  expect_false(bad$ok); expect_true(is.na(bad$guard_blocks)); expect_true(is.na(bad$session)); expect_equal(bad$finish, "no_session")
  expect_false(parse_stats_row("only\tthree\tcolumns")$ok)
  expect_false(parse_stats_row("")$ok)
  # a session id that is not a plain id (it would become a -s argument) is not ok, and is dropped (M-1)
  for (bad in c("-s", "ses x", "ses;y", "--model")) {
    b <- parse_stats_row(paste0(bad, "\t3\t10\t5\t2\t7\tstop\t1\t4"))
    expect_false(b$ok, info = bad); expect_true(is.na(b$session), info = bad)
  }
})

test_that("a failing stats reader is reported, not read as zero guard blocks", {
  fx <- qwen_fixture("edit f.R; report ok")
  withr::local_envvar(RELAY_FAKE_OCSTATS = test_path("../fakes/fake_sleep.R"))   # prints nothing: a broken reader
  r <- qwen_round(fx$id, "r1", "implement", "go")
  expect_false(r$stats$ok); expect_true(is.na(r$stats$guard_blocks))
  expect_true(any(grepl("oc_stats", readLines(fx$p$driver_log))))
})
