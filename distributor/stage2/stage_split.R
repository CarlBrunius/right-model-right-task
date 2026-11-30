# Plan-stage vs code-stage Claude tokens of the Stage 2 trial runs, from each run's runs.tsv (counts only).
# Usage: Rscript stage2/stage_split.R <run id> ...   (run folders under %LOCALAPPDATA%\llm-relay-work)
# A row is a counted relay Claude call (counted == "yes": reviews and the Sonnet takeover). Stage: "plan" for the plan
# review steps (plan_review, and any review whose step starts with "plan"), "code" for every other counted call.
# Tokens are printed per class (input, cache writes, cache reads, output) so a reader can re-weight them: the trial's
# figures add the four classes at equal weight, which overstates cache reads against plan quota.
args <- commandArgs(trailingOnly = TRUE)
if (!length(args)) stop("give one or more run ids", call. = FALSE)
work <- file.path(Sys.getenv("LOCALAPPDATA"), "llm-relay-work")
num <- function(x) { x <- suppressWarnings(as.numeric(x)); x[is.na(x)] <- 0; x }
classes <- c("input", "cache_write", "cache_read", "output")
for (run in args) {
  runs <- utils::read.delim(file.path(work, run, "runs.tsv"), colClasses = "character", quote = "")
  runs <- runs[runs$counted == "yes", , drop = FALSE]
  runs$stage <- ifelse(startsWith(runs$step, "plan"), "plan", "code")
  out <- do.call(rbind, lapply(split(runs, runs$stage), function(d) {
    tok <- vapply(classes, function(k) sum(num(d[[k]])), 0)
    data.frame(stage = d$stage[1], calls = nrow(d), turns = sum(num(d$turns)), t(tok / 1e6),
               total_M = sum(tok) / 1e6, per_call_M = sum(tok) / 1e6 / nrow(d), check.names = FALSE)
  }))
  out$share <- round(100 * out$total_M / sum(out$total_M), 1)
  cat("\n", run, " (millions of tokens; models as in runs.tsv)\n", sep = "")
  print(format(out, digits = 3), row.names = FALSE)
}
