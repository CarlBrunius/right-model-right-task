# The Stage 2 relay entry point: Rscript relay.R <command> [args]
# Activates the relay's own renv library (never the user's), sources relay/R/*.R, then runs cmd_<command>() (relay/R/commands.R:
# start, continue, status, handover, stop, take, vouch, and drive, the detached driver). `--name value` arguments become named arguments
# (parse_command_args()). A command returns its exit status (0; the others are listed at the top of relay/R/commands.R); a
# non-zero one is the process's exit status.

local({
  file_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
  if (!length(file_arg)) stop("run this file with Rscript: Rscript relay.R <command>", call. = FALSE)
  root <- dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/", mustWork = TRUE))
  owd <- setwd(root)
  on.exit(setwd(owd), add = TRUE)
  source("renv/activate.R")
  Sys.setenv(RELAY_ROOT = root)
})

for (f in sort(list.files(file.path(Sys.getenv("RELAY_ROOT"), "relay", "R"), pattern = "\\.R$", full.names = TRUE))) {
  source(f)
}

local({
  args <- commandArgs(trailingOnly = TRUE)
  cmd_name <- if (length(args)) args[1] else ""
  fn <- paste0("cmd_", cmd_name)
  if (nzchar(cmd_name) && exists(fn, mode = "function")) {
    status <- do.call(fn, parse_command_args(args[-1]))
    if (is.numeric(status) && length(status) == 1L && !is.na(status) && status != 0) quit(save = "no", status = as.integer(status))
  } else {
    message("usage: Rscript relay.R <command> [args]")
    if (nzchar(cmd_name)) message("unknown command: ", cmd_name)
    quit(save = "no", status = 2)
  }
})
