# Test helper: sleep for the number of seconds given as the first argument (used by the run_prog timeout test).
Sys.sleep(as.numeric(commandArgs(trailingOnly = TRUE)[1]))
