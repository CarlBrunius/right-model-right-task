# =============================================================================
# src/tests/test_policy_hook.R — .githooks/pre-commit, the D9 enforcement gate.
#
# D9 has the three policy files ship EMPTY: "a shape or a rule copied from
# another study looks configured and protects nothing, which is worse than an
# empty file that warns." Until now that lived in prose only, and nothing
# mechanically stopped a configured policy file reaching a commit — which is
# exactly the kind of hard constraint CLAUDE.md says belongs in a hook rather
# than a document. This is that hook, and these are its tests.
#
# WHAT THE HOOK IS NOT: a gate on the operator. A downstream project MUST fill
# doc/identifiers.tsv — the tutorial's step 2 has the reader do it, and the
# self-diagnosing tripwire added in cd11041 only fires because the file starts
# empty. So the hook protects what THIS REPOSITORY SHIPS and nothing else, and it
# is opt-in per clone via core.hooksPath. A clone that never sets that runs no
# hook at all, which is the correct default for everyone downstream.
# =============================================================================

PROJ <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
HOOK <- file.path(PROJ, ".githooks", "pre-commit")

POLICY <- c("doc/identifiers.tsv", "doc/allowlist.tsv",
            "doc/sensitivity_overrides.tsv")

expect(file.exists(HOOK), ".githooks/pre-commit exists")

# A CRLF hook is inert for the same reason a CRLF move.sh is: bash takes the
# trailing 0x0D as part of every token. .gitattributes pins the whole tree with
# `* text=auto eol=lf`, so this asserts the pin actually reached an extensionless
# file rather than trusting that it did.
if (file.exists(HOOK)) {
  expect_equal(sum(readBin(HOOK, "raw", file.info(HOOK)$size) == as.raw(13L)), 0L,
               "the hook is LF-only -- a CRLF hook is inert under bash")
}

BASH <- find_bash(4L)
# The two reasons to skip are DIFFERENT and must say which. bash_skip_note()
# only knows how to explain a bash problem, so calling it for an absent hook
# printed "bash found but none is version 4+" while bash 5 was on the machine --
# a skip note that lied about its own cause, which is the exact failure the
# helper's own comment warns about.
if (!file.exists(HOOK)) {
  cat("\n  !! SKIPPED — the hook is ABSENT, so nothing below ran. Those\n",
      "     assertions are absent, not passing; the failure above is the real\n",
      "     signal. bash was NOT the reason.\n", sep = "")
} else if (is.null(BASH)) {
  bash_skip_note(".githooks/pre-commit")
} else {

# run_hook(paths...) -- the hook takes explicit paths for exactly this reason.
# With no arguments it judges the git INDEX, which would need a real repository
# with staged content to test; with arguments it judges the files named. That
# keeps the rule under test without a git fixture, and the argument form is what
# the operator uses to check a file before staging it.
# The hook takes REPO-RELATIVE paths, in argument mode exactly as in index mode,
# so the fixture is a directory with a doc/ in it and the hook runs with the
# working directory set there. That is what lets one matching rule serve both
# modes; an earlier basename rule existed only to make this test easy and was
# wrong for scenario/iris/reference/identifiers.tsv.
FAKE <- file.path(tempdir(), "policy_hook_root")
unlink(FAKE, recursive = TRUE)
dir.create(file.path(FAKE, "doc"), recursive = TRUE, showWarnings = FALSE)
.owd <- getwd()
on.exit(setwd(.owd), add = TRUE)

run_hook <- function(..., root = FAKE) {
  setwd(root); on.exit(setwd(.owd), add = TRUE)
  o <- suppressWarnings(system2(BASH, c(shQuote(HOOK), shQuote(c(...))),
                                stdout = TRUE, stderr = TRUE))
  list(status = { s <- attr(o, "status"); if (is.null(s)) 0L else as.integer(s) },
       out = paste(o, collapse = "\n"))
}

wr <- function(p, s) writeBin(charToRaw(s), file.path(FAKE, p))  # exact bytes

## --- 1. the files as this repository ships them are ACCEPTED -----------------
# Run against the REAL project root: all three ship with a header row, so a naive
# "must be zero bytes" rule would refuse the shipped tree and the hook would be
# switched off the day it landed.
r <- run_hook(POLICY[1], POLICY[2], POLICY[3], root = PROJ)
expect_equal(r$status, 0L,
             paste0("the three shipped policy files pass -- header row and comments ",
                    "are what EMPTY means here. Got: ", r$out))

## --- 1b. the tutorial's ANSWER KEY is never judged --------------------------
# scenario/iris/reference/identifiers.tsv is tracked and legitimately full of
# rows. It is the file an operator copies into doc/ to run the scenario, so a
# rule keyed on the NAME rather than the PATH refuses the commit that ships it.
# This assertion is the reason the hook matches exactly, and it fails against a
# basename rule.
r <- run_hook("scenario/iris/reference/identifiers.tsv", root = PROJ)
expect_equal(r$status, 0L,
             paste0("the scenario's reference identifiers.tsv is NOT a policy path ",
                    "and is not judged. Got: ", r$out))

## --- 2. a CONFIGURED policy file is refused ----------------------------------
# The scenario's reference file is the realistic input: it is what an operator
# copies into doc/, and a copy of it was found staged in a clone with push access
# on 2026-09-07, which is why this hook exists.
file.copy(file.path(PROJ, "scenario/iris/reference/identifiers.tsv"),
          file.path(FAKE, "doc", "identifiers.tsv"), overwrite = TRUE)
r <- run_hook("doc/identifiers.tsv")
expect(r$status != 0L, "a configured doc/identifiers.tsv is REFUSED")
expect(grepl("HALT", r$out),
       "and the refusal says HALT -- no silent failure (invariant 4)")
expect(grepl("identifiers.tsv", r$out, fixed = TRUE),
       "and names the file it is refusing")
expect(grepl("D9", r$out, fixed = TRUE),
       "and cites D9, so the reader can find out WHY rather than just being blocked")

## --- 3. comments and blank lines are not configuration ----------------------
# The shipped files are mostly comment. A rule that counted lines, or bytes,
# would refuse a file whose only change was a clarifying comment.
wr("doc/allowlist.tsv", paste0("# a comment\n#\n\n   \n",
                              "pattern\trationale\treviewed_by\treviewed_on\n"))
r <- run_hook("doc/allowlist.tsv")
expect_equal(r$status, 0L,
             paste0("comments, blank lines and whitespace-only lines are not rows. Got: ",
                    r$out))

## --- 3b. ...and a POPULATED allowlist is refused ----------------------------
# T-33, 2026-09-10. Until now `doc/allowlist.tsv` appeared in this file only in
# the PASS direction, and `status == 0` is produced just as readily by "the hook
# does not judge this path at all" as by "comments are not rows". Deleting
# doc/allowlist.tsv from POLICY_PATHS in .githooks/pre-commit left this file at
# 12 passed, 0 failed -- so a configured allowlist could be committed into the
# shipped template with nothing objecting.
#
# This is the worse direction of the two, and postrun.R:128 says why: an
# identifier list that is wrong fails CLOSED, while an allowlist that is wrong
# lets something out.
wr("doc/allowlist.tsv", paste0("# a comment\n",
                              "pattern\trationale\treviewed_by\treviewed_on\n",
                              "(^|/)SYN_[^/]*$\tsynthetic export\tSomeone\t2026-09-10\n"))
r <- run_hook("doc/allowlist.tsv")
expect(r$status != 0L, "a configured doc/allowlist.tsv is REFUSED, not merely tolerated")
expect(grepl("HALT", r$out) && grepl("allowlist.tsv", r$out, fixed = TRUE),
       paste0("and says HALT and names the file, so the refusal is the hook's and not ",
              "some other failure. Got: ", r$out))

## --- 4. one data row is enough to refuse ------------------------------------
wr("doc/sensitivity_overrides.tsv",
   paste0("path\thash\trule\treviewed_by\treviewed_on\trationale\n",
          "results/x.txt\tsha256:0\tM2\tsomeone\t2026-01-01\tbecause\n"))
r <- run_hook("doc/sensitivity_overrides.tsv")
expect(r$status != 0L, "a single reviewed row is still configuration, and is refused")

## --- 5. the hook judges the THREE policy paths and nothing else -------------
# A pre-commit hook that objected to arbitrary files would be switched off within
# a day, and then it protects nothing -- the same failure mode as a borrowed shape.
wr("doc/notes.tsv", "a\tb\nrow\trow\nrow2\trow2\n")
r <- run_hook("doc/notes.tsv")
expect_equal(r$status, 0L,
             paste0("a file that is not one of the three policy paths is not judged. Got: ",
                    r$out))

## --- 6. a path that does not exist is not a refusal -------------------------
# git stages deletions too. A hook that halted on an absent path would refuse the
# commit that REMOVES a policy file, which is the one direction D9 wants.
unlink(file.path(FAKE, "doc", "identifiers.tsv"))
r <- run_hook("doc/identifiers.tsv")
expect_equal(r$status, 0L,
             paste0("an absent policy path is not a refusal -- a deletion must commit. Got: ",
                    r$out))

unlink(FAKE, recursive = TRUE)
}
