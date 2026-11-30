# =============================================================================
# src/tests/helpers.R — base-R assertion helpers + fake-tree fixture builder.
# No external packages (the whole toolchain must run under Rscript on Bianca).
# Sourced once by src/tests/run_tests.R, before any test_*.R file.
# =============================================================================

# Tally lives in an environment so it survives being mutated from a test file
# that was sourced into its own evaluation env.
.TEST_STATE <- new.env(parent = emptyenv())
.TEST_STATE$pass <- 0L
.TEST_STATE$fail <- 0L
.TEST_STATE$msgs <- character(0)

expect <- function(cond, msg) {
  ok <- isTRUE(cond)
  if (ok) {
    .TEST_STATE$pass <- .TEST_STATE$pass + 1L
  } else {
    .TEST_STATE$fail <- .TEST_STATE$fail + 1L
    .TEST_STATE$msgs <- c(.TEST_STATE$msgs, paste0("FAIL: ", msg))
    cat("  x ", msg, "\n", sep = "")
  }
  invisible(ok)
}

expect_equal <- function(a, b, msg) {
  expect(isTRUE(all.equal(a, b)),
         sprintf("%s (got <%s>, want <%s>)", msg, toString(a), toString(b)))
}

expect_error <- function(expr, msg) {
  # expr is a promise: force() evaluates it inside try(), so the error is caught here.
  r <- try(force(expr), silent = TRUE)
  if (!inherits(r, "try-error")) return(expect(FALSE, paste0(msg, " (expected an error)")))
  m <- conditionMessage(attr(r, "condition"))
  # AN ERROR IS NOT EVIDENCE UNLESS IT CAME FROM THE CODE UNDER TEST. All 58
  # expect_error() sites in this suite name a refusal they expect -- "a mode
  # outside {text,binary}", "duplicate paths in the manifest" -- but the original
  # implementation asserted only that SOMETHING threw. A typo in the test's own
  # setup line throws too, and passed, labelled with the refusal it never
  # reached. That is the over-determined refusal (T-33, 2026-09-10) at the R
  # level: the observable is right, the cause is not.
  #
  # The four shapes below are R saying the TEST is broken, never the tool. They
  # are matched rather than a per-site expected message, because adding 58
  # message patterns would couple the suite to wording it reworders often -- and
  # a wrong-but-plausible pattern would be a new way to pass for the wrong reason.
  # This catches the class that is unambiguous and leaves the rest to the site.
  if (grepl(paste0("object '[^']*' not found",
                   "|could not find function",
                   "|unused argument",
                   "|argument \"[^\"]*\" is missing, with no default"), m))
    return(expect(FALSE, paste0(
      msg, " -- an error WAS raised, but it is a defect in this test rather than a ",
      "refusal by the code under test: ", m)))
  expect(TRUE, msg)
}

# Like expect_error, but the message must match `pattern`: an error alone is not
# evidence it came from the refusal under test (T-33, 2026-09-10; the postrun
# half-built-bundle check needed exactly this, 2026-11-28 review).
expect_halt <- function(expr, pattern, msg) {
  r <- try(force(capture.output(suppressWarnings(expr))), silent = TRUE)
  if (!inherits(r, "try-error")) return(expect(FALSE, paste0(msg, " (no error raised)")))
  m <- conditionMessage(attr(r, "condition"))
  expect(grepl(pattern, m), sprintf("%s (halted, but on: %s)", msg, gsub("\n", " ", m)))
}

# A syntactically valid hash that is not any real file's. Fixtures used to write
# strrep("a", 32) inline; the tagged sha256 form is long enough that spelling it
# out at each site invites a typo that reads as a test failure.
fake_hash <- function(ch = "a") paste0("sha256:", strrep(ch, 64L))

# --- finding a usable bash ------------------------------------------------------
# One discovery for the whole suite. macOS ships /bin/bash 3.2.57 (the last GPLv2
# release) and always will, so a Mac may have TWO bashes -- and Sys.which() returns
# whichever PATH gives, which for an R started outside a login shell is usually the
# old one. move.sh needs bash 4 for associative arrays, so probe every known
# location and keep the HIGHEST version, not the first hit.
# Windows has the same trap: Sys.which() searches System32 before PATH, so with
# WSL installed it returns C:\Windows\System32\bash.exe (no usable version) even
# when Git Bash is first on PATH. Git for Windows installed for one user lives
# under %LOCALAPPDATA%\Programs\Git, not Program Files; without that entry the
# bash sections of this suite skip on such a machine (~325 assertions).
bash_candidates <- function() {
  local_app <- Sys.getenv("LOCALAPPDATA")
  user_git <- if (nzchar(local_app)) {
    file.path(local_app, "Programs", "Git", c("bin", "usr/bin"), "bash.exe")
  } else character()
  unique(Filter(function(p) nzchar(p) && file.exists(p),
                c(unname(Sys.which("bash")),
                  "/opt/homebrew/bin/bash",              # Homebrew, Apple silicon
                  "/usr/local/bin/bash",                 # Homebrew, Intel; many Linux builds
                  "/bin/bash", "/usr/bin/bash",
                  "C:/Program Files/Git/bin/bash.exe",
                  "C:/Program Files/Git/usr/bin/bash.exe",
                  user_git)))                            # Git for Windows, per-user install
}

bash_major <- function(path) {
  f <- tempfile(fileext = ".sh"); on.exit(unlink(f), add = TRUE)
  writeBin(charToRaw("echo ${BASH_VERSINFO[0]}\n"), f)   # LF bytes, never writeLines
  o <- suppressWarnings(system2(path, shQuote(f), stdout = TRUE, stderr = TRUE))
  suppressWarnings(as.integer(trimws(paste(o, collapse = ""))))
}

# The newest bash at or above min_major, or NULL. config.sh parses under 3.2;
# move.sh does not.
find_bash <- function(min_major = 4L) {
  cand <- bash_candidates()
  if (!length(cand)) return(NULL)
  mj <- vapply(cand, bash_major, integer(1), USE.NAMES = FALSE)
  ok <- which(!is.na(mj) & mj >= min_major)
  if (!length(ok)) return(NULL)
  unname(cand[ok[which.max(mj[ok])]])
}

# A skip must SAY it skipped, and say WHY -- a silent skip once kept a whole file
# green for weeks. This distinguishes "no bash" from "only the bash macOS ships".
bash_skip_note <- function(what, min_major = 4L) {
  have <- bash_candidates()
  cat("\n  !! SKIPPED \u2014 ", what, " was NOT tested. Every assertion below is\n",
      "     absent, not passing.\n", sep = "")
  if (!length(have)) {
    cat("     No bash on this host. Install Git for Windows, or run this suite\n",
        "     on the Linux host.\n", sep = "")
  } else {
    cat("     bash found (", paste(have, collapse = ", "), ") but none is version ",
        min_major, "+.\n     macOS ships 3.2 and always will: `brew install bash`.\n", sep = "")
  }
}

# make_fake_tree("<tmp>/x", list("analysis/a.R" = "code", "results/p.png" = as.raw(c(1,13,2))))
#
# Character values are written as EXACT bytes via writeBin(charToRaw(.)), never via
# writeLines(): on Windows a text connection translates "\n" -> CRLF, which would silently
# change fixture bytes and make the CRLF/LF tests (I7) test the wrong thing. Use a raw
# vector for binary fixtures; embed "\r\n" explicitly when a CRLF fixture is wanted.
# The fixture's sensitive tree, named once. It tracks sensitive_dir's built-in
# default in src/config.R, so a fixture is Bianca-like without needing a
# sync.conf. Named rather than repeated because that default CHANGED on
# 2026-09-04 (results_sensitive -> data_raw) and the literal had been written out
# in five test files, every one of which silently stopped demoting its host.
FIXTURE_SENS <- "data_raw"

# Revoke the host role -- the counterpart of the conferral in make_fake_tree(),
# so the two cannot drift apart again.
demote_to_consumer <- function(root = ".")
  unlink(file.path(root, FIXTURE_SENS), recursive = TRUE, force = TRUE)

make_fake_tree <- function(root, files = list()) {
  if (dir.exists(root)) unlink(root, recursive = TRUE, force = TRUE)
  dir.create(root, recursive = TRUE, showWarnings = FALSE)
  for (rel in names(files)) {
    p <- file.path(root, rel)
    dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
    v <- files[[rel]]
    if (is.raw(v)) writeBin(v, p) else writeBin(charToRaw(paste(as.character(v), collapse = "\n")), p)
  }
  # The four tracked dirs always exist, even when empty, so a fixture can exercise
  # "dir present but no files" independently of "dir absent".
  for (d in c("analysis", "src", "doc", "results")) {
    dir.create(file.path(root, d), recursive = TRUE, showWarnings = FALSE)
  }
  # sc_write() only runs on the host that owns the sensitive tree, so a fake tree is
  # Bianca-like by default. FIXTURE_SENS is outside TRACK_DIRS, so this is invisible
  # to every assertion; a test that needs a NON-author host calls
  # demote_to_consumer().
  dir.create(file.path(root, FIXTURE_SENS), recursive = TRUE, showWarnings = FALSE)
  writeBin(charToRaw("raw"), file.path(root, FIXTURE_SENS, "specimens.tsv"))
  normalizePath(root, winslash = "/", mustWork = TRUE)
}

# Source one test file in a fresh env, restoring the working directory afterwards
# (tests setwd() into a fake tree; a leaked cwd would break every later file) and
# converting an abort into one counted failure rather than killing the whole run.
run_file <- function(path) {
  owd <- getwd()
  on.exit(setwd(owd), add = TRUE)
  before <- .TEST_STATE$fail
  res <- try(source(path, local = new.env(parent = globalenv())), silent = TRUE)
  if (inherits(res, "try-error")) {
    .TEST_STATE$fail <- .TEST_STATE$fail + 1L
    m <- paste0("FAIL: ", basename(path), " aborted: ",
                conditionMessage(attr(res, "condition")))
    .TEST_STATE$msgs <- c(.TEST_STATE$msgs, m)
    cat("  x ", m, "\n", sep = "")
  }
  invisible(.TEST_STATE$fail - before)
}
