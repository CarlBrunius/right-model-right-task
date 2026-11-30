# Builds the Task 15 toy repo: copies stage2/toy/ to WORK\toy-repo\ (WORK = RELAY_WORK, else
# %LOCALAPPDATA%\llm-relay-work), runs git init and makes one commit. Refuses to overwrite an existing toy repo.
# Run from the llm-relay top folder: Rscript stage2/make_toy_repo.R

src <- normalizePath(file.path("stage2", "toy"), winslash = "/", mustWork = TRUE)
work <- Sys.getenv("RELAY_WORK", file.path(Sys.getenv("LOCALAPPDATA"), "llm-relay-work"))
dest <- file.path(work, "toy-repo")
if (file.exists(dest)) stop("the toy repo already exists: ", dest, " (delete it first to rebuild)", call. = FALSE)

dir.create(dest, recursive = TRUE)
files <- list.files(src, recursive = TRUE, all.files = TRUE, no.. = TRUE)
for (f in files) {
  dir.create(dirname(file.path(dest, f)), recursive = TRUE, showWarnings = FALSE)
  stopifnot(file.copy(file.path(src, f), file.path(dest, f)))
}

git <- function(...) {
  status <- system2("git", shQuote(c("-C", dest, "-c", "user.name=llm-relay toy", "-c", "user.email=toy@localhost",
                                     "-c", "core.autocrlf=false", ...)))
  if (!identical(status, 0L)) stop("git ", paste(c(...), collapse = " "), " failed with status ", status, call. = FALSE)
}
git("init", "-q", "-b", "main")
git("add", "--all")
git("commit", "-q", "-m", "Toy repo for the relay dry run")
cat("toy repo:", normalizePath(dest, winslash = "\\"), "\n")
cat("files:", length(files), "\n")
