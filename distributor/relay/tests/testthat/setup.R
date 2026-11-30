# Test setup: test mode, scratch WORK/STATE folders, the fake programs, and the relay's own code.
# Environment changes are undone when the test run ends (withr deferred to the teardown environment).

root <- normalizePath(file.path(getwd(), "..", "..", ".."), winslash = "\\")
scratch <- tempfile("relay-test-")
dir.create(scratch)
withr::defer(unlink(scratch, recursive = TRUE), envir = teardown_env())

# The outside-world targets (Task 5) default to empty scratch folders, so that no test reaches Carl's real ~/.claude,
# ~/.config/opencode, guard/, %TEMP%\opencode, ~/.gitconfig, R or shell startup files or Git's system config by
# forgetting an override. A test may still point them elsewhere.
for (d in c("claude", "oc", "guard", "home", "git")) dir.create(file.path(scratch, "outside", d), recursive = TRUE)

withr::local_envvar(
  RELAY_ROOT = root,
  RELAY_TEST = "1",
  RELAY_WORK = file.path(scratch, "work", fsep = "\\"),
  RELAY_STATE = file.path(scratch, "state", fsep = "\\"),
  RELAY_CLAUDE_DIR = file.path(scratch, "outside", "claude", fsep = "\\"),
  RELAY_OC_DIR = file.path(scratch, "outside", "oc", fsep = "\\"),
  RELAY_GUARD_DIR = file.path(scratch, "outside", "guard", fsep = "\\"),
  RELAY_OC_TEMP = file.path(scratch, "outside", "oc_temp", fsep = "\\"),
  # the user's profile folder (git config, R and shell startup files) and Git's install folder (its system config)
  RELAY_HOME_DIR = file.path(scratch, "outside", "home", fsep = "\\"),
  RELAY_GIT_DIR = file.path(scratch, "outside", "git", fsep = "\\"),
  .local_envir = teardown_env()
)

# A fake program replaces the real one: RELAY_FAKE_<NAME> names an R script in relay/tests/fakes/ that
# relay_programs() runs through Rscript. Only the programs that must never run for real in a test (REFUSED_IN_TEST)
# get a global fake, and only once the fake exists (later tasks add them). Tests that fake node, git, bash or
# powershell scope RELAY_FAKE_<NAME> themselves with withr.
for (nm in c("opencode", "claude", "toast", "ocstats", "dialog", "vouch")) {
  fake <- file.path(root, "relay", "tests", "fakes", paste0("fake_", nm, ".R"))
  if (file.exists(fake)) {
    do.call(withr::local_envvar,
            c(stats::setNames(list(fake), paste0("RELAY_FAKE_", toupper(nm))),
              list(.local_envir = teardown_env())))
  }
}

for (f in sort(list.files(file.path(root, "relay", "R"), pattern = "\\.R$", full.names = TRUE))) {
  sys.source(f, envir = globalenv())
}
