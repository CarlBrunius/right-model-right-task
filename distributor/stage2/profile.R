# The trial profile (spec 6.13): Rscript stage2/profile.R <run id>...
# One table over the runs, each profiled afresh from its run folder (run_profile(): later Claude Code sessions count, and a
# run that stopped or was handed over shows its status), the speed of the runs together (first start to last end), and the
# Stage 1 analogy ESTIMATE of the Claude-only baseline: at the lowest, the median and the highest of the three Stage 1
# rates (the median is the point estimate of an n = 3 analogy), with bughunt's size as a second, labelled axis. The stop
# rule is reported as not assessable in this trial. Reads the run folders, the Claude Code session logs that mention a run
# (through run_profile()) and the Stage 1 RUN_SHEET.md; writes nothing.

# Task size at Stage 1, in changed lines (insertions + deletions), recorded here and not parsed from diffs at run time.
# Scratch under dev/ is excluded. Provenance per task:
#   ebic_cap, sidecar_v2: the stat line of the only round's diff (logs\<task>_r0.diff.txt): 40+2 and 224+14 lines,
#     checked 2026-10-31.
#   bughunt: the cumulative base-to-HEAD change of the Stage 1 review repo outside dev/, read 2026-10-31 with
#     `git -C %LOCALAPPDATA%\lms-tools-work\s1rv_bughunt diff --shortstat 9fbfabc 11a29c3 -- . ':(exclude)dev/'`:
#     609 insertions + 36 deletions = 645.
STAGE1_SIZES <- data.frame(
  task = c("ebic_cap", "sidecar_v2", "bughunt"),
  changed_lines = c(42, 238, 645),
  provenance = c("stat line of ebic_cap_r0.diff.txt, 2026-10-31",
                 "stat line of sidecar_v2_r0.diff.txt, 2026-10-31",
                 "git diff --shortstat 9fbfabc 11a29c3 outside dev/ in s1rv_bughunt (609 + 36), 2026-10-31"),
  stringsAsFactors = FALSE)
# bughunt's size on the second axis, besides the recorded 645: round 2's own increment, a low reading that is not the
# task size (its name is printed as the case's label).
BUGHUNT_ALTERNATIVES <- c("round-2 increment only" = 58)

local({
  file_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
  if (!length(file_arg)) stop("run this file with Rscript: Rscript stage2/profile.R <run id>...", call. = FALSE)
  root <- dirname(dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/", mustWork = TRUE)))
  owd <- setwd(root)
  on.exit(setwd(owd), add = TRUE)
  source("renv/activate.R")
  Sys.setenv(RELAY_ROOT = root)
})

for (f in sort(list.files(file.path(Sys.getenv("RELAY_ROOT"), "relay", "R"), pattern = "\\.R$", full.names = TRUE))) {
  source(f)
}

local({
  run_ids <- commandArgs(trailingOnly = TRUE)
  if (!length(run_ids)) {
    message("usage: Rscript stage2/profile.R <run id>...")
    quit(save = "no", status = 2)
  }
  run_sheet <- file.path(local_app_data(), "lms-tools", "multiagent", "stage1", "RUN_SHEET.md", fsep = "\\")
  x <- tryCatch(trial_profile(run_ids, run_sheet, STAGE1_SIZES, BUGHUNT_ALTERNATIVES), error = function(e) {
    message("profile: ", conditionMessage(e))
    quit(save = "no", status = 1)
  })
  cat(format_trial_profile(x), sep = "\n")
})
