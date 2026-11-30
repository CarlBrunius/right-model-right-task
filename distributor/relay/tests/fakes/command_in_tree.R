# Test helper (Task 12 round 1, M1): runs `stop` or `handover` for a run from inside the recorded driver's own process tree.
#   Rscript command_in_tree.R <mode> <command> <run id> <out file>
#   mode self:   this process records itself as the run's driver, then runs the command
#   mode parent: this process records itself as the run's driver, then runs this script again in mode child and waits
#   mode child:  runs the command (its parent is the recorded driver)
# The command's exit status is written to <out file>. The environment (RELAY_ROOT, RELAY_WORK, RELAY_TEST, the fakes) is
# the calling test's.
args <- commandArgs(trailingOnly = TRUE)
mode <- args[1]; command <- args[2]; run_id <- args[3]; out_file <- args[4]
root <- Sys.getenv("RELAY_ROOT")
owd <- setwd(root)
suppressMessages(source("renv/activate.R"))
setwd(owd)
for (f in sort(list.files(file.path(root, "relay", "R"), pattern = "\\.R$", full.names = TRUE))) source(f)

record_self <- function() update_state(run_id, status = "running", driver_pid = Sys.getpid(), driver_created = self_created())
run_command <- function() {
  status <- suppressMessages(get(paste0("cmd_", command))(run_id))
  writeLines(as.character(status), out_file)
}

if (identical(mode, "self")) {
  record_self()
  run_command()
} else if (identical(mode, "parent")) {
  record_self()
  me <- sub("^--file=", "", grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)[1])
  child <- processx::process$new(file.path(R.home("bin"), "Rscript.exe"), c(me, "child", command, run_id, out_file),
                                 stdout = NULL, stderr = NULL)
  child$wait(120000)
} else if (identical(mode, "child")) {
  run_command()
}
