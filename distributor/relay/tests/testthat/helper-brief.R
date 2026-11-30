# Test helper: a brief written from fixtures/brief-ok.md (a template: {{REPO}} and {{BASE}} are filled in
# from a make_git_repo() result). Later tasks reuse it for toy runs.
#
#   repo : list(dir, base) from make_git_repo()
#   dir  : folder to write the brief into (the caller owns it, e.g. withr::local_tempdir())
#   set  : named list, header key -> new value (replaces that key's line)
#   drop : header keys to remove
#   add  : extra raw header lines (appended after the last header line), e.g. a duplicate key
#   body : NULL keeps the template's sections; a character vector replaces everything after the header
#   eol  : "\n" or "\r\n" (CRLF fixtures are built here, never stored)
# Returns the path of the brief.
fixture_brief <- function(repo, dir, set = list(), drop = character(), add = character(), body = NULL,
                          eol = "\n", name = "brief.md") {
  lines <- readLines(test_path("fixtures", "brief-ok.md"), warn = FALSE)
  lines <- gsub("{{REPO}}", repo$dir, lines, fixed = TRUE)
  lines <- gsub("{{BASE}}", repo$base, lines, fixed = TRUE)
  blank <- which(!nzchar(lines))[1]
  header <- lines[seq_len(blank - 1L)]
  rest <- if (is.null(body)) lines[-seq_len(blank - 1L)] else c("", body)
  for (key in names(set)) {
    i <- grep(paste0("^", key, ":"), header)
    stopifnot(length(i) == 1L)
    header[i] <- paste0(key, ": ", set[[key]])
  }
  for (key in drop) {
    i <- grep(paste0("^", key, ":"), header)
    stopifnot(length(i) == 1L)
    header <- header[-i]
  }
  path <- file.path(dir, name)
  writeBin(charToRaw(enc2utf8(paste0(paste(c(header, add, rest), collapse = eol), eol))), path)
  path
}
