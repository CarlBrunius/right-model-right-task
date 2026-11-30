# Where things live. Paths are Windows-native (backslashes) strings; nothing here touches the disk.

native_path <- function(x) gsub("/", "\\", x, fixed = TRUE)

# The repository root. relay.R sets RELAY_ROOT before sourcing; tests set it in setup.R.
relay_root <- function() {
  root <- Sys.getenv("RELAY_ROOT")
  if (!nzchar(root)) stop("RELAY_ROOT is not set; start the relay through relay.R", call. = FALSE)
  native_path(root)
}

env_or_default <- function(var, default_leaf) {
  v <- Sys.getenv(var)
  if (nzchar(v)) return(native_path(v))
  local_app_data <- Sys.getenv("LOCALAPPDATA")
  if (!nzchar(local_app_data)) stop(var, " is not set and LOCALAPPDATA is empty", call. = FALSE)
  file.path(native_path(local_app_data), default_leaf, fsep = "\\")
}

# Run folders (WORK\<run-id>\). Override with RELAY_WORK.
work_root <- function() env_or_default("RELAY_WORK", "llm-relay-work")

# Logs, the guard's files, the routing decisions (STATE). Override with RELAY_STATE.
state_root <- function() env_or_default("RELAY_STATE", "llm-relay")

# Run ids are folder names on Windows, so they must be a letter or digit followed by letters, digits, '_' or '-':
# no '.' (a trailing '.' is dropped by Windows, so "x." and "x" collide) and no device name (CON, NUL, COM1, ...),
# which Windows reserves in every folder, with or without an extension.
RUN_ID_PATTERN <- "^[A-Za-z0-9][A-Za-z0-9_-]*$"
WINDOWS_DEVICE_NAME <- "^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])$"

# The run folder layout (plan, "Run folder"). The run id must be a plain, Windows-safe folder name.
run_paths <- function(run_id) {
  if (!is.character(run_id) || length(run_id) != 1L || is.na(run_id) ||
      !grepl(RUN_ID_PATTERN, run_id) || grepl(WINDOWS_DEVICE_NAME, run_id, ignore.case = TRUE)) {
    stop("run id must be one Windows-safe folder name (", RUN_ID_PATTERN, ", not a device name such as NUL or CON); got: ",
         paste(format(run_id), collapse = " "), call. = FALSE)
  }
  run <- file.path(work_root(), run_id, fsep = "\\")
  at <- function(...) file.path(run, ..., fsep = "\\")
  list(
    run = run, ws = at("ws"), review = at("review"), packet = at("packet"), rlib = at("rlib"),
    tmp = at("tmp"), chk = at("chk"), spec = at("spec"), plan = at("plan"), logs = at("logs"),
    briefings = at("briefings"), answers = at("answers"), brief = at("brief.md"),
    state = at("state.json"), runs_tsv = at("runs.tsv"), gate_tsv = at("gate.tsv"),
    manifest = at("base_manifest.tsv"), summary = at("SUMMARY.md"), driver_log = at("logs", "driver.log")
  )
}
