# Test helper (sourced by testthat before the tests): a throwaway git repository with one commit.
# Later tasks reuse it. Files are written UTF-8 with LF endings; git runs through run_prog() like every
# other program, with identity, signing, hooks and autocrlf pinned so the user's global git config cannot change it.

# make_git_repo(dir, files): `files` is a named list or character vector, path (relative to dir) -> text.
# Returns list(dir = <dir>, base = <full sha of the one commit>).
make_git_repo <- function(dir, files = list("README.md" = "toy repository")) {
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  files <- as.list(files)
  stopifnot(length(files) >= 1L, !is.null(names(files)), all(nzchar(names(files))))
  for (rel in names(files)) {
    target <- file.path(dir, rel)
    dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)
    write_lf(files[[rel]], target)
  }
  git <- function(...) {
    r <- run_prog("git", c("-c", "core.autocrlf=false", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=NUL",
                           "-c", "user.name=Relay Test", "-c", "user.email=relay-test@example.invalid", ...),
                  wd = dir)
    if (!identical(r$status, 0L)) stop("git ", paste(c(...), collapse = " "), " failed: ", r$stderr, call. = FALSE)
    trimws(r$stdout)
  }
  git("init", "-q")
  git("add", "--all")
  git("commit", "-q", "-m", "initial commit")
  list(dir = dir, base = git("rev-parse", "HEAD"))
}
