fake_script <- normalizePath(test_path("../fakes/fake_sleep.R"), winslash = "\\")
rscript_exe <- gsub("/", "\\", file.path(R.home("bin"), "Rscript.exe"), fixed = TRUE)

test_that("relay library comes first", expect_match(.libPaths()[1], "renv/library", fixed = TRUE))

# --- paths ---------------------------------------------------------------------------------------------------

test_that("work_root and state_root follow RELAY_WORK / RELAY_STATE, with the documented defaults", {
  expect_equal(work_root(), Sys.getenv("RELAY_WORK"))
  expect_equal(state_root(), Sys.getenv("RELAY_STATE"))
  withr::local_envvar(RELAY_WORK = NA, RELAY_STATE = NA)
  expect_equal(work_root(), file.path(Sys.getenv("LOCALAPPDATA"), "llm-relay-work", fsep = "\\"))
  expect_equal(state_root(), file.path(Sys.getenv("LOCALAPPDATA"), "llm-relay", fsep = "\\"))
})

test_that("relay_root is the repository root and requires RELAY_ROOT", {
  expect_true(file.exists(file.path(relay_root(), "relay.R")))
  withr::local_envvar(RELAY_ROOT = NA)
  expect_error(relay_root(), "RELAY_ROOT")
})

test_that("run_paths has exactly the shared names and sits under work_root", {
  p <- run_paths("r1")
  expect_named(p, c("run", "ws", "review", "packet", "rlib", "tmp", "chk", "spec", "plan", "logs", "briefings",
                    "answers", "brief", "state", "runs_tsv", "gate_tsv", "manifest", "summary", "driver_log"))
  expect_equal(p$run, file.path(work_root(), "r1", fsep = "\\"))
  expect_equal(p$ws, file.path(p$run, "ws", fsep = "\\"))
  expect_equal(p$brief, file.path(p$run, "brief.md", fsep = "\\"))
  expect_equal(p$state, file.path(p$run, "state.json", fsep = "\\"))
  expect_equal(p$manifest, file.path(p$run, "base_manifest.tsv", fsep = "\\"))
  expect_equal(p$summary, file.path(p$run, "SUMMARY.md", fsep = "\\"))
  expect_true(all(startsWith(unlist(p), work_root())))
})

test_that("run_paths refuses ids that could leave the work folder", {
  expect_error(run_paths("../x"), "run id")
  expect_error(run_paths(""), "run id")
  expect_error(run_paths(c("a", "b")), "run id")
})

# --- child_env -----------------------------------------------------------------------------------------------

test_that("child_env drops Claude, renv and opencode variables but keeps RELAY_*", {
  withr::local_envvar(CLAUDECODE = "1", CLAUDE_CODE_ENTRYPOINT = "cli", OPENCODE_CONFIG = "x",
                      OPENCODE_FOO = "y", RENV_PROJECT = "z", RELAY_KEEP_ME = "yes")
  e <- child_env()
  expect_false(any(c("CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT") %in% names(e)))
  expect_false(any(startsWith(names(e), "RENV_")))
  expect_false(any(startsWith(names(e), "OPENCODE_")))
  expect_equal(unname(e["RELAY_TEST"]), "1")
  expect_equal(unname(e["RELAY_KEEP_ME"]), "yes")
})

test_that("child_env drops the launching Claude Code session's variables and credential-like names", {
  withr::local_envvar(CLAUDE_CODE_MESSAGING_TOKEN = "t0k", CLAUDE_CODE_SESSION_ID = "s", CLAUDE_PID = "42",
                      MY_SECRET = "s3", db_password = "p", SOME_API_KEY = "k", OTHER_APIKEY = "k2",
                      CLAUDE_CODE_GIT_BASH_PATH = "C:\\elsewhere\\bash.exe", HARMLESS_VAR = "ok")
  e <- child_env()
  for (nm in c("CLAUDE_CODE_MESSAGING_TOKEN", "CLAUDE_CODE_SESSION_ID", "CLAUDE_PID", "MY_SECRET", "db_password",
               "SOME_API_KEY", "OTHER_APIKEY")) {
    expect_false(nm %in% names(e), info = nm)
  }
  expect_false(any(grepl("t0k|s3", e)))
  expect_equal(unname(e["HARMLESS_VAR"]), "ok")
  # the one CLAUDE_CODE_* the relay sets itself is its own value, not the inherited one
  expect_equal(unname(e["CLAUDE_CODE_GIT_BASH_PATH"]),
               file.path(Sys.getenv("LOCALAPPDATA"), "Programs", "Git", "bin", "bash.exe", fsep = "\\"))
  expect_equal(unname(child_env(extra = c(MY_SECRET = "explicit"))["MY_SECRET"]), "explicit")
})

test_that("child_env drops names ending in _PAT, whatever the case (T7.6)", {
  withr::local_envvar(GITHUB_PAT = "ghp_x", my_pat = "p", PATH_LIKE = "kept", COMPAT = "kept", PAT_PREFIX = "kept")
  e <- child_env()
  expect_false(any(c("GITHUB_PAT", "my_pat") %in% names(e)))
  expect_equal(unname(e[c("PATH_LIKE", "COMPAT", "PAT_PREFIX")]), rep("kept", 3))
  expect_equal(unname(child_env(extra = c(GITHUB_PAT = "explicit"))["GITHUB_PAT"]), "explicit")
})

test_that("child_env passes on no GIT_ variable from the launching shell, only the relay's own (dry-run fix 3, A)", {
  somewhere <- withr::local_tempdir()
  # Windows names are case-insensitive: the lower-case spelling is checked on its own, before GIT_DIR exists
  withr::with_envvar(c(git_dir = somewhere), {
    expect_true("git_dir" %in% names(Sys.getenv()))                               # the spelling really is lower case
    expect_false("GIT_DIR" %in% toupper(names(child_env())))
  })
  withr::local_envvar(GIT_CONFIG_COUNT = "1", GIT_CONFIG_KEY_0 = "probe.key", GIT_CONFIG_VALUE_0 = "x",
                      GIT_CONFIG_PARAMETERS = "'a.b'='c'", GIT_DIR = somewhere)
  e <- child_env()
  for (nm in c("GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0", "GIT_CONFIG_PARAMETERS", "GIT_DIR")) {
    expect_false(nm %in% toupper(names(e)), info = nm)
  }
  expect_false(any(startsWith(toupper(names(e)), "GIT_")))
  iso <- child_env(extra = GIT_ISOLATED_ENV)
  expect_identical(iso[startsWith(toupper(names(iso)), "GIT_")], GIT_ISOLATED_ENV)   # the relay's own two, its values
})

test_that("a git config in GIT_CONFIG_* variables of the launching shell never reaches the relay's git calls (dry-run fix 3, A)", {
  repo <- make_git_repo(file.path(withr::local_tempdir(), "r"))
  withr::local_envvar(GIT_CONFIG_COUNT = "1", GIT_CONFIG_KEY_0 = "probe.key", GIT_CONFIG_VALUE_0 = "x")
  expect_identical(git_lines(repo$dir, c("config", "--get", "probe.key"), ok = 0:1), character())
  expect_identical(git_lines(repo$dir, c("config", "--get", "probe.key"), ok = 0:1, global = TRUE), character())
})

test_that("child_env passes on no XDG_CONFIG_HOME, in any letter case (dry-run fix 3, round 1, M2)", {
  somewhere <- withr::local_tempdir()
  withr::with_envvar(c(xdg_config_home = somewhere), {
    expect_true("xdg_config_home" %in% names(Sys.getenv()))                       # the spelling really is lower case
    expect_false("XDG_CONFIG_HOME" %in% toupper(names(child_env())))
  })
  withr::local_envvar(XDG_CONFIG_HOME = somewhere)
  expect_false("XDG_CONFIG_HOME" %in% toupper(names(child_env("r1"))))
})

test_that("child_env passes on no PWD or OLDPWD, in any letter case (dry-run fix 5, A)", {
  # opencode follows PWD over its real working directory (toy run 5): a child must take its folder from wd.
  somewhere <- withr::local_tempdir()
  withr::with_envvar(c(pwd = somewhere, oldpwd = somewhere), {
    expect_true(all(c("pwd", "oldpwd") %in% names(Sys.getenv())))                 # the spelling really is lower case
    e <- child_env()
    expect_false(any(toupper(names(e)) %in% c("PWD", "OLDPWD")))
  })
  withr::local_envvar(PWD = somewhere, OLDPWD = somewhere)
  for (e in list(child_env(), child_env("r1"))) {
    expect_false(any(toupper(names(e)) %in% c("PWD", "OLDPWD")))
  }
  expect_equal(unname(child_env(extra = c(PWD = "explicit"))["PWD"]), "explicit")   # `extra` is added after the drops
})

test_that("a child started through run_prog does not see the launching shell's PWD or OLDPWD (dry-run fix 5, A)", {
  somewhere <- withr::local_tempdir()
  withr::local_envvar(PWD = somewhere, OLDPWD = somewhere)
  r <- run_prog("rscript", c("-e", "cat(Sys.getenv('PWD', '<unset>'), Sys.getenv('OLDPWD', '<unset>'))"),
                wd = tempdir())
  expect_equal(r$stdout, "<unset> <unset>")
})

test_that("in the activated relay session child_env removes the library variables renv exports", {
  # R_LIBS_USER and RENV_* are set by renv's activation when tests run from ROOT.
  expect_true(any(startsWith(names(Sys.getenv()), "RENV_")))
  e <- child_env()
  expect_false(any(startsWith(names(e), "RENV_")))
  expect_false("R_LIBS_USER" %in% names(e))
})

test_that("child_env drops library variables that point into the relay root, keeps others", {
  other <- tempfile("otherlib")
  withr::local_envvar(R_LIBS = file.path(relay_root(), "renv", "library"),
                      R_LIBS_USER = toupper(gsub("\\\\", "/", file.path(relay_root(), "sandbox"))),
                      R_LIBS_SITE = other, R_PROFILE_USER = file.path(relay_root(), ".Rprofile"))
  e <- child_env()
  expect_false(any(c("R_LIBS", "R_LIBS_USER", "R_PROFILE_USER") %in% names(e)))
  expect_equal(unname(e["R_LIBS_SITE"]), other)
})

test_that("child_env names Git Bash for child claude processes", {
  expect_equal(unname(child_env()["CLAUDE_CODE_GIT_BASH_PATH"]),
               file.path(Sys.getenv("LOCALAPPDATA"), "Programs", "Git", "bin", "bash.exe", fsep = "\\"))
})

test_that("child_env redirects TEMP, TMP and R_LIBS for a run, and marks the run (RELAY_RUN_ID)", {
  p <- run_paths("r1"); e <- child_env("r1")
  expect_equal(unname(e[c("TEMP", "TMP", "R_LIBS")]), c(p$tmp, p$tmp, p$rlib))
  expect_equal(unname(e["RELAY_RUN_ID"]), "r1")
  expect_false("RELAY_RUN_ID" %in% names(child_env()))
})

test_that("child_env sets HOME to USERPROFILE, whatever HOME the R session has (X1)", {
  withr::local_envvar(HOME = file.path(withr::local_tempdir(), "r-session-home"))
  expect_equal(unname(child_env()["HOME"]), Sys.getenv("USERPROFILE"))
  expect_equal(sum(toupper(names(child_env())) == "HOME"), 1L)
  withr::local_envvar(USERPROFILE = NA)
  expect_error(child_env(), "USERPROFILE")
})

test_that("git started through run_prog reads the global config under USERPROFILE, not R's HOME (X1)", {
  profile <- withr::local_tempdir(); other <- withr::local_tempdir()
  write_lf(c("[relay]", "\tprobe = from-userprofile"), file.path(profile, ".gitconfig"))
  write_lf(c("[relay]", "\tprobe = from-r-home"), file.path(other, ".gitconfig"))
  withr::local_envvar(USERPROFILE = profile, HOME = other, GIT_CONFIG_GLOBAL = NA, XDG_CONFIG_HOME = NA)
  r <- run_prog("git", c("config", "--global", "--get", "relay.probe"), wd = profile)
  expect_equal(r$status, 0L)
  expect_equal(trimws(r$stdout), "from-userprofile")
})

test_that("child_env without a run leaves TEMP and TMP as they are", {
  expect_equal(unname(child_env()["TEMP"]), Sys.getenv("TEMP"))
})

test_that("child_env extra values are added last and override", {
  e <- child_env("r1", extra = c(OPENCODE_CONFIG = "cfg.json", TEMP = "elsewhere"))
  expect_equal(unname(e["OPENCODE_CONFIG"]), "cfg.json")
  expect_equal(unname(e["TEMP"]), "elsewhere")
  expect_equal(sum(toupper(names(e)) == "TEMP"), 1L)
})

# --- run_prog ------------------------------------------------------------------------------------------------

test_that("a child Rscript does not see the relay library", {
  r <- run_prog("rscript", c("-e", "cat(.libPaths(), sep = '\\n')"), wd = tempdir())
  expect_equal(r$status, 0L)
  expect_false(any(grepl("renv/library", r$stdout, fixed = TRUE)))
})

test_that("a child process gets RELAY_TEST but not CLAUDECODE", {
  withr::local_envvar(CLAUDECODE = "1")
  r <- run_prog("rscript", c("-e", "cat(Sys.getenv('RELAY_TEST'), nzchar(Sys.getenv('CLAUDECODE')))"),
                wd = tempdir())
  expect_equal(r$stdout, "1 FALSE")
})

test_that("run_prog passes args and reports status, stdout and stderr without erroring", {
  r <- run_prog("rscript", c("-e", "cat('out'); message('err'); quit(status = 3)"), wd = tempdir())
  expect_equal(r$status, 3L)
  expect_false(r$timed_out)
  expect_match(r$stdout, "out", fixed = TRUE)
  expect_match(r$stderr, "err", fixed = TRUE)
  expect_true(is.numeric(r$seconds))
})

test_that("run_prog runs in wd", {
  d <- normalizePath(tempfile("wd"), winslash = "/", mustWork = FALSE); dir.create(d)
  r <- run_prog("rscript", c("-e", "cat(getwd())"), wd = d)
  expect_equal(normalizePath(r$stdout, winslash = "/"), normalizePath(d, winslash = "/"))
})

test_that("run_prog gives the child the null device as stdin", {
  r <- run_prog("rscript", c("-e", "cat(length(readLines(file('stdin'))))"), wd = tempdir(), timeout = 20)
  expect_false(r$timed_out)
  expect_equal(r$stdout, "0")
})

test_that("run_prog reports a timeout instead of erroring", {
  # fake_script is absolute: the child runs in wd = tempdir(), where a relative test_path() would not resolve
  # (the child would exit at once, so timed_out would be FALSE and the test could never pass).
  r <- run_prog("rscript", c(fake_script, "5"), wd = tempdir(), timeout = 1)
  expect_true(r$timed_out); expect_lt(r$seconds, 4); expect_true(is.na(r$status))
})

test_that("run_prog can send streams to files", {
  d <- tempfile("redir"); dir.create(d)
  out <- file.path(d, "o.txt"); err <- file.path(d, "e.txt")
  r <- run_prog("rscript", c("-e", "cat('to-out'); message('to-err')"), wd = tempdir(), stdout = out, stderr = err)
  expect_equal(r$status, 0L)
  expect_equal(r$stdout, out); expect_equal(r$stderr, err)
  expect_equal(readLines(out, warn = FALSE), "to-out")
  expect_match(readLines(err, warn = FALSE), "to-err", fixed = TRUE)
})

# pids of running `Rscript fake_sleep.R <seconds>` processes (the grandchildren fake_spawn.R starts)
sleepers <- function(seconds) {
  found <- integer()
  for (pid in ps::ps_pids()) {
    cl <- tryCatch(paste(ps::ps_cmdline(ps::ps_handle(pid)), collapse = " "), error = function(e) "")
    if (grepl(paste0("fake_sleep\\.R\\s+", seconds, "\\s*$"), cl)) found <- c(found, pid)
  }
  found
}
kill_sleepers <- function(seconds) for (pid in sleepers(seconds)) try(ps::ps_kill(ps::ps_handle(pid)), silent = TRUE)

# PowerShell starts a detached `Rscript fake_sleep.R <seconds>` and exits at once: the shape of the relay's
# detached launch (Task 12).
spawn_detached <- function(seconds, cleanup_tree) {
  cmd <- sprintf("Start-Process -FilePath '%s' -ArgumentList '%s','%s' -WindowStyle Hidden",
                 rscript_exe, fake_script, seconds)
  run_prog("powershell", c("-NoProfile", "-Command", cmd), wd = tempdir(), cleanup_tree = cleanup_tree)
}

test_that("run_prog kills what the child left running by default (cleanup_tree = TRUE)", {
  expect_true(formals(run_prog)$cleanup_tree)
  withr::defer(kill_sleepers(61))
  expect_equal(spawn_detached(61, cleanup_tree = TRUE)$status, 0L)
  Sys.sleep(1.5)
  expect_length(sleepers(61), 0)
})

test_that("run_prog(cleanup_tree = FALSE) leaves the child's own children running (the detached launch)", {
  withr::defer(kill_sleepers(62))
  expect_equal(spawn_detached(62, cleanup_tree = FALSE)$status, 0L)
  Sys.sleep(1.5)
  expect_gte(length(sleepers(62)), 1)
})

test_that("run_prog refuses an env that is not a fully named character vector", {
  expect_error(run_prog("rscript", "--version", wd = tempdir(), env = NULL), "fully named")
  expect_error(run_prog("rscript", "--version", wd = tempdir(), env = c("current", PATH = "x")), "fully named")
  expect_error(run_prog("rscript", "--version", wd = tempdir(), env = c("a", "b")), "fully named")
})

test_that("run_prog refuses an unknown program name", {
  expect_error(run_prog("nosuchprog", "x", wd = tempdir()), "Unknown program")
})

# --- relay_programs ------------------------------------------------------------------------------------------

test_that("relay_programs names the eleven programs", {
  expect_setequal(names(relay_programs()),
                  c("opencode", "claude", "git", "rscript", "node", "bash", "powershell", "toast", "ocstats",
                    "dialog", "vouch"))
})

test_that("the real vouch script is refused in test mode without a fake", {
  withr::local_envvar(RELAY_FAKE_VOUCH = NA)
  expect_error(relay_programs()$vouch, "RELAY_FAKE_VOUCH")
  # run_prog is only tried once the refusal is confirmed, so a broken refusal cannot start the real program
  refused <- tryCatch({ relay_program("vouch"); FALSE },
                      error = function(e) grepl("RELAY_FAKE_VOUCH", conditionMessage(e), fixed = TRUE))
  expect_true(refused)
  if (refused) expect_error(run_prog("vouch", "x", wd = tempdir(), timeout = 5), "RELAY_FAKE_VOUCH")
})

test_that("test mode refuses real opencode, claude, toast and ocstats", {
  for (nm in c("opencode", "claude", "toast", "ocstats")) {
    var <- paste0("RELAY_FAKE_", toupper(nm))
    withr::local_envvar(stats::setNames(list(NA), var))
    expect_error(relay_programs()[[nm]], var, info = nm)
    # run_prog is only tried once the refusal is confirmed, so a broken refusal cannot start the real program
    refused <- tryCatch({ relay_program(nm); FALSE }, error = function(e) grepl(var, conditionMessage(e), fixed = TRUE))
    expect_true(refused, info = nm)
    if (refused) expect_error(run_prog(nm, "x", wd = tempdir(), timeout = 5), var, info = nm)
  }
})

test_that("a RELAY_FAKE_* variable outside test mode is an error naming the variable", {
  withr::local_envvar(RELAY_TEST = NA, TESTTHAT = NA, RELAY_FAKE_NODE = fake_script)
  expect_error(relay_program("node"), "RELAY_FAKE_NODE")
  expect_error(relay_program("rscript"), "RELAY_FAKE_NODE")   # any stray fake, whichever program is asked for
  withr::local_envvar(TESTTHAT = "true")
  expect_equal(relay_program("node"), c(rscript_exe, fake_script))
})

test_that("the stray-fake error names every RELAY_FAKE_* set outside test mode (T7.6)", {
  withr::local_envvar(RELAY_TEST = NA, TESTTHAT = NA, RELAY_FAKE_NODE = fake_script, RELAY_FAKE_GIT = fake_script,
                      RELAY_FAKE_OPENCODE = fake_script)
  msg <- tryCatch(relay_program("rscript"), error = function(e) conditionMessage(e))
  for (v in c("RELAY_FAKE_NODE", "RELAY_FAKE_GIT", "RELAY_FAKE_OPENCODE")) expect_match(msg, v, fixed = TRUE)
})

test_that("either RELAY_TEST=1 or TESTTHAT=true triggers the refusal", {
  withr::local_envvar(RELAY_FAKE_CLAUDE = NA)
  withr::local_envvar(RELAY_TEST = NA, TESTTHAT = "true")
  expect_error(relay_programs()$claude, "RELAY_FAKE_CLAUDE")
  withr::local_envvar(RELAY_TEST = "1", TESTTHAT = NA)
  expect_error(relay_programs()$claude, "RELAY_FAKE_CLAUDE")
})

test_that("outside test mode the real programs resolve (nothing is started)", {
  withr::local_envvar(c(list(RELAY_TEST = NA, TESTTHAT = NA),
                        stats::setNames(rep(list(NA), length(PROGRAM_NAMES)), paste0("RELAY_FAKE_", toupper(PROGRAM_NAMES)))))
  claude <- relay_programs()$claude
  expect_equal(basename(claude), "claude.exe")
  toast <- relay_programs()$toast
  expect_equal(toast[2:3], c("-NoProfile", "-File"))
  expect_match(toast[4], "onboard-tools[/\\\\]toast.ps1$")
  expect_equal(relay_programs()$rscript, rscript_exe)
  expect_equal(basename(relay_programs()$bash), "bash.exe")
})

test_that("opencode_path finds opencode 2 (WinGet Anomaly.OpenCode) and never the old SST.opencode", {
  lad <- withr::local_tempdir()
  withr::local_envvar(LOCALAPPDATA = lad)
  pkgs <- file.path(lad, "Microsoft", "WinGet", "Packages")
  exe <- function(folder) {
    dir.create(file.path(pkgs, folder), recursive = TRUE)
    f <- file.path(pkgs, folder, "opencode.exe"); writeLines("x", f); f
  }
  exe("SST.opencode_Microsoft.Winget.Source_8wekyb3d8bbwe")
  expect_error(opencode_path(), "opencode.exe not found")                       # opencode 1 alone is not enough
  new <- exe("Anomaly.OpenCode_Microsoft.Winget.Source_8wekyb3d8bbwe")
  Sys.setFileTime(new, as.POSIXct("2020-01-01", tz = "UTC"))                   # the stale SST one is newer: still not taken
  expect_equal(normalizePath(opencode_path()), normalizePath(new))
})

test_that("the relay's opencode config makes Qwen's shell Git Bash (opencode 2 defaults to PowerShell 5.1)", {
  cfg <- jsonlite::fromJSON(file.path(relay_root(), "relay", "config", "oc_relay.json"), simplifyVector = FALSE)
  expect_equal(cfg$shell, "{env:LOCALAPPDATA}\\Programs\\Git\\bin\\bash.exe")
  expect_equal(sub("{env:LOCALAPPDATA}", Sys.getenv("LOCALAPPDATA"), cfg$shell, fixed = TRUE), git_bash_path())
  expect_equal(cfg$permission$external_directory, "deny")
})

test_that("a fake set after relay_programs was sourced is used, through Rscript", {
  withr::local_envvar(RELAY_FAKE_CLAUDE = fake_script)
  expect_equal(relay_programs()$claude, c(rscript_exe, fake_script))
  r <- run_prog("claude", "0", wd = tempdir())
  expect_equal(r$status, 0L); expect_false(r$timed_out)
})

test_that("a fake whose script does not exist is an error naming the variable", {
  withr::local_envvar(RELAY_FAKE_CLAUDE = file.path(tempdir(), "no-such-fake.R"))
  expect_error(relay_programs()$claude, "RELAY_FAKE_CLAUDE")
})

test_that("a fake can replace a program that is not refused in test mode", {
  withr::local_envvar(RELAY_FAKE_NODE = fake_script)
  expect_equal(relay_programs()$node, c(rscript_exe, fake_script))
})
