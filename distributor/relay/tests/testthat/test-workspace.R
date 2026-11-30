# Task 4: the workspace clone Qwen works in, the review snapshot repo the reviewer reads, the .relay/ files,
# new-file detection and diffs. What lands in the review repo and in a diff is what leaves the machine.
# Every test builds its own throwaway source repo and run (nothing outside temp folders and the test WORK/STATE).

wfile <- function(id, rel, text) {   # write a file into the run's workspace (UTF-8, LF)
  target <- file.path(run_paths(id)$ws, rel)
  dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)
  write_lf(text, target)
  invisible(target)
}

review_files <- function(id) git(run_paths(id)$review, "ls-files")

# --- make_workspace -------------------------------------------------------------------------------------------

test_that("the workspace is a detached clone at base with no remote", {
  repo <- workspace_source()
  write_lf("later", file.path(repo$dir, "later.txt"))   # the source moves on after base
  git(repo$dir, "add", "later.txt"); git(repo$dir, "commit", "-q", "-m", "later")
  id <- toy_run(repo); make_workspace(id); p <- run_paths(id)

  expect_equal(git(p$ws, "rev-parse", "HEAD"), repo$base)
  expect_false(file.exists(file.path(p$ws, "later.txt")))              # base, not the source's tip
  expect_equal(git(p$ws, "rev-parse", "--abbrev-ref", "HEAD"), "HEAD") # detached
  expect_equal(git(p$ws, "remote"), character())
  expect_true(file.exists(file.path(p$ws, "R", "f.R")))                # checked out
  expect_equal(git(p$ws, "status", "--porcelain"), character())
  expect_equal(git(p$ws, "config", "core.autocrlf"), "false")
  expect_true("/.relay/" %in% read_text_lines(file.path(p$ws, ".git", "info", "exclude")))   # anchored (M3)
})

test_that("a base given as a name is pinned to the commit it named", {
  repo <- workspace_source()
  id <- toy_run(repo, set = list(base = "HEAD")); make_workspace(id)
  expect_equal(git(run_paths(id)$ws, "rev-parse", "HEAD"), repo$base)
  expect_equal(base_sha(id), repo$base)
})

test_that("the source repo is untouched", {
  repo <- workspace_source()
  id <- toy_run(repo)
  before <- dir_md5(repo$dir)
  make_workspace(id); refresh_relay_files(id)
  wfile(id, "R/new.R", "new"); snapshot(id, "round 0"); new_files(id); diff_text(id, "base")
  expect_identical(dir_md5(repo$dir), before)
})

test_that("workspace handles a source path with spaces", {
  repo <- make_git_repo(file.path(withr::local_tempdir(), "a b c", "src dir"),
                        files = list("README.md" = "toy", "R/f.R" = "f <- 1"))
  expect_true(grepl(" ", repo$dir, fixed = TRUE))
  id <- toy_run(repo); make_workspace(id)
  expect_true(dir.exists(run_paths(id)$ws))
  expect_equal(git(run_paths(id)$ws, "rev-parse", "HEAD"), repo$base)
  expect_setequal(review_files(id), c("README.md", "R/f.R"))
})

test_that("a workspace that already holds files is refused", {
  repo <- workspace_source(); id <- toy_run(repo)
  wfile(id, "stale.txt", "left over")
  expect_error(make_workspace(id), "clone")
})

test_that("the review repo starts with one commit 'base' holding the base tree", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  expect_equal(git(p$review, "log", "--format=%s"), "base")
  expect_setequal(review_files(id), c("README.md", "R/f.R", ".gitignore"))
  expect_equal(git(p$review, "config", "core.autocrlf"), "false")
  expect_equal(git(p$review, "remote"), character())
  excl <- read_text_lines(file.path(p$review, ".git", "info", "exclude"))
  expect_true(all(c(".review/", ".venv/", "__pycache__/", ".pytest_cache/", ".Rproj.user/", ".relay/") %in% excl))
})

# --- .relay files ------------------------------------------------------------------------------------------------

test_that("refresh_relay_files copies the brief, the newest spec and the newest plan", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  write_lf("spec nine", file.path(p$spec, "spec-v9.md"))
  write_lf("spec ten", file.path(p$spec, "spec-v10.md"))          # numerically newer than v9
  refresh_relay_files(id)
  rel <- file.path(p$ws, ".relay")
  expect_equal(read_text_lines(file.path(rel, "SPEC.md")), "spec ten")
  expect_identical(unname(tools::md5sum(file.path(rel, "BRIEF.md"))), unname(tools::md5sum(p$brief)))
  expect_false(file.exists(file.path(rel, "PLAN.md")))             # no plan yet

  write_lf("plan one", file.path(p$plan, "PLAN-v1.md"))
  write_lf("plan two", file.path(p$plan, "PLAN-v2.md"))
  refresh_relay_files(id)
  expect_equal(read_text_lines(file.path(rel, "PLAN.md")), "plan two")
  expect_equal(git(p$ws, "status", "--porcelain"), character())    # .relay is not a change in the workspace
})

# --- sync_review / snapshot --------------------------------------------------------------------------------------

test_that("sync_review stages without committing", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  head0 <- git(p$review, "rev-parse", "HEAD")
  wfile(id, "R/new.R", "new"); unlink(file.path(p$ws, "README.md"))
  sync_review(id)
  expect_equal(git(p$review, "rev-parse", "HEAD"), head0)                       # nothing committed
  expect_setequal(git(p$review, "diff", "--cached", "--name-status"), c("A\tR/new.R", "D\tREADME.md"))
  expect_false(file.exists(file.path(p$review, "README.md")))                  # the tree follows the workspace
  expect_equal(git(p$review, "ls-files", "--others", "--modified"), character())   # nothing left unstaged
})

test_that("sync_review refuses to wipe a folder that is not the review repo", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  unlink(file.path(p$review, ".git"), recursive = TRUE, force = TRUE)
  write_lf("precious", file.path(p$review, "keep.txt"))
  expect_error(sync_review(id), "review repo")
  expect_true(file.exists(file.path(p$review, "keep.txt")))
})

test_that("snapshot commits one round and returns the commit and its parent", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  head0 <- git(p$review, "rev-parse", "HEAD")
  s0 <- snapshot(id, "round 0")                                          # no change: still one commit (--allow-empty)
  expect_equal(s0$parent, head0)
  expect_equal(s0$commit, git(p$review, "rev-parse", "HEAD"))
  expect_equal(git(p$review, "log", "--format=%s", "-1"), "round 0")
  wfile(id, "R/new.R", "new")
  s1 <- snapshot(id, "round 1")
  expect_equal(s1$parent, s0$commit)
  expect_equal(git(p$review, "rev-list", "--count", "HEAD"), "3")
})

test_that("snapshot keeps .relay, tool output and ignored files out of the review repo", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  refresh_relay_files(id)
  writeLines(character(), file.path(p$ws, ".git", "info", "exclude"))     # only sync_review's own filter is left
  wfile(id, "R/new.R", "new")
  wfile(id, ".Rhistory", "x"); wfile(id, "pkg.Rcheck/00check.log", "x"); wfile(id, "Rplots.pdf", "x")
  wfile(id, "src/a.o", "x"); wfile(id, "tests/testthat/_snaps/s.md", "x"); wfile(id, ".venv/lib/x.py", "x")
  wfile(id, "results/x.csv", "ignored by the project")                  # the project's .gitignore hides results/
  snapshot(id, "round 0")
  expect_setequal(review_files(id), c("README.md", "R/f.R", ".gitignore", "R/new.R"))
  expect_false(dir.exists(file.path(p$review, ".relay")))
  expect_equal(git(p$review, "status", "--porcelain"), character())
})

test_that("a file ignored by the project's .gitignore is neither in review nor in the diff", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  wfile(id, "results/x.csv", "SECRET-IGNORED-CONTENT"); wfile(id, "R/new.R", "kept")
  snapshot(id, "round 0")
  expect_false(any(grepl("^results/", review_files(id))))
  d <- diff_text(id, "base")
  expect_false(any(grepl("results|SECRET-IGNORED-CONTENT", d)))
  expect_true(any(grepl("R/new.R", d, fixed = TRUE)))
})

# Ruling C1: a path not tracked at base stays out of review\ and the diff when the current rules OR the rules at
# base ignore it; being in the index (force-added, committed) does not exempt it.
test_that("a file the project ignores stays out even when Qwen force-adds and commits it", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "results/y.csv", "FORCED-CONTENT"); wfile(id, "R/new.R", "kept")
  git(p$ws, "add", "-f", "results/y.csv")
  snapshot(id, "round 0")
  expect_false("results/y.csv" %in% review_files(id))
  d <- diff_text(id, "base")
  expect_false(any(grepl("results/y.csv|FORCED-CONTENT", d)))
  expect_true(any(grepl("^diff --git a/R/new.R", d)))
  nf <- new_files(id)
  expect_true(nf$ignored[nf$path == "results/y.csv"])
  git(p$ws, "commit", "-q", "-m", "commit it")                                 # committed: still ignored
  snapshot(id, "round 1")
  expect_false("results/y.csv" %in% review_files(id))
  expect_true(new_files(id)$ignored[new_files(id)$path == "results/y.csv"])
})

test_that("a file ignored only by a rule Qwen added stays out even when force-added", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, ".gitignore", c("results/", "scratchout/"))                       # the current rules only
  wfile(id, "scratchout/z.csv", "NEW-RULE-CONTENT")
  git(p$ws, "add", "-f", "scratchout/z.csv")
  snapshot(id, "round 0")
  expect_false("scratchout/z.csv" %in% review_files(id))
  expect_true(".gitignore" %in% review_files(id))                             # the edited rule file is reviewed
  expect_false(any(grepl("NEW-RULE-CONTENT", diff_text(id, "base"))))
  nf <- new_files(id)
  expect_true(nf$ignored[nf$path == "scratchout/z.csv"])
})

test_that("a file stays out after Qwen removes its rule from .gitignore (rules at base)", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, ".gitignore", "# nothing ignored now")
  wfile(id, "results/x.csv", "UNIGNORED-CONTENT")
  expect_true(any(grepl("results/x.csv", git(p$ws, "status", "--porcelain", "--untracked-files=all"), fixed = TRUE)))
  snapshot(id, "round 0")
  expect_false("results/x.csv" %in% review_files(id))
  expect_false(any(grepl("UNIGNORED-CONTENT", diff_text(id, "base"))))
  nf <- new_files(id)
  expect_true(nf$ignored[nf$path == "results/x.csv"])
})

test_that("a path ignored only by the source's .git/info/exclude stays out", {
  repo <- workspace_source()
  write_lf("private/", file.path(repo$dir, ".git", "info", "exclude"))
  id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "private/p.txt", "EXCLUDE-ONLY-CONTENT")
  expect_true("private/" %in% read_text_lines(file.path(p$ws, ".git", "info", "exclude")))   # copied into ws
  expect_equal(git(p$ws, "status", "--porcelain", "--untracked-files=all"), character())    # git in ws agrees
  snapshot(id, "round 0")
  expect_false("private/p.txt" %in% review_files(id))
  nf <- new_files(id)
  expect_true(nf$ignored[nf$path == "private/p.txt"])
  writeLines(character(), file.path(p$ws, ".git", "info", "exclude"))       # Qwen empties ws's exclude
  snapshot(id, "round 1")
  expect_false("private/p.txt" %in% review_files(id))
  expect_false(any(grepl("EXCLUDE-ONLY-CONTENT", diff_text(id, "base"))))
  nf <- new_files(id)
  expect_true(nf$ignored[nf$path == "private/p.txt"])
})

test_that("the round's own .relay/PROMPT.md is not a new file; anything else Qwen writes under .relay/ is", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); refresh_relay_files(id)
  wfile(id, ".relay/PROMPT.md", "the prompt of the round")
  wfile(id, ".relay/OTHER.md", "written by Qwen")
  nf <- new_files(id)
  expect_false(".relay/PROMPT.md" %in% nf$path)
  expect_true(".relay/OTHER.md" %in% nf$path)
  expect_false(any(c(".relay/BRIEF.md", ".relay/SPEC.md", ".relay/PLAN.md") %in% nf$path))
})

test_that("a path ignored only by the source's core.excludesFile stays out (N2)", {
  repo <- workspace_source()
  xf <- file.path(withr::local_tempdir(), "src-excludes"); write_lf("*.priv", xf)
  git(repo$dir, "config", "core.excludesFile", gsub("\\\\", "/", xf))
  write_lf("!keep.priv", file.path(repo$dir, ".git", "info", "exclude"))           # info/exclude outranks it
  expect_equal(git(repo$dir, "check-ignore", "--no-index", "privdir/p.priv", "privdir/keep.priv"), "privdir/p.priv")
  id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "privdir/p.priv", "EXCLUDESFILE-CONTENT"); wfile(id, "privdir/keep.priv", "kept by info/exclude")
  excl <- read_text_lines(file.path(p$ws, ".git", "info", "exclude"))
  expect_true(match("*.priv", excl) < match("!keep.priv", excl))                 # git's precedence kept
  snapshot(id, "round 0")
  expect_false("privdir/p.priv" %in% review_files(id))
  expect_true("privdir/keep.priv" %in% review_files(id))                         # as in the source
  nf <- new_files(id)
  expect_true(nf$ignored[nf$path == "privdir/p.priv"])
  writeLines(character(), file.path(p$ws, ".git", "info", "exclude"))           # Qwen empties ws's exclude
  snapshot(id, "round 1")
  expect_false("privdir/p.priv" %in% review_files(id))
  expect_false(any(grepl("EXCLUDESFILE-CONTENT", diff_text(id, "base"))))
  nf <- new_files(id)
  expect_true(nf$ignored[nf$path == "privdir/p.priv"])
})

test_that("a BOM at the start of the source's info/exclude does not hide its first rule (NB1)", {
  repo <- workspace_source()
  xf <- file.path(withr::local_tempdir(), "src-excludes"); write_lf("*.priv", xf)    # non-empty, goes first
  git(repo$dir, "config", "core.excludesFile", gsub("\\\\", "/", xf))
  writeBin(c(as.raw(c(0xEF, 0xBB, 0xBF)), charToRaw("privdir/\n")), file.path(repo$dir, ".git", "info", "exclude"))
  expect_equal(git(repo$dir, "check-ignore", "--no-index", "privdir/p.txt"), "privdir/p.txt")   # git skips the BOM
  id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "privdir/p.txt", "BOM-CONTENT")
  snapshot(id, "round 0")
  expect_false("privdir/p.txt" %in% review_files(id))
  nf <- new_files(id)
  expect_true(nf$ignored[nf$path == "privdir/p.txt"])
  writeLines(character(), file.path(p$ws, ".git", "info", "exclude"))           # only the base rules are left
  snapshot(id, "round 1")
  expect_false("privdir/p.txt" %in% review_files(id))
  expect_false(any(grepl("BOM-CONTENT", diff_text(id, "base"))))
  nf <- new_files(id)
  expect_true(nf$ignored[nf$path == "privdir/p.txt"])
})

test_that("an excludes file without a final newline does not swallow info/exclude's first rule (NB1)", {
  repo <- workspace_source()
  xf <- file.path(withr::local_tempdir(), "src-excludes"); writeBin(charToRaw("*.aa"), xf)   # no trailing newline
  git(repo$dir, "config", "core.excludesFile", gsub("\\\\", "/", xf))
  write_lf("*.bb", file.path(repo$dir, ".git", "info", "exclude"))
  id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  expect_identical(check_ignore(base_rules_dir(id), c("x.aa", "x.bb", "x.cc")), c(TRUE, TRUE, FALSE))
  expect_identical(check_ignore(p$ws, c("x.aa", "x.bb", "x.cc")), c(TRUE, TRUE, FALSE))
})

test_that("a global-scope core.excludesFile is read under USERPROFILE, not R's HOME (NB2, X1)", {
  profile <- withr::local_tempdir(); other <- withr::local_tempdir()
  gx <- file.path(profile, "global-excludes"); write_lf("*.gpriv", gx)
  write_lf(c("[core]", paste0("\texcludesFile = ", gsub("\\\\", "/", gx))), file.path(profile, ".gitconfig"))
  withr::local_envvar(USERPROFILE = profile, HOME = other, GIT_CONFIG_GLOBAL = NA, XDG_CONFIG_HOME = NA)
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  expect_true("*.gpriv" %in% read_text_lines(file.path(p$ws, ".git", "info", "exclude")))       # snapshotted
  expect_true("*.gpriv" %in% read_text_lines(file.path(base_rules_dir(id), ".git", "info", "exclude")))
  wfile(id, "a.gpriv", "GLOBAL-EXCLUDED")
  snapshot(id, "round 0")
  expect_false("a.gpriv" %in% review_files(id))
  expect_true(new_files(id)$ignored[new_files(id)$path == "a.gpriv"])
})

test_that("a configured core.excludesFile the relay cannot read stops make_workspace (N2)", {
  repo <- workspace_source()
  gone <- file.path(withr::local_tempdir(), "no-such-excludes")
  git(repo$dir, "config", "core.excludesFile", gsub("\\\\", "/", gone))
  id <- toy_run(repo)
  expect_error(make_workspace(id), "no-such-excludes")
})

test_that("a replace ref in ws\\.git cannot make an ignored file count as tracked at base (N3)", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "results/t.csv", "REPLACE-SECRET")
  git(p$ws, "add", "-f", "results/t.csv"); git(p$ws, "commit", "-q", "-m", "x")
  git(p$ws, "replace", base_sha(id), "HEAD")
  nf <- new_files(id)
  expect_true(nf$ignored[nf$path == "results/t.csv"])
  snapshot(id, "round 0")
  expect_false("results/t.csv" %in% review_files(id))
  expect_false(any(grepl("REPLACE-SECRET", diff_text(id, "base"))))
})

test_that("check_ignore refuses output it cannot match to the paths it asked about", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  # git C-quotes a name holding a tab; read as is, the ignored path would not be recognised (and so not left out)
  expect_error(check_ignore(run_paths(id)$ws, "results/a\tb.csv"), "check-ignore")
  expect_identical(check_ignore(run_paths(id)$ws, c("results/a.csv", "R/a.R")), c(TRUE, FALSE))
})

test_that("a CRLF file reaches the review repo byte for byte", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  con <- file(file.path(p$ws, "dos.txt"), "wb"); writeBin(charToRaw("a\r\nb\r\n"), con); close(con)
  snapshot(id, "round 0")
  expect_match(git(p$review, "ls-files", "--eol", "dos.txt"), "^i/crlf +w/crlf")   # not converted to LF
})

test_that("file names with spaces and non-ASCII letters pass through sync, new_files and diff", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  nm <- "docs/café notes.md"
  wfile(id, nm, "body")
  snapshot(id, "round 0")
  expect_true(nm %in% review_files(id))
  expect_true(nm %in% new_files(id)$path)
  d <- diff_text(id, "HEAD~1")
  expect_true(any(grepl(paste0("diff --git a/", nm), d, fixed = TRUE)))   # not quoted or octal-escaped
})

test_that("diff_text's stat shows a rename as a delete and an add, as its hunks do (D3)", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  file.rename(file.path(p$ws, "R", "f.R"), file.path(p$ws, "R", "g.R"))
  snapshot(id, "round 0")
  d <- diff_text(id, "base")
  stat <- d[grepl(" \\| ", d)]
  expect_false(any(grepl("=>", stat, fixed = TRUE)))
  expect_true(any(grepl("R/f.R", stat, fixed = TRUE))); expect_true(any(grepl("R/g.R", stat, fixed = TRUE)))
  expect_true(any(grepl("diff --git a/R/f.R b/R/f.R", d, fixed = TRUE)))
})

test_that("diff_text(hide =) drops a path from the stat and the hunks; exclude drops it from the hunks only", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  wfile(id, "R/f.R", paste0("g", 1:40, " <- ", 1:40))
  wfile(id, "devel/secret-name.R", "a\nb")
  wfile(id, "doc/keep.md", "one")
  snapshot(id, "round 0")
  mentions <- function(d, f) c(stat = any(grepl(f, d[grepl(" \\| ", d)], fixed = TRUE)),
                               hunk = any(grepl(paste0("diff --git a/", f), d, fixed = TRUE)))
  d0 <- diff_text(id, "base")
  expect_equal(mentions(d0, "devel/secret-name.R"), c(stat = TRUE, hunk = TRUE))
  d1 <- diff_text(id, "base", exclude = "devel/secret-name.R")
  expect_equal(mentions(d1, "devel/secret-name.R"), c(stat = TRUE, hunk = FALSE))
  d2 <- diff_text(id, "base", hide = "devel/secret-name.R")
  expect_false(any(grepl("secret-name", d2, fixed = TRUE)))
  expect_equal(mentions(d2, "doc/keep.md"), c(stat = TRUE, hunk = TRUE))
  expect_true(any(grepl("^ 2 files changed", d2)))                 # the summary counts only the shown paths
  expect_true(any(grepl("^ 3 files changed", d0)))
  # everything hidden: no stat, no hunks
  d3 <- diff_text(id, "base", hide = c("devel/secret-name.R", "doc/keep.md", "R/f.R"))
  expect_false(any(grepl(" \\| |^diff --git", d3)))
})

test_that("diff_text(hide =): the rebuilt summary line matches git's wording, with insertions, deletions and chunks", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  summary_of <- function(d) d[grepl("^ [0-9]+ files? changed", d)]
  # singular words, one insertion and one deletion
  f <- readLines(file.path(run_paths(id)$ws, "R", "f.R"), warn = FALSE); f[5] <- "changed <- 5"
  wfile(id, "R/f.R", f); wfile(id, "devel/hidden.R", "a")
  snapshot(id, "round 0")
  expect_identical(summary_of(diff_text(id, "base", hide = "devel/hidden.R")), " 1 file changed, 1 insertion(+), 1 deletion(-)")
  expect_identical(summary_of(diff_text(id, "base")), " 2 files changed, 2 insertions(+), 1 deletion(-)")   # git's own, for comparison
  # more paths than one git call takes (chunk_paths splits at 8,000 characters): the chunks' summaries are added up
  many <- sprintf("many/%s%03d.txt", strrep("a", 70), 1:120)
  for (m in many) wfile(id, m, "x")
  snapshot(id, "round 1")
  expect_gt(length(chunk_paths(c(many, "R/f.R", "devel/hidden.R"))), 1L)
  expect_identical(summary_of(diff_text(id, "HEAD~1", hide = c("devel/hidden.R", many[1]))), " 119 files changed, 119 insertions(+)")
  expect_identical(sum(grepl(" \\| ", diff_text(id, "HEAD~1", hide = many[1:10]))), 110L)
})

# --- new_files ---------------------------------------------------------------------------------------------------

test_that("new_files sees a file added at depth", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  wfile(id, "dev/deep/er/trace1.R", strrep("x", 123))
  nf <- new_files(id)
  expect_equal(nf$path, "dev/deep/er/trace1.R")
  expect_equal(nf$size, 124)                       # 123 characters and the LF write_lf adds
  expect_false(nf$ignored)
  expect_equal(names(nf), c("path", "size", "ignored"))
})

test_that("new_files sees a file the project's .gitignore hides", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  wfile(id, "results/x.csv", "a,b")
  nf <- new_files(id)
  expect_equal(nf$path, "results/x.csv")
  expect_true(nf$ignored)
})

test_that("new_files is empty on a fresh workspace and ignores .relay, edits and deletions", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  refresh_relay_files(id)
  nf <- new_files(id)
  expect_equal(nrow(nf), 0L)
  expect_equal(names(nf), c("path", "size", "ignored"))
  expect_type(nf$size, "double"); expect_type(nf$ignored, "logical")
  wfile(id, "README.md", "edited"); unlink(file.path(p$ws, "R", "f.R"))
  expect_equal(nrow(new_files(id)), 0L)
})

test_that("a new file stays new after Qwen git-adds and commits it", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "R/added.R", "staged only"); wfile(id, "R/committed.R", "committed")
  git(p$ws, "add", "R/added.R")
  expect_setequal(new_files(id)$path, c("R/added.R", "R/committed.R"))     # one staged, one untracked
  git(p$ws, "add", "R/committed.R"); git(p$ws, "commit", "-q", "-m", "work")
  expect_setequal(new_files(id)$path, c("R/added.R", "R/committed.R"))     # both committed now
  wfile(id, "R/gone.R", "x"); git(p$ws, "add", "R/gone.R"); unlink(file.path(p$ws, "R", "gone.R"))
  expect_false("R/gone.R" %in% new_files(id)$path)                        # staged then deleted: not a file
})

test_that("a renamed file counts as new under its new name", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  git(p$ws, "mv", "R/f.R", "R/g.R")
  expect_equal(new_files(id)$path, "R/g.R")
})

test_that("new_files lists the files of a new nested git repository", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "vendor/lib/code.R", "x")
  git(file.path(p$ws, "vendor", "lib"), "init", "-q")
  expect_true("vendor/lib/code.R" %in% new_files(id)$path)
})

test_that("a nested repository Qwen git-adds (a gitlink) is listed and reviewed file by file", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "sub/code.R", "GITLINK-CODE"); wfile(id, "sub/d/z.R", "deeper")
  sub <- file.path(p$ws, "sub")
  git(sub, "init", "-q"); git(sub, "add", "-A"); git(sub, "commit", "-q", "-m", "nested")
  git(p$ws, "add", "sub")
  expect_true("A  sub" %in% git(p$ws, "status", "--porcelain"))                # a gitlink, no trailing slash
  nf <- new_files(id)
  expect_setequal(nf$path, c("sub/code.R", "sub/d/z.R"))
  expect_false(any(nf$ignored))
  snapshot(id, "round 0")
  expect_true(all(c("sub/code.R", "sub/d/z.R") %in% review_files(id)))
  expect_false(any(grepl("^sub/\\.git", review_files(id))))
  expect_true("+GITLINK-CODE" %in% diff_text(id, "base"))
})

test_that("a listed path R cannot see (over 260 characters) stops new_files and sync_review", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  long <- paste0("deep/", strrep("n", 240), ".R")
  skip_if(nchar(file.path(p$ws, long)) <= 260, "the temp folder prefix is too short to make a path over 260 characters")
  blob <- git(p$ws, "hash-object", "-w", "R/f.R")
  git(p$ws, "update-index", "--add", "--cacheinfo", paste0("100644,", blob, ",", long))
  git(p$ws, "-c", "core.longpaths=true", "checkout-index", "--", long)          # git writes it; R cannot see it
  withr::defer(try(git(p$ws, "-c", "core.longpaths=true", "rm", "-q", "-f", "--", long), silent = TRUE))
  skip_if(file.exists(file.path(p$ws, long)), "R sees long paths here (LongPathsEnabled = 1): the stop is unreachable")
  expect_true(long %in% git(p$ws, "ls-files"))
  expect_error(new_files(id), "LongPathsEnabled")
  expect_error(sync_review(id), "LongPathsEnabled")
})

test_that("a folder of 258 characters inside a nested repo stops new_files and sync_review (N4)", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "nest/top.R", "top")
  nest <- file.path(p$ws, "nest")
  git(nest, "init", "-q")
  pre <- nchar(file.path(p$ws, "nest", "d", "q")) - 1L                          # ".../nest/d/"
  skip_if(pre >= 258, "the temp folder prefix is too long to make a folder of exactly 258 characters")
  folder <- paste0("d/", strrep("q", 258 - pre))
  expect_equal(nchar(file.path(p$ws, "nest", folder)), 258)
  blob <- git(nest, "hash-object", "-w", "top.R")
  leaf <- paste0(folder, "/x.R")
  git(nest, "update-index", "--add", "--cacheinfo", paste0("100644,", blob, ",", leaf))
  git(nest, "-c", "core.longpaths=true", "checkout-index", "--", leaf)
  withr::defer(try(git(nest, "-c", "core.longpaths=true", "rm", "-q", "-f", "--", leaf), silent = TRUE))
  expect_error(new_files(id), "LongPathsEnabled")
  expect_error(sync_review(id), "LongPathsEnabled")
})

test_that("Qwen's own files under .relay are new files; only BRIEF, SPEC and PLAN are the relay's", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  refresh_relay_files(id)
  write_lf("plan draft", file.path(p$ws, ".relay", "PLAN.md"))
  write_lf("notes", file.path(p$ws, ".relay", "notes.md"))
  wfile(id, "sub/.relay/x.R", "NESTED-RELAY-NAME")                              # not the relay's folder
  nf <- new_files(id)
  expect_setequal(nf$path, c(".relay/notes.md", "sub/.relay/x.R"))
  expect_false(nf$ignored[nf$path == "sub/.relay/x.R"])                         # the exclude is anchored
  snapshot(id, "round 0")
  expect_true("sub/.relay/x.R" %in% review_files(id))
})

# --- git config Qwen can write in ws\.git\config (I1) ---------------------------------------------------------------

test_that("a clean filter planted in the workspace config is refused before git can run it", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  marker <- file.path(withr::local_tempdir(), "FILTER-RAN")
  wfile(id, ".gitattributes", "*.R filter=x")
  wfile(id, "R/f.R", "changed so that git must clean it")
  git(p$ws, "config", "filter.x.clean", paste0("touch '", gsub("\\\\", "/", marker), "'; cat"))
  expect_error(new_files(id), "filter.x.clean")
  expect_error(snapshot(id, "round 0"), "filter.x.clean")
  expect_false(file.exists(marker))
})

test_that("a filter planted in a gitlinked nested repo's own config never runs (N1)", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  marker <- file.path(withr::local_tempdir(), "SUBFILTER-RAN")
  wfile(id, "sub/.gitattributes", "* filter=x"); wfile(id, "sub/f.R", "aaa")
  sub <- file.path(p$ws, "sub")
  git(sub, "init", "-q"); git(sub, "add", "-A"); git(sub, "commit", "-q", "-m", "n")
  git(sub, "config", "filter.x.clean", paste0("touch '", gsub("\\\\", "/", marker), "'; cat"))
  git(p$ws, "add", "sub")
  Sys.sleep(1.2); wfile(id, "sub/f.R", "bbb")                                   # same size, newer mtime
  nf <- new_files(id)
  expect_false(file.exists(marker))
  expect_true(all(c("sub/f.R", "sub/.gitattributes") %in% nf$path))
})

test_that("submodule ignore settings cannot hide a gitlink's files from new_files (N1)", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "sub/code.R", "GITLINK-CODE")
  sub <- file.path(p$ws, "sub")
  git(sub, "init", "-q"); git(sub, "add", "-A"); git(sub, "commit", "-q", "-m", "n")
  git(p$ws, "add", "sub")
  wfile(id, ".gitmodules", c('[submodule "sub"]', "\tpath = sub", "\turl = ./sub", "\tignore = all"))
  expect_true("sub/code.R" %in% new_files(id)$path)                             # .gitmodules ignore = all
  unlink(file.path(p$ws, ".gitmodules"))
  git(p$ws, "config", "diff.ignoreSubmodules", "all")
  expect_true("sub/code.R" %in% new_files(id)$path)                             # ws diff.ignoreSubmodules = all
})

test_that("core.worktree and a textconv driver in the workspace config are refused", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  git(p$ws, "config", "core.worktree", gsub("\\\\", "/", withr::local_tempdir()))
  expect_error(new_files(id), "core.worktree")
  git(p$ws, "config", "--unset", "core.worktree")
  git(p$ws, "config", "diff.a.b.textconv", "cat")                              # a driver name holding a dot
  expect_error(new_files(id), "diff.a.b.textconv")
  git(p$ws, "config", "--unset", "diff.a.b.textconv")
  expect_equal(nrow(new_files(id)), 0L)                                          # clean config: works again
})

test_that("an fsmonitor hook from a config outside ws\\.git never runs", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  marker <- file.path(withr::local_tempdir(), "FSMONITOR-RAN")
  # the global config a child reads under USERPROFILE (its HOME); a GIT_CONFIG_GLOBAL in R's environment no longer
  # reaches any child (dry-run fix 3), so the planted config goes where git itself looks
  profile <- withr::local_tempdir(); gcfg <- file.path(profile, ".gitconfig")
  write_lf(c("[core]", paste0("\tfsmonitor = touch '", gsub("\\\\", "/", marker), "'; false")), gcfg)
  wfile(id, "R/new.R", "x")
  withr::with_envvar(c(USERPROFILE = profile, XDG_CONFIG_HOME = NA), nf <- new_files(id))
  expect_equal(nf$path, "R/new.R")
  expect_false(file.exists(marker))
})

test_that("a clean filter in git's global or system config never runs in the relay's git calls on ws or review (final review, Opus I4)", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  marker <- file.path(withr::local_tempdir(), "GLOBAL-FILTER-RAN")
  filter <- c('[filter "x"]', paste0("\tclean = echo ran >> '", gsub("\\\\", "/", marker), "' && cat"))
  # Planted where git looks for its global config (never Carl's): ~/.gitconfig under USERPROFILE (a child's HOME).
  # GIT_CONFIG_GLOBAL/GIT_CONFIG_SYSTEM and XDG_CONFIG_HOME in R's environment no longer reach any child (dry-run fix 3),
  # so Git's own etc/gitconfig cannot be planted here: the system-config isolation has its own tests below.
  profile <- withr::local_tempdir(); write_lf(filter, file.path(profile, ".gitconfig"))
  withr::local_envvar(USERPROFILE = profile, XDG_CONFIG_HOME = NA)
  # the control: plain git (as Qwen's shell or Carl would run it) does run the filter from this config
  ctl <- make_git_repo(file.path(withr::local_tempdir(), "ctl"), list(".gitattributes" = "* filter=x", "a.R" = "a"))
  write_lf("changed", file.path(ctl$dir, "a.R")); git(ctl$dir, "add", "a.R")
  expect_true(file.exists(marker))
  unlink(marker)
  # the relay's own calls on ws and the review repo, with a .gitattributes in ws that names the filter
  wfile(id, ".gitattributes", "* filter=x")
  wfile(id, "R/f.R", "changed so that git must clean it")
  wfile(id, "R/new.R", "new")
  expect_true("R/new.R" %in% new_files(id)$path)
  round_fingerprint(id, "implement")
  snapshot(id, "round 0")
  diff_text(id, "base")
  expect_false(file.exists(marker))
  # source-repo calls keep the global config (core.excludesFile needs it): only those
  expect_identical(git_lines(repo$dir, c("config", "--get", "filter.x.clean"), global = TRUE), sub("^\tclean = ", "", filter[2]))
  expect_identical(git_lines(p$ws, c("config", "--get", "filter.x.clean"), ok = 0:1), character())
})

# Git for Windows' etc/gitconfig (under %LOCALAPPDATA%, writable by Qwen's shell) cannot be planted from a test, so the
# system-config isolation of the relay's git calls on ws/review is checked twice (dry-run fix 3, round 1, I1): the
# isolation values themselves, and, read-only, that the real system config (scope names only) is not seen.
test_that("the relay's isolated git calls leave out git's system config (Opus I4; dry-run fix 3, round 1, I1)", {
  expect_identical(GIT_ISOLATED_ENV, c(GIT_CONFIG_GLOBAL = "NUL", GIT_CONFIG_NOSYSTEM = "1"))
  repo <- make_git_repo(file.path(withr::local_tempdir(), "r"))
  # the control: git without the isolation sees some system-scope key (names only; skipped when the file holds none)
  sys <- git_lines(repo$dir, c("config", "--system", "--list", "--name-only"), ok = 0:1, global = TRUE)
  skip_if(!length(sys), "Git's system config holds no key here: nothing to leave out")
  scoped <- git_lines(repo$dir, c("config", "--list", "--show-scope", "--name-only"))
  expect_false(any(startsWith(scoped, "system\t")))
  expect_true(any(startsWith(scoped, "local\t")))                                   # the listing itself worked
})

# --- diff_text ---------------------------------------------------------------------------------------------------

test_that("diff_text has the BASE/HEAD line, the log line, the stat and 15 lines of context", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  src <- read_text_lines(file.path(p$ws, "R", "f.R"))
  src[20] <- "CHANGED"
  wfile(id, "R/f.R", src)
  s <- snapshot(id, "round 0")
  d <- diff_text(id, "HEAD~1")
  expect_equal(d[1], sprintf("BASE: %s  HEAD: %s", s$parent, s$commit))
  expect_equal(d[2], "")
  expect_match(d[3], paste0("^", substr(s$commit, 1, 7), "[0-9a-f]* round 0$"))
  expect_true(any(grepl("^ R/f.R +\\| +2 \\+-$", d)))
  hunk <- d[seq(grep("^@@", d), length(d))]
  expect_equal(sum(grepl("^ ", hunk)), 30L)       # 15 lines of context on each side of the change
  expect_true("+CHANGED" %in% hunk)
})

test_that("a .gitattributes in the workspace cannot turn the reviewer's hunks into 'Binary files differ'", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, ".gitattributes", "*.R -diff")
  src <- read_text_lines(file.path(p$ws, "R", "f.R")); src[5] <- "HIDDEN-CHANGE"
  wfile(id, "R/f.R", src)
  snapshot(id, "round 0")
  d <- diff_text(id, "HEAD~1")
  expect_true("+HIDDEN-CHANGE" %in% d)
  expect_false(any(grepl("^Binary files", d)))
})

test_that("diff_text lists an excluded file in the stat but not in the hunks", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  wfile(id, "scratch.log", rep("x", 50)); wfile(id, "R/new.R", "real work")
  snapshot(id, "round 0")
  d <- diff_text(id, "HEAD~1", exclude = "scratch.log")
  expect_true(any(grepl("scratch.log", d, fixed = TRUE)))
  expect_false(any(grepl("^diff --git a/scratch.log", d)))
  expect_false("+x" %in% d)
  expect_true(any(grepl("^diff --git a/R/new.R", d)))     # the other changed file is still shown
})

test_that("when everything changed is excluded the diff body is empty, not the full diff", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  wfile(id, "scratch.log", rep("x", 50))
  snapshot(id, "round 0")
  d <- diff_text(id, "HEAD~1", exclude = "scratch.log")
  expect_true(any(grepl("scratch.log", d, fixed = TRUE)))                 # still in the stat
  expect_false(any(grepl("^diff --git", d)))
  expect_false(any(grepl("^@@", d)))
  expect_false("+x" %in% d)
})

test_that("diff_text leaves STRAY_IGNORE matches out of the hunks even when they are in the review repo", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "R/new.R", "real work")
  snapshot(id, "round 0")
  # put a tool-output file into the review repo by hand, as a stale sync could have left it
  write_lf("stray", file.path(p$review, ".Rhistory"))
  git(p$review, "add", "-f", ".Rhistory"); git(p$review, "commit", "-q", "-m", "hand")
  d <- diff_text(id, "HEAD~2")
  expect_true(any(grepl("^ \\.Rhistory", d)))                              # in the stat
  expect_false(any(grepl("^diff --git a/.Rhistory", d)))
  expect_true(any(grepl("^diff --git a/R/new.R", d)))
})

test_that("a STRAY_IGNORE path tracked at base stays reviewed; a new one does not", {
  repo <- workspace_source(list("README.md" = "x", "tests/testthat/_snaps/s.md" = "old snapshot"))
  id <- toy_run(repo); make_workspace(id)
  expect_true("tests/testthat/_snaps/s.md" %in% review_files(id))              # project content at base
  wfile(id, "tests/testthat/_snaps/s.md", "REWRITTEN SNAPSHOT")                 # Qwen edits it
  wfile(id, "tests/testthat/_snaps/new.md", "NEW-TOOL-OUTPUT")                  # a new one is tool output
  snapshot(id, "round 0")
  expect_true("tests/testthat/_snaps/s.md" %in% review_files(id))
  expect_false("tests/testthat/_snaps/new.md" %in% review_files(id))
  d <- diff_text(id, "HEAD~1")
  expect_true(any(grepl("^diff --git a/tests/testthat/_snaps/s.md", d)))
  expect_true("+REWRITTEN SNAPSHOT" %in% d)
  expect_false(any(grepl("new.md|NEW-TOOL-OUTPUT", d)))
})

test_that("base_sha is kept in the run state", {
  repo <- workspace_source(); id <- toy_run(repo)
  expect_null(read_state(id)$base_sha)
  expect_error(base_sha(id), "make_workspace")
  make_workspace(id)
  expect_equal(read_state(id)$base_sha, repo$base)
  expect_equal(base_sha(id), repo$base)
})

test_that("from = 'base' is the review repo's root commit", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id); p <- run_paths(id)
  wfile(id, "a.txt", "first"); snapshot(id, "round 0")
  wfile(id, "b.txt", "second"); snapshot(id, "round 1")
  root <- git(p$review, "rev-list", "--max-parents=0", "HEAD")
  d_base <- diff_text(id, "base")
  expect_match(d_base[1], paste0("^BASE: ", root, "  HEAD: "))
  expect_true(any(grepl("^diff --git a/a.txt", d_base)) && any(grepl("^diff --git a/b.txt", d_base)))
  d_last <- diff_text(id, "HEAD~1")
  expect_false(any(grepl("^diff --git a/a.txt", d_last)))
  expect_true(any(grepl("^diff --git a/b.txt", d_last)))
})

test_that("diff_text shows every hunk when the changed paths need several git calls", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  n <- 500L
  for (i in seq_len(n)) wfile(id, sprintf("generated/a_rather_long_directory_name_for_chunking/file_with_a_long_name_%04d.R", i), "x")
  snapshot(id, "round 0")
  d <- diff_text(id, "HEAD~1")
  expect_equal(sum(grepl("^diff --git ", d)), n)
})

test_that("diff_text takes a path containing glob characters literally", {
  repo <- workspace_source(list("README.md" = "x", "a1.txt" = "one", "a[1].txt" = "bracket"))
  id <- toy_run(repo); make_workspace(id)
  wfile(id, "a[1].txt", "changed bracket"); wfile(id, "a1.txt", "changed one")
  snapshot(id, "round 0")
  d <- diff_text(id, "HEAD~1", exclude = "a1.txt")   # as a glob, a[1].txt would also pull in a1.txt
  expect_equal(sum(grepl("^diff --git ", d)), 1L)
  expect_true(any(grepl("diff --git a/a[1].txt", d, fixed = TRUE)))
})

test_that("diff_text refuses a revision that looks like an option", {
  repo <- workspace_source(); id <- toy_run(repo); make_workspace(id)
  expect_error(diff_text(id, "--output=oops"), "revision")
  expect_error(diff_text(id, "no-such-revision"), "revision")
})

# --- STRAY_IGNORE ------------------------------------------------------------------------------------------------

test_that("STRAY_IGNORE matches the tool-created paths and nothing in ordinary source", {
  hit <- c(".Rproj.user/x/y", ".Rhistory", "sub/.Rhistory", "pkg.Rcheck/00check.log", "src/a.o", "src/a.so",
           "src/a.dll", "pkg_1.0.tar.gz", "tests/testthat/_snaps/s.md", ".relay/BRIEF.md", ".venv/lib/x.py",
           "pkg/__pycache__/m.pyc", ".pytest_cache/v", ".hypothesis/x", ".ruff_cache/x", "Rplots.pdf")
  miss <- c("R/f.R", "src/a.c", "src/sub/a.o", "tests/testthat/test-a.R", "docs/pkg_1.0.tar.gz", "R/Rhistory.R",
            "data/Rplots.pdf.txt", "relay/BRIEF.md")
  expect_true(all(is_stray_ignored(hit)), info = paste(hit[!is_stray_ignored(hit)], collapse = ", "))
  expect_false(any(is_stray_ignored(miss)), info = paste(miss[is_stray_ignored(miss)], collapse = ", "))
  expect_identical(is_stray_ignored(character()), logical())
})

test_that("STRAY_IGNORE never mentions R's workspace-image extension", {
  expect_false(any(grepl(paste0("r", "data"), tolower(STRAY_IGNORE), fixed = TRUE)))
})
