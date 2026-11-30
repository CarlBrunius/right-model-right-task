# Test helpers for the workspace tests (Task 4): a toy run built from a make_git_repo() source, a plain `git`
# wrapper that returns lines, and an md5 listing of a whole folder (including .git) to prove a folder is untouched.

# A run (via new_run) whose brief names `repo` (a make_git_repo() result). `...` go to fixture_brief()
# (set =, drop =, ...). The brief and everything else the run needs live under temp folders owned by the caller.
toy_run <- function(repo, ..., env = parent.frame()) {
  brief <- fixture_brief(repo, withr::local_tempdir(.local_envir = env), ...)
  new_run(brief)
}

# Run git in `dir` (never touching the user's identity, signing or hooks) and return stdout as lines.
# `...` are the git arguments, one string each (a path with a space stays one argument).
git <- function(dir, ...) {
  r <- run_prog("git", c("-c", "commit.gpgsign=false", "-c", "core.hooksPath=NUL", "-c", "core.quotepath=false",
                         "-c", "user.name=Relay Test", "-c", "user.email=relay-test@example.invalid",
                         "-C", dir, ...),
                wd = dir)
  if (!identical(r$status, 0L)) stop("git ", paste(c(...), collapse = " "), " failed: ", r$stderr, call. = FALSE)
  out <- sub("\r$", "", strsplit(r$stdout, "\n", fixed = TRUE)[[1]])
  out
}

# md5 of every file under `dir`, .git included, named by relative path.
dir_md5 <- function(dir) {
  files <- sort(list.files(dir, all.files = TRUE, recursive = TRUE, no.. = TRUE, include.dirs = FALSE))
  stats::setNames(unname(tools::md5sum(file.path(dir, files))), files)
}

# A source repository for a workspace test: base commit with a few files; the caller may add later commits.
workspace_source <- function(files = list("README.md" = "toy repository",
                                          "R/f.R" = paste0("f", 1:40, " <- ", 1:40),
                                          ".gitignore" = "results/"),
                             env = parent.frame()) {
  make_git_repo(file.path(withr::local_tempdir(.local_envir = env), "src"), files)
}
