# The commands Carl types (Rscript relay.R <command> [args]), and the detached launch of the driver (spec 6.1, 6.4):
#   start <brief>            validate the brief, make the run, start its driver detached, print the run id and folder
#   continue <run> [--note]  resume a stopped run (see cmd_continue()); a run whose driver died gets a stop for a check first
#   status [<run>]           one line per run
#   handover <run>           end the relay's part: kill the driver, snapshot, write the handover briefing, ping (counts only
#                            for a run that was running: its records are voided first, as for stop)
#   stop <run>               kill the driver; the run's records are voided and it gets an outside stop for a check
#                            (stopped_mid_run or driver_ended), with a briefing and a ping; continue then resumes it
#   take <run>               put a done run's approved work on a new branch relay/<run> in the brief's repo (cmd_take())
#   vouch <run>              for a run stopped by the send gate, vouch through the data guard's own vouch script the
#                            hit files a vouch can clear, and print counts only (cmd_vouch())
#   drive <run>              the detached driver itself (what launch_detached() starts)
# A command prints for Carl and returns its exit status invisibly:
#   0L  done;
#   2L  refused, nothing was changed;
#   3L  nothing was started, but the run was changed (the message says what: a driver appeared between the first look and
#       the launch, or the outside-world check of a round that was cut short stopped the run with a briefing);
#   1L  something failed after the run was touched.
# relay.R turns a non-zero status into the process exit status. What a command prints is relay-made text: no R condition
# message and no string Qwen's shell could have put in the state (ruling T11.18, round 1 M6, M7). An R error in a command
# prints a fixed line; its message goes to the run's logs\driver_errors.log (command_guard()).
#
# Driver identity (round 1, I1, I2): state$driver_pid and state$driver_created (the process's create time from ps) name the
# run's driver; a record counts only with both, and a process only when both match (a reused pid is not ours).
# launch_detached() writes the record for the process it started before it returns; the driver takes the record over when
# it names itself or one of its ancestors (a launcher), and refuses to run when it names another live process.

COMMAND_ENDED_STATUSES <- c("done", "refused", "handed_over")
RUN_STATUSES <- c("running", "stopped", "stopped_by_carl", COMMAND_ENDED_STATUSES)
KILL_WAIT_S <- 10
# How long launch_detached() looks for the started process with ps, and how long the started driver waits for that record
# before it records itself (the driver's wait must be the longer one).
LAUNCH_PID_WAIT_S <- 10
DRIVER_CLAIM_WAIT_S <- 20

# The arguments after the command name as a list for do.call(): `--name value` (or `--name=value`) becomes a named
# argument, everything else stays positional.
parse_command_args <- function(args) {
  out <- list()
  i <- 1L
  while (i <= length(args)) {
    a <- args[i]
    if (startsWith(a, "--") && nchar(a) > 2L) {
      name <- sub("^--", "", a)
      eq <- regexpr("=", name, fixed = TRUE)
      if (eq > 0L) {
        value <- substr(name, eq + 1L, nchar(name))
        name <- substr(name, 1L, eq - 1L)
      } else {
        if (i == length(args)) stop("the option --", name, " needs a value", call. = FALSE)
        i <- i + 1L
        value <- args[i]
      }
      out[[gsub("-", "_", name, fixed = TRUE)]] <- value
    } else {
      out <- c(out, list(a))
    }
    i <- i + 1L
  }
  out
}

refuse <- function(...) {
  message(...)
  invisible(2L)
}

# A state value as a command prints it or writes it to the driver log: the value when it is in the relay's own set
# `known`, else "?" (round 1, M7: under residual D7 a string in state.json can come from Qwen's shell).
shown <- function(x, known) if (is.character(x) && length(x) == 1L && !is.na(x) && x %in% known) x else "?"
shown_pid <- function(x) {
  x <- suppressWarnings(as.integer(x))
  if (length(x) == 1L && !is.na(x)) as.character(x) else "?"
}

valid_run_id <- function(run_id) is.character(run_id) && length(run_id) == 1L && !is.na(run_id) && grepl(RUN_ID_PATTERN, run_id)

# The run's state, or NULL when `run_id` names no run with a state.json (never an error: the text a command prints about
# a bad id is its own).
command_state <- function(run_id) {
  if (!valid_run_id(run_id)) return(NULL)
  tryCatch(if (file.exists(run_paths(run_id)$state)) read_state(run_id), error = function(e) NULL)
}

no_such_run <- function(run_id) {
  refuse("no run ", if (valid_run_id(run_id)) paste0("'", run_id, "' ") else "", "with a state.json under ", work_root(),
         " (see: Rscript relay.R status)")
}

# Run a command's `body` (a function). An R error in it prints a fixed line and gives exit status 1; its message goes to
# the run's logs\driver_errors.log when `run_id` names a run folder, else nowhere (round 1, M6).
command_guard <- function(run_id, what, body) {
  tryCatch(body(), error = function(e) {
    logged <- valid_run_id(run_id) && isTRUE(tryCatch(dir.exists(run_paths(run_id)$logs), error = function(e) FALSE))
    if (logged) driver_error_log(run_id, paste("command", what), e)
    message("relay ", what, ": the command stopped on an error",
            if (logged) " (details in logs/driver_errors.log in the run folder)" else "")
    invisible(1L)
  })
}

# --- driver identity -------------------------------------------------------------------------------------------------------

# This process and its ancestors as list(pid, created) pairs, nearest first. The walk stops where ps cannot read a create
# time, or at a "parent" that started after its child (its pid was reused).
self_and_ancestors <- function() {
  out <- list()
  h <- tryCatch(ps::ps_handle(), error = function(e) NULL)
  while (!is.null(h) && length(out) < 64L) {
    ct <- tryCatch(as.numeric(ps::ps_create_time(h)), error = function(e) NA_real_)
    if (is.na(ct) || (length(out) && ct > out[[length(out)]]$created)) break
    out[[length(out) + 1L]] <- list(pid = as.integer(ps::ps_pid(h)), created = ct)
    h <- tryCatch(ps::ps_parent(h), error = function(e) NULL)
  }
  out
}

# Is the process (pid, created) one of `mine` (this process and its ancestors)?
is_self_or_ancestor <- function(pid, created, mine = self_and_ancestors()) {
  pid <- suppressWarnings(as.integer(pid)); created <- suppressWarnings(as.numeric(created))
  if (length(pid) != 1L || is.na(pid) || length(created) != 1L || is.na(created)) return(FALSE)
  any(vapply(mine, function(p) identical(p$pid, pid) && abs(p$created - created) < 0.01, NA))
}

# Is the driver the state records running? Both driver_pid and a numeric driver_created must be recorded, and both must
# match a live process (round 1, I2: without a create time any live process with that pid would count).
driver_running <- function(st) {
  created <- st$driver_created
  is.numeric(created) && length(created) == 1L && !is.na(created) && pid_alive(st$driver_pid, created)
}

# Does the state's driver record name this process or one of its ancestors (the launcher Start-Process started)?
recorded_driver_is_me <- function(st, mine = self_and_ancestors()) is_self_or_ancestor(st$driver_pid, st$driver_created, mine)

# --- the detached launch ---------------------------------------------------------------------------------------------------

# logs\driver-<k>.out and logs\driver-<k>.err for the next launch: numbered, so a dead driver's output is never overwritten
# by the next one's (round 1, M8).
launch_log_paths <- function(run_id) {
  logs <- run_paths(run_id)$logs
  name <- function(k) native_file(logs, sprintf(c("driver-%d.out", "driver-%d.err"), k))
  k <- 1L
  while (any(file.exists(name(k)))) k <- k + 1L
  name(k)
}

# The detached driver's environment: child_env() plus RELAY_RUN_ID (so every process below the driver carries the run's
# mark, which stop and handover sweep for; round 1, M3), without the tree markers PROCESSX_* that this process may carry
# (a parent that kills its own marked tree would otherwise reach the detached driver; round 1, M10).
launch_env <- function(run_id) {
  env <- child_env(extra = c(RELAY_RUN_ID = run_id))
  env[!startsWith(toupper(names(env)), "PROCESSX_")]
}

# Start `Rscript relay.R drive <run>` detached from this process: a PowerShell Start-Process grandchild, hidden, with its
# output in logs\driver-<k>.out and .err (ruling T12.1; run_prog(cleanup_tree = FALSE), or the driver would die with this
# command). Every -ArgumentList element is quoted, so a space in a path does not split it. -PassThru prints the started
# process's id, and record_launched() writes it to the state before this returns (round 1, I1). Returns the pid (NA when it
# could not be identified); an error (fixed text; powershell's own stderr goes to logs\driver_errors.log) when PowerShell
# did not start it.
launch_detached <- function(run_id) {
  rscript <- relay_program("rscript")
  logs <- launch_log_paths(run_id)
  elements <- c(rscript[-1], file.path(relay_root(), "relay.R", fsep = "\\"), "drive", run_id)
  quoted <- paste(vapply(elements, function(x) ps_quote(paste0("\"", x, "\"")), ""), collapse = ",")
  command <- sprintf("$p = Start-Process -FilePath %s -ArgumentList %s -WindowStyle Hidden -PassThru -RedirectStandardOutput %s -RedirectStandardError %s; $p.Id",
                     ps_quote(rscript[1]), quoted, ps_quote(logs[1]), ps_quote(logs[2]))
  r <- run_prog("powershell", c("-NoProfile", "-NonInteractive", "-Command", command), wd = relay_root(),
                env = launch_env(run_id), timeout = 60, cleanup_tree = FALSE)
  if (isTRUE(r$timed_out) || !identical(r$status, 0L)) {
    driver_error_log(run_id, "launch_detached", simpleError(paste(r$stderr, collapse = " ")))
    log_event(run_id, "launch: the driver could not be started (message in logs/driver_errors.log)")
    stop("the driver could not be started (details in logs/driver_errors.log in the run folder)", call. = FALSE)
  }
  record_launched(run_id, r$stdout)
}

# Record the process Start-Process started (the last line of `stdout`: its id) as the run's driver, with its create time
# from ps, so that `status` shows it alive and `continue` refuses while it starts up. On this machine bin\x64\Rscript.exe
# is the R process itself, so the driver finds its own pid recorded; with a launcher above R it finds its parent
# (cmd_drive(), drive_loop()). When the id or the create time cannot be read within LAUNCH_PID_WAIT_S, or the process
# with that id does not carry this run's mark (RELAY_RUN_ID under this WORK folder, environ_of_run(); launch_env() sets it:
# a pid Windows reused after the started process died at once is not ours, Task 12 round 1, N2), nothing is recorded (a
# fixed line in the driver log) and the driver records itself once it runs. Returns the pid or NA.
record_launched <- function(run_id, stdout) {
  lines <- trimws(strsplit(gsub("\r", "", paste(stdout, collapse = "\n"), fixed = TRUE), "\n", fixed = TRUE)[[1]])
  lines <- lines[nzchar(lines)]
  pid <- if (length(lines) && grepl("^[0-9]{1,9}$", lines[length(lines)])) as.integer(lines[length(lines)]) else NA_integer_
  created <- NA_real_
  if (!is.na(pid)) {
    t0 <- proc.time()[["elapsed"]]
    repeat {
      # the create time and the environment from one handle, so both describe the same process
      created <- tryCatch({
        h <- ps::ps_handle(pid)
        if (isTRUE(environ_of_run(ps::ps_environ(h), run_id))) as.numeric(ps::ps_create_time(h)) else NA_real_
      }, error = function(e) NA_real_)
      if (!is.na(created) || proc.time()[["elapsed"]] - t0 > LAUNCH_PID_WAIT_S) break
      Sys.sleep(0.2)
    }
  }
  if (is.na(created)) {
    log_event(run_id, "launch: the started driver process could not be identified; it records itself when it runs")
    return(invisible(NA_integer_))
  }
  update_state(run_id, driver_pid = pid, driver_created = created)
  log_event(run_id, sprintf("launch: driver process %d started", pid))
  invisible(pid)
}

# launch_detached() after a last look at the recorded driver (ruling T12.w): never a second driver for one run. TRUE when it
# was started, FALSE (with a message) when a driver is running.
launch_driver <- function(run_id) {
  st <- read_state(run_id)
  if (driver_running(st)) {
    message("a driver for run ", run_id, " is running (pid ", shown_pid(st$driver_pid), "); not starting another")
    return(FALSE)
  }
  launch_detached(run_id)
  TRUE
}

# The detached driver's entry point (relay.R drive <run>): one line in the driver log naming the test-mode setting this
# process inherited; then a wait of up to DRIVER_CLAIM_WAIT_S for launch_detached() to record this process (or its
# launcher), so that the launcher's state write never crosses the driver's first one; then drive(), which refuses to run
# while another live process is recorded.
cmd_drive <- function(run_id) {
  log_event(run_id, sprintf("driver: process started (RELAY_TEST=%s)", Sys.getenv("RELAY_TEST")))
  mine <- self_and_ancestors()
  t0 <- proc.time()[["elapsed"]]
  repeat {
    st <- tryCatch(read_state(run_id), error = function(e) NULL)
    if (!is.null(st) && (!identical(st$status, "running") || recorded_driver_is_me(st, mine) || driver_running(st))) break
    if (proc.time()[["elapsed"]] - t0 > DRIVER_CLAIM_WAIT_S) break
    Sys.sleep(0.2)
  }
  drive(run_id)
  invisible(0L)
}

# --- start -------------------------------------------------------------------------------------------------------------------

# Validate the brief (problems are printed, exit status 2, nothing is created), make the run, start its driver detached,
# print the run id and folder and return at once.
cmd_start <- function(brief_path) {
  if (!is.character(brief_path) || length(brief_path) != 1L || is.na(brief_path)) return(refuse("usage: Rscript relay.R start <brief.md>"))
  problems <- tryCatch(validate_brief(read_brief(brief_path)), error = function(e) {
    "brief: the file could not be read as a brief (check the path; a brief is a UTF-8 text file)"
  })
  if (length(problems)) {
    message("the brief is not valid; no run was made:\n", paste0("  - ", problems, collapse = "\n"))
    return(invisible(2L))
  }
  id <- tryCatch(new_run(brief_path), error = function(e) NULL)
  if (is.null(id)) {
    message("the run could not be made (its folder could not be laid out); nothing was started")
    return(invisible(1L))
  }
  cat("run id: ", id, "\nrun folder: ", run_paths(id)$run, "\n", sep = "")
  command_guard(id, "start", function() {
    started <- tryCatch(launch_driver(id), error = function(e) {
      driver_error_log(id, "start: launch", e)
      NA
    })
    if (isTRUE(started)) return(invisible(0L))
    message("run ", id, " was made, but its driver could not be started (details in logs/driver_errors.log in the run folder). ",
            "Start it with Rscript relay.R continue ", id, ": the first continue stops it for a check (a driver_ended stop with ",
            "a briefing; nothing has run yet), the second starts it.")
    invisible(1L)
  })
}

# --- continue ----------------------------------------------------------------------------------------------------------------

# What `continue` writes to the state for a stopped run (read from the stop record, which drive() clears when it starts,
# ruling T12.x): list(fields = <named list for update_state()>, note = <text for the answer file or NULL>, answer = <the
# answer file this continue hands to Qwen, or NULL; cmd_continue() has the send gate scan it>), or
# list(msg = <why not>). A `carl` stop needs answers\answer-NN.md (NN = the stop's briefing number, as the briefing's
# continue block names it; without a recorded number, that of the newest NN-carl.md) or `note`, which writes it; then
# the answer is Qwen's next input and the next review's answer. When the stop record says what answers\ held at the stop,
# a file that was already there and has not changed (or was unreadable then) is refused as the answer (round 3, I1-b);
# without that record (it could not be stored) the file is taken as before.
# gate, harness, outside and ceiling resume the step (an answer file, if present, goes to Qwen too); outside first takes the
# fingerprints again, as the before-record and as the chain record (final review F1); a ceiling grants exactly one more of
# the exhausted item (ruling T12.2).
resume_plan <- function(run_id, st, note) {
  p <- run_paths(run_id)
  s <- st$stop
  if (!is.list(s) || !is.character(s$kind) || length(s$kind) != 1L) {
    return(list(msg = "the run is stopped but holds no stop record; nothing says why it stopped"))
  }
  n <- suppressWarnings(as.integer(s$n))
  if (identical(s$kind, "carl") && (length(n) != 1L || is.na(n))) {
    # A carl stop whose record never got a number (its briefing or the record of it failed): the newest carl briefing
    # names the question (final review M6).
    carl <- list.files(p$briefings, pattern = "^[0-9]+-carl\\.md$")
    if (length(carl)) n <- max(as.integer(sub("-carl\\.md$", "", carl)))
  }
  answer <- if (length(n) == 1L && !is.na(n)) native_file(p$answers, sprintf("answer-%02d.md", n))
  has_text <- function(f) !is.null(f) && file.exists(f) && !dir.exists(f) && any(nzchar(trimws(read_lines_lenient(f))))
  if (!is.null(note)) {
    if (is.null(answer)) return(list(msg = "the stop records no briefing number, so there is no answer file to write the note to"))
    if (has_text(answer)) return(list(msg = paste0("the answer file ", answer, " exists already; edit it and run continue without --note")))
  }
  have <- !is.null(note) || has_text(answer)
  answers <- as.character(st$answers_for_qwen)
  with_answer <- if (have) list(answers_for_qwen = unique(c(answers, answer))) else list()
  fields <- switch(s$kind,
    carl = {
      if (!have) {
        return(list(msg = paste0("the reviewer asked you a question: write your answer to ",
                                 if (is.null(answer)) "its answers\\answer-NN.md file" else answer,
                                 " (or pass --note \"<answer>\"), then run continue again")))
      }
      # The answer review reads this file as "Carl answered" (round 3, I1-b): with a record of what answers\ held at the
      # stop, a file that was already there and is unchanged (or was unreadable then) is not taken as Carl's answer.
      if (is.null(note) && !is.null(answer_at_stop(s, answer)) &&
          !answer_is_carls(s, answer, tryCatch(file_sha256(answer), error = function(e) NA_character_))) {
        return(list(msg = paste0("run ", run_id, ": the answer file ", answer, " was already there when the run stopped and ",
                                 "the relay cannot see that you changed it since, so it is not taken as your answer; read it, ",
                                 "write your own answer into it (or delete it and pass --note \"<answer>\"), then run continue again")))
      }
      c(list(pending_answer = answer), with_answer)
    },
    gate = , harness = with_answer,
    outside = {
      # Before it re-takes the record, the stop's labels are confirmed in the dialog (option A, Task 5b, amendment 3):
      # continue_outside_check() does not run for an outside stop, so the stop is asked about once.
      stop_names <- if (is.character(s$names)) s$names[s$names %in% names(OUTSIDE_GLOSS)] else character(0)
      text <- paste(c(paste0(stop_names, " (", unname(OUTSIDE_GLOSS[stop_names]), ")"),
                      "Has this been looked at, and should the run go on?"), collapse = "\n")
      if (!identical(ask_carl(run_id, paste0("llm-relay run ", run_id, ": continue"), text), "yes")) {
        return(list(msg = paste0("run ", run_id, ": nothing was restarted: you did not confirm the outside change(s) ",
                                 "in the dialog. Look at them, then run continue again.")))
      }
      fp <- outside_fingerprints(run_id)    # Carl has looked at the change: the new before-record and chain record (F1)
      c(list(fingerprints = fingerprint_record(fp), outside_chain = chain_of(fp$stop)), with_answer)
    },
    ceiling = {
      b <- st$bonus
      revise <- as.integer(b$revise); hours <- as.integer(b$hours)
      if (identical(s$what, "revisions")) revise <- revise + 1L
      else if (identical(s$what, "hours")) hours <- hours + 1L
      else return(list(msg = "the ceiling stop does not say which ceiling it was (revisions or hours)"))
      c(list(bonus = list(revise = revise, hours = hours)), with_answer)
    },
    return(list(msg = paste0("a stop of kind '", shown(s$kind, STOP_KINDS), "' cannot be continued"))))
  list(fields = fields, note = if (!is.null(note)) list(file = answer, text = note), answer = if (have) answer)
}

# The answer `continue` is about to hand to Qwen, scanned by the send gate first (follow-up 2026-11-02, Part 1):
# scan_answer() (gate.R). When it passed: list(fields), its sha added to `fields$answer_shas` and, when Carl wrote or
# changed the file while the run was stopped (answer_is_carls() against the stop record, round 2, I1) or this continue
# wrote it from --note (round 3), to
# `fields$carl_answers` (the record of what Carl continued with, the only source of what a fresh review is given as his;
# nothing else writes it: dry-run fix 6, round 1); otherwise also `note`, a line for Carl saying the file was already
# there. Else list(msg): the refusal text (the hit count and shape names, or the gate's fixed error; never the matched
# text), which names the file to edit.
answer_continue_check <- function(run_id, st, plan) {
  scan <- scan_answer(run_id, plan$answer)
  if (identical(scan$result, "pass")) {
    shas <- if (is.list(st$answer_shas)) st$answer_shas else list()
    shas[[plan$answer]] <- scan$sha
    # A file already there, unchanged, when the stop was recorded can be Qwen's shell's: it still goes to Qwen, but no
    # fresh reviewer is told it is Carl's (round 2, I1). An answer this continue wrote from --note is Carl's (round 3).
    if (is.null(plan$note) && !answer_is_carls(st$stop, plan$answer, scan$sha)) {
      at <- answer_at_stop(st$stop, plan$answer)
      log_event(run_id, sprintf("continue: the answer %s is not recorded as Carl's (%s)", answer_label(plan$answer),
                                if (is.null(at)) "no record of answers/ at the stop" else "there at the stop, unchanged or unreadable then"))
      # True per stop kind (round 3): a carl stop gets here only without a record (resume_plan() refuses the rest), and its
      # answer review reads the file as Carl's answer.
      why <- if (is.null(at)) "the relay has no record of what the answers folder held when the run stopped" else
        "it was already there when the run stopped and the relay cannot see that you changed it since"
      what <- if (identical(st$stop$kind, "carl")) {
        "the reviewer reads it as your answer now, but later fresh reviews are not given it as yours"
      } else "it goes to Qwen, but no reviewer is told it is yours"
      return(list(fields = c(plan$fields, list(answer_shas = shas)),
                  note = paste0("note: the answer file ", plan$answer, ": ", why, ", so ", what, "; if you did not write it, ",
                                "stop the run (Rscript relay.R stop ", run_id, ") and look at it")))
    }
    carl <- if (is.list(st$carl_answers)) st$carl_answers else list()
    carl[[plan$answer]] <- scan$sha
    return(list(fields = c(plan$fields, list(answer_shas = shas, carl_answers = carl))))
  }
  log_event(run_id, sprintf("continue: refused, the send gate did not pass the answer %s (%s)", answer_label(plan$answer),
                            if (identical(scan$result, "hit")) "hit" else "error"))
  list(msg = paste0("run ", run_id, ": nothing was restarted. Before your answer goes to Qwen, ", answer_scan_said(scan),
                    " in it. Edit the answer file ", plan$answer, " to remove or reword it, then run continue again",
                    if (!is.null(plan$note)) " (without --note: your --note text is kept in that file so that you can edit it)", "."))
}

# The refusal for a run whose recorded driver is alive (round 1, M9): a running run can be stopped; a stopped run's driver
# is still writing its briefing and ping (up to a minute) and ends by itself.
still_running_msg <- function(run_id, st) {
  if (identical(st$status, "running")) {
    return(paste0("the driver of run ", run_id, " is still running (pid ", shown_pid(st$driver_pid), "); stop it first ",
                  "(Rscript relay.R stop ", run_id, "), or wait until it stops"))
  }
  paste0("the driver of run ", run_id, " (pid ", shown_pid(st$driver_pid), ") is still finishing its stop (its briefing and ",
         "ping take up to a minute); run continue again once Rscript relay.R status ", run_id, " shows driver=not running")
}

# --- the outside world after a cut round (ruling T5.2 as amended in Task 12 round 1, I3) ---------------------------------

# Was the run cut in the middle of a round whose after-round outside-world comparison never ran? A run Carl stopped
# (`stopped_by_carl`) or one still `running` whose driver is dead, at a Qwen step or the takeover.
cut_round <- function(st) {
  isTRUE(st$status %in% c("running", "stopped_by_carl")) && isTRUE(st$step %in% c(names(DRIVER_QWEN_KINDS), "sonnet"))
}

CUT_ROUND_NOTE <- paste("The round at this step was cut short (you stopped it, or its driver ended) before the relay could",
                        "compare the outside world after it; `continue` compared it now. For this stop the relay repeats",
                        "the cut step, since that round never finished.")

# The stop-tier names that changed since the cut round's `before` record (state$fingerprints, taken when the round began).
# Warn-tier changes are added to the state's warnings, as after any round (outside_after()). A missing or unreadable
# record, or one holding a label the relay does not know (the record is in state.json, which Qwen's shell can write:
# final review M2), is the name `outside_record`; a comparison that cannot run is `outside_check` (its message goes to
# logs\driver_errors.log): both fail closed. The driver record (`driver_record`) is left out: the recorded driver is
# dead by now and a launch rewrites that record anyway (Task 12 round 1, N1). So is `run_state` (checks.R
# run_state_fields(); second final review A3): `relay stop` itself writes the status after the cut, so only run_control's
# files and fields are compared here. A takeover round's own stream and prompt
# file are left out of run_control as in its bracket (the record's `own`). Used by `continue` and `handover`. Any of
# run_control, outside_record or outside_check among the names voids the run's gate evidence and review naming
# (void_run_evidence(), final fix 2).
cut_round_changes <- function(run_id, st, what = "continue") {
  changed <- cut_round_compare(run_id, st, what)
  # A missing record or a comparison that could not run cannot show the run's records untouched: they are voided like a
  # run_control detection (which outside_after() voids itself; final fix 2, I-1c).
  if (any(changed %in% c("outside_record", "outside_check"))) {
    tryCatch(void_run_evidence(run_id), error = function(e) {
      driver_error_log(run_id, paste(what, ": voiding the run's records"), e)
      log_quiet(run_id, sprintf("%s: the run's gate records could not be voided (message in logs/driver_errors.log)", what))
    })
  }
  changed
}

cut_round_compare <- function(run_id, st, what) {
  rec <- st$fingerprints
  before_stop <- if (is.list(rec) && is.list(rec$stop)) unlist(rec$stop) else NULL
  before_warn <- if (is.list(rec) && is.list(rec$warn)) unlist(rec$warn) else character()
  known <- function(x) is.character(x) && !is.null(names(x)) && all(nzchar(names(x))) && all(names(x) %in% names(OUTSIDE_GLOSS))
  if (!is.character(before_stop) || !length(before_stop) || !known(before_stop) || (length(before_warn) && !known(before_warn))) {
    log_quiet(run_id, sprintf("%s: the outside-world record of the cut round is missing or not the relay's", what))
    return("outside_record")
  }
  before <- list(stop = before_stop, warn = before_warn)
  label <- sprintf("%s (cut short)", shown(st$step, DRIVER_STEPS))
  tryCatch({
    changed <- as.character(outside_after(run_id, before, label, own = own_call_label(rec$own),
                                          ignore = c("driver_record", "run_state"), accept_allow = FALSE))
    if (any(!changed %in% names(OUTSIDE_GLOSS))) changed <- unique(c(changed[changed %in% names(OUTSIDE_GLOSS)], "outside_record"))
    changed
  }, error = function(e) {
    driver_error_log(run_id, paste(what, ": outside check of the cut round"), e)
    log_quiet(run_id, sprintf("%s: the outside-world check of the cut round could not run (message in logs/driver_errors.log)", what))
    "outside_check"
  })
}

# The cut round changed something outside the workspace (or could not be checked): no driver is started. The run gets an
# `outside` stop that resumes the same step, with the names in its stop record, and its briefing through conclude() (the
# existing outside path: Carl checks, then `continue` takes the fingerprints again). Exit status 3.
cut_round_stop <- function(run_id, names) {
  path <- record_check_stop(run_id, names, "continue")
  message("run ", run_id, ": ",
          if ("driver_ended" %in% names) "its driver ended without a stop, so the relay checks before it goes on; " else
            "something outside the workspace changed during the round that was cut short (or could not be checked); ",
          "no driver was started. ",
          if (is.character(path) && length(path) == 1L) paste0("Read the briefing: ", path) else
            "Its briefing could not be written (see logs/driver.log in the run folder).")
  invisible(3L)
}

# The stop part of cut_round_stop(), shared with `relay stop` (fix round 3, G1): the run gets an `outside` stop resuming its
# step with `names` in the stop record, a driver-log line from `what` (continue, stop) and its briefing and ping through
# conclude(), whose note says why: DRIVER_ENDED_LAUNCH_NOTE or DRIVER_ENDED_NOTE for driver_ended, STOPPED_MID_RUN_NOTE
# for stopped_mid_run, else CUT_ROUND_NOTE. Returns the briefing's path (NULL when it could not be written).
record_check_stop <- function(run_id, names, what) {
  now <- read_state(run_id)
  stopped <- stop_state(now, "outside", now$step)
  stopped$stop$names <- names
  apply_state(run_id, now, stopped)
  at <- shown(now$step, DRIVER_STEPS)
  log_event(run_id, if ("stopped_mid_run" %in% names) sprintf("%s: Carl stopped the run while it was running, at step %s; outside stop", what, at) else
    if ("driver_ended" %in% names) sprintf("%s: the run's driver ended without a stop at step %s; outside stop, no driver started", what, at) else
      sprintf("%s: the round at step %s was cut short and the outside world changed; outside stop, no driver started", what, at))
  note <- if ("stopped_mid_run" %in% names) STOPPED_MID_RUN_NOTE else
    if ("driver_ended" %in% names) (if (last_launch_failed(run_id)) DRIVER_ENDED_LAUNCH_NOTE else DRIVER_ENDED_NOTE) else CUT_ROUND_NOTE
  conclude(run_id, step_out("outside_stop", names = names, note = note))
}

# A run whose status is `running` while its driver is dead (second final review E1): the driver never ends a run that way
# (it writes a stop on its own R errors), so it was killed, crashed, the machine restarted or its launch failed, and
# state.json may hold what Qwen's shell wrote after the last check (a `step` that switches the cut-round check off, a
# planted pending answer). The run's gate evidence, review naming and answer records are voided, and `continue` (and
# `relay stop`, fix round 3, G1) stops with the name driver_ended at any step, with what the outside world shows: the cut
# round's comparison at a Qwen step or the takeover, else the stop tier against the chain record (which Carl's continue of
# this stop takes again). Never resumed silently. `relay stop` of a run whose driver it found alive and ended gets the
# same handling under the name stopped_mid_run (G1: a stop Carl wrote must not lend trust to a step Qwen wrote).
# `relay handover` uses the same handling for a run that was running or whose live driver it ended (fix round 4 I1,
# round 5 N9); its briefing is then counts only.
CHECK_STOP_RECORDS <- paste("It has dropped its records of the checked packet, the last review and your earlier answers (later",
                            "fresh reviews are not told them as yours), and of any answer waiting for a review. Look at the run",
                            "before you continue, or hand it over.")
DRIVER_ENDED_NOTE <- paste("The run's driver ended without a stop, so the relay cannot show that the run's records and state are",
                           "its own.", CHECK_STOP_RECORDS)
# H2 (fix round 3): when the last relay entry in logs\driver_errors.log is a failed launch, the note names it.
DRIVER_ENDED_LAUNCH_NOTE <- paste("The run's driver ended without a stop: the last attempt to start it failed (its message is in",
                                  "logs/driver_errors.log in the run folder), so the run was left running with no driver and the",
                                  "relay cannot show that its records and state are its own.", CHECK_STOP_RECORDS)
STOPPED_MID_RUN_NOTE <- paste("You stopped the run while it was running, so the relay cannot show that the records and state the",
                              "round left are its own.", CHECK_STOP_RECORDS)

# Is the newest entry of logs\driver_errors.log a failed launch (driver_error_log()'s heading `== <time> start: launch` or
# `continue: launch`), with no `driver: started` line in the driver log newer than it (fix round 4, I2: a later crash of
# a driver that did start is not a failed launch)? Both logs start their lines with an ISO-8601 UTC time, compared as
# text. FALSE when there is no such file or it cannot be read.
last_launch_failed <- function(run_id) {
  p <- run_paths(run_id)
  heads <- tryCatch(grep("^== ", read_lines_lenient(native_file(p$logs, "driver_errors.log")), value = TRUE), error = function(e) character())
  if (!length(heads) || !grepl(" (start|continue): launch$", heads[length(heads)])) return(FALSE)
  failed_at <- sub("^== (\\S+) .*$", "\\1", heads[length(heads)])
  started <- tryCatch(grep("^\\S+ driver: started at step ", read_lines_lenient(p$driver_log), value = TRUE), error = function(e) character())
  !any(sub(" .*$", "", started) > failed_at)
}

# What `start` and `continue` say when the driver could not be started (H2): the run is left `running` with no driver, so
# the next continue gives it a driver_ended stop (dropping an answer that was waiting for a review), and the one after
# resumes it.
FAILED_LAUNCH_MSG <- paste("run %s: the state is set to running, but the driver could not be started (details in",
                           "logs/driver_errors.log in the run folder). The next continue stops the run for a check (a",
                           "driver_ended stop: the relay drops its records of the checked packet, the last review and your",
                           "answers, also one waiting for a review) and writes a briefing; the continue after that resumes it.")

driver_ended_changes <- function(run_id, st, name = "driver_ended", what = "continue") {
  changed <- if (cut_round(st)) cut_round_changes(run_id, st, what) else tryCatch(chain_changes(run_id, outside_stop_tier(run_id)), error = function(e) {
    driver_error_log(run_id, paste0(what, ": outside check after the driver ended"), e)
    "outside_check"
  })
  tryCatch(void_run_evidence(run_id), error = function(e) {
    driver_error_log(run_id, paste0(what, ": voiding the run's records"), e)
    log_quiet(run_id, sprintf("%s: the run's gate records could not be voided (message in logs/driver_errors.log)", what))
  })
  unique(c(as.character(changed), name))
}

# The outside check at `continue` (option A, Task 5b; design 6.7 as amended): for a `stopped` run whose stop kind is
# `carl`, `gate` or `ceiling` and whose stop record names no outside label, and for every `harness` stop, also one
# whose stop record names outside labels (P1, A'), the stop tier taken now against the chain record (final review F1):
# one outside_fingerprints() call. An error there, or a chain record that cannot be read, skips the check (one fixed
# driver-log line; the driver's own check decides). Nothing changed: empty result. A change that is only a silent
# allow-list verdict is accepted without a dialog (one printed line, the verdict's warning and log lines); anything
# else asks Carl once (ask_carl(): the changed labels with their glosses, for allow_list the appended rows with their
# paths when they are readable, else the removed-or-edited line, the fixed question). Yes: the record is re-taken from
# that one call (fields outside_chain and fingerprints), a printed line and one outside_warnings line. No or error:
# list(msg) (refused, nothing written). Any other case (an outside stop, another kind, a run that is not stopped):
# empty fields, no lines, no warning. No vouched path ever goes into fields, lines, warning, log or msg: the dialog
# box is the only place a path is shown.
continue_outside_check <- function(run_id, st) {
  empty <- list(fields = list(), lines = character(0), warning = character(0), log = character(0))
  s <- st$stop
  kind <- if (is.list(s) && is.character(s$kind) && length(s$kind) == 1L) s$kind else NULL
  stop_names <- if (is.list(s) && is.character(s$names)) s$names else character(0)
  applies <- identical(st$status, "stopped") &&
    (identical(kind, "harness") || (!is.null(kind) && kind %in% c("carl", "gate", "ceiling") && !length(stop_names)))
  if (!applies) return(empty)
  fp <- tryCatch(outside_fingerprints(run_id), error = function(e) {
    driver_error_log(run_id, "continue: outside check", e)
    NULL
  })
  changed <- if (is.null(fp)) "outside_record" else
    tryCatch(chain_changes(run_id, fp$stop), error = function(e) {
      driver_error_log(run_id, "continue: outside check", e)
      "outside_record"
    })
  if (is.null(fp) || "outside_record" %in% as.character(changed)) {
    log_event(run_id, "continue: outside check skipped (the chain record or the fingerprints could not be read; the driver's own check decides)")
    return(empty)
  }
  changed <- as.character(changed)
  if (!length(changed)) return(empty)
  verdict <- NULL
  if (identical(changed, "allow_list")) {
    verdict <- allow_list_verdict(run_id, st$outside_chain$allow_list)
    if (identical(verdict$kind, "silent")) {
      acc <- accept_allow_list(run_id, verdict, fp$stop, how = "gate", write = FALSE)
      return(list(fields = list(outside_chain = chain_of(fp$stop), fingerprints = fingerprint_record(fp)),
                  lines = paste0("continue: accepted ", as.integer(nrow(verdict$rows)), " new allow-list row(s) vouching the ",
                                 "file(s) the gate stopped on (rows ", paste(verdict$rows$line, collapse = ", "), ")"),
                  warning = acc$warning, log = acc$log_line))
    }
  }
  labels <- paste(changed, collapse = ", ")
  allow_text <- character(0)
  if ("allow_list" %in% changed) {
    if (is.null(verdict)) verdict <- allow_list_verdict(run_id, st$outside_chain$allow_list)
    allow_text <- if (is.null(verdict$rows) || !nrow(verdict$rows)) "allow_list: a row was removed or edited" else
      grep("^  row ", strsplit(allow_list_dialog_text(verdict), "\n", fixed = TRUE)[[1]], value = TRUE)
  }
  text <- paste(c(paste0(changed, " (", unname(OUTSIDE_GLOSS[changed]), ")"), allow_text,
                 "Did YOU make this change?",
                 "Yes: the run goes on. No: the run stays stopped for a look."), collapse = "\n")
  if (identical(ask_carl(run_id, paste0("llm-relay run ", run_id, ": continue"), text), "yes")) {
    return(list(fields = list(outside_chain = chain_of(fp$stop), fingerprints = fingerprint_record(fp)),
                lines = paste0("continue: you confirmed the changes to ", labels),
                warning = paste0(iso_now(), " confirmed by Carl at continue: ", labels),
                log = paste0("confirmed by Carl at continue: ", labels)))
  }
  list(msg = paste0("run ", run_id, ": nothing was restarted: ", labels, " changed outside the workspace while the run ",
                    "was stopped and you did not confirm it. Look at it, then run continue again."))
}

# Resume a run and start its driver again. Refused (exit status 2, nothing changed) when the run has ended (done, refused,
# handed_over) or its driver is running. A run still `running` whose driver died is never resumed: it gets an outside stop
# naming driver_ended (driver_ended_changes(); second final review E1), exit status 3, which Carl then continues. One Carl
# stopped (`stopped_by_carl`) resumes its recorded step, after the outside-world comparison its cut round owes
# (cut_round_changes(); a change stops the run instead, exit status 3); a `stopped` run as resume_plan() says. An answer that goes to Qwen is scanned by the send
# gate first (answer_continue_check()): a hit or a scan that cannot run refuses the continue (exit status 2, state
# unchanged; a --note file is kept so Carl can edit it). State changes go through update_state() in one write;
# `step` is left alone (the stop already holds the resume step) and so is `stop`, which drive() reads (a resumed
# plan-revision ceiling counts its revision there) and then clears. A driver is never started while one is running; one
# that appears after the first look leaves the written changes in place (exit status 3).
cmd_continue <- function(run_id, note = NULL) command_guard(run_id, "continue", function() {
  st <- command_state(run_id)
  if (is.null(st)) return(no_such_run(run_id))
  if (!is.null(note) && (!is.character(note) || length(note) != 1L || is.na(note) || !nzchar(trimws(note)))) {
    return(refuse("--note needs some text"))
  }
  if (st$status %in% COMMAND_ENDED_STATUSES) return(refuse("run ", run_id, " has ended (status ", st$status, "); there is nothing to continue"))
  if (driver_running(st)) return(refuse(still_running_msg(run_id, st)))
  plan <- if (identical(st$status, "stopped")) {
    tryCatch(resume_plan(run_id, st, note), error = function(e) {
      driver_error_log(run_id, "continue", e)
      list(msg = "the relay could not prepare the resume (details in logs/driver_errors.log in the run folder)")
    })
  } else if (st$status %in% c("running", "stopped_by_carl")) {
    if (!is.null(note)) list(msg = "--note answers a stop, and this run has none to answer") else list(fields = list(), note = NULL)
  } else {
    list(msg = paste0("a run with the status '", shown(st$status, RUN_STATUSES), "' cannot be continued"))
  }
  if (!is.null(plan$msg)) return(refuse(plan$msg))
  if (identical(st$status, "running")) return(cut_round_stop(run_id, driver_ended_changes(run_id, st)))   # E1: a dead driver
  if (cut_round(st)) {
    changed <- cut_round_changes(run_id, st)
    if (length(changed)) return(cut_round_stop(run_id, changed))
  }
  # The outside check for a stopped run (option A, Task 5b): after resume_plan() and the cut-round checks, before the
  # note file and the answer scan. A refusal writes nothing: no note file, no state change, no answer scan.
  chk <- if (identical(st$status, "stopped")) continue_outside_check(run_id, st) else NULL
  if (!is.null(chk) && !is.null(chk$msg)) return(refuse(chk$msg))
  if (!is.null(chk) && length(chk$fields)) plan$fields <- c(plan$fields, chk$fields)
  if (!is.null(chk) && length(chk$warning))
    plan$fields$outside_warnings <- c(as.character(st$outside_warnings), chk$warning)

  if (!is.null(plan$note)) write_lf(plan$note$text, plan$note$file)
  if (!is.null(plan$answer)) {
    checked <- answer_continue_check(run_id, st, plan)
    if (!is.null(checked$msg)) return(refuse(checked$msg))   # the state is unchanged; a --note file is kept
    plan$fields <- checked$fields
    if (!is.null(checked$note)) message(checked$note)
  }
  do.call(update_state, c(list(run_id, status = "running"), plan$fields))
  if (!is.null(chk) && length(chk$lines)) cat(chk$lines, "\n", sep = "")
  if (!is.null(chk) && length(chk$log)) log_event(run_id, chk$log)
  log_event(run_id, sprintf("continue: resumed at step %s (%s)", shown(st$step, DRIVER_STEPS),
                            if (identical(st$status, "stopped")) paste("after a", shown(st$stop$kind, STOP_KINDS), "stop") else
                              paste("status was", st$status)))
  started <- tryCatch(launch_driver(run_id), error = function(e) {
    driver_error_log(run_id, "continue: launch", e)
    NA
  })
  if (is.na(started)) {
    message(sprintf(FAILED_LAUNCH_MSG, run_id))
    return(invisible(1L))
  }
  if (!started) {
    message("run ", run_id, ": the answer and state changes above are kept, but no second driver was started ",
            "(see: Rscript relay.R status ", run_id, ")")
    return(invisible(3L))
  }
  cat("continuing run ", run_id, " at step ", shown(st$step, DRIVER_STEPS), "; the driver is starting (Rscript relay.R status ",
      run_id, ")\n", sep = "")
  invisible(0L)
})

# --- status ------------------------------------------------------------------------------------------------------------------

# The briefing Carl should read for this run: the stop's briefing, else a done run's; NA when there is none.
pending_briefing <- function(run_id, st) {
  b <- st$stop$briefing
  if (is.character(b) && length(b) == 1L && !is.na(b)) return(b)
  if (identical(st$status, "done")) {
    f <- list.files(run_paths(run_id)$briefings, pattern = "-done\\.md$", full.names = TRUE)
    if (length(f)) return(native_path(f[length(f)]))
  }
  NA_character_
}

# A briefing path as `status` prints it: "-" for none, the path when it is briefings\NN-<kind>.md of this run (a kind the
# relay writes), else "?" (round 1, M7).
shown_briefing <- function(run_id, b) {
  if (!is.character(b) || length(b) != 1L || is.na(b)) return("-")
  name <- basename(native_path(b))
  path <- native_file(run_paths(run_id)$briefings, name)
  ok <- grepl(paste0("^[0-9]+-(", paste(BRIEFING_KINDS, collapse = "|"), ")\\.md$"), name) &&
    identical(tolower(native_path(b)), tolower(path))
  if (ok) path else "?"
}

status_line <- function(run_id) {
  st <- command_state(run_id)
  if (is.null(st)) return(sprintf("%s  state unreadable (see the run folder)", run_id))
  alive <- driver_running(st)
  updated <- if (is.character(st$updated) && length(st$updated) == 1L && isTRUE(grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$", st$updated))) st$updated else "?"
  dead <- !alive && identical(st$status, "running")
  paste0(sprintf("%s  status=%s  step=%s  driver=%s  updated=%s  briefing=%s", run_id, shown(st$status, RUN_STATUSES),
                 shown(st$step, DRIVER_STEPS), if (alive) "running" else if (dead) "DEAD" else "not running",
                 updated, shown_briefing(run_id, pending_briefing(run_id, st))),
         if (dead) paste0("  ", DEAD_DRIVER_HINT))
}

# What `status` adds to a DEAD line (second final review E1): continue does not simply resume such a run.
DEAD_DRIVER_HINT <- "(the driver ended without a stop: continue stops the run for a check first, it does not resume it)"

# One line per run (only folders that hold a state.json, ruling T12.3), or the one run. Every value printed is the relay's
# own: a status, step, time or briefing path from the state only when it is one the relay writes ("?" otherwise); no log is
# read. `DEAD` marks a run whose status is `running` but whose driver is gone: `continue` gives it a driver_ended stop
# (DEAD_DRIVER_HINT, cmd_continue()).
cmd_status <- function(run_id = NULL) command_guard(run_id, "status", function() {
  if (!is.null(run_id)) {
    if (is.null(command_state(run_id))) return(no_such_run(run_id))
    cat(status_line(run_id), "\n", sep = "")
    return(invisible(0L))
  }
  ids <- list.files(work_root())
  ids <- ids[grepl(RUN_ID_PATTERN, ids) & file.exists(file.path(work_root(), ids, "state.json"))]
  if (!length(ids)) cat("no runs under ", work_root(), "\n", sep = "")
  for (id in ids) cat(status_line(id), "\n", sep = "")
  invisible(0L)
})

# --- stop and handover -------------------------------------------------------------------------------------------------------

# The handles of everything below `h`, children before their parents (ruling T12.4: ps, not taskkill).
process_descendants <- function(h) {
  out <- list()
  for (k in tryCatch(ps::ps_children(h), error = function(e) list())) out <- c(out, process_descendants(k), list(k))
  out
}

# A ps handle on the recorded driver, or NULL unless the process with that pid has the recorded create time (checked on
# the handle itself, so the pid cannot be reused between the check and the kill; round 1, I2).
recorded_driver_handle <- function(st) {
  if (!driver_running(st)) return(NULL)
  h <- tryCatch(ps::ps_handle(as.integer(st$driver_pid)), error = function(e) NULL)
  if (is.null(h)) return(NULL)
  created <- tryCatch(as.numeric(ps::ps_create_time(h)), error = function(e) NA_real_)
  if (is.na(created) || abs(created - as.numeric(st$driver_created)) >= 0.01) return(NULL)
  h
}

kill_handle <- function(h) try(ps::ps_kill(h), silent = TRUE)
handle_running <- function(h) isTRUE(tryCatch(ps::ps_is_running(h), error = function(e) FALSE))

# Does a process environment (from ps) carry this run's mark: RELAY_RUN_ID = `run_id`, under this WORK folder (RELAY_WORK,
# or its default under LOCALAPPDATA)? The folder makes a run id unique across test runs that use the same id.
environ_of_run <- function(env, run_id) {
  env <- unclass(env)
  val <- function(name) { i <- which(toupper(names(env)) == name); if (length(i)) unname(env[[i[1]]]) else "" }
  if (!identical(val("RELAY_RUN_ID"), run_id)) return(FALSE)
  work <- val("RELAY_WORK")
  if (!nzchar(work)) {
    lad <- val("LOCALAPPDATA")
    if (!nzchar(lad)) return(FALSE)
    work <- file.path(lad, "llm-relay-work")
  }
  canon <- function(x) sub("[\\\\/]+$", "", tolower(native_path(normalizePath(x, winslash = "\\", mustWork = FALSE))))
  identical(canon(work), canon(work_root()))
}

# The processes that carry this run's mark (round 1, M3), never one of `mine` (this process and its ancestors) and never
# one in `skip` (pids already killed). A process whose environment ps cannot read is skipped.
run_marked_processes <- function(run_id, mine, skip = integer()) {
  out <- list()
  for (pid in setdiff(ps::ps_pids(), skip)) {
    h <- tryCatch(ps::ps_handle(pid), error = function(e) NULL)
    if (is.null(h)) next
    created <- tryCatch(as.numeric(ps::ps_create_time(h)), error = function(e) NA_real_)
    if (is.na(created) || is_self_or_ancestor(pid, created, mine)) next
    env <- tryCatch(ps::ps_environ(h), error = function(e) NULL)
    if (!is.null(env) && environ_of_run(env, run_id)) out <- c(out, list(h))
  }
  out
}

# Kill the recorded driver and every process below it, children first, but only when pid and create time match what the
# state records (a reused pid is not ours). The driver is suspended first, so it cannot start a new child while its tree is
# killed. Then every other process carrying this run's mark (an orphan Qwen's shell left, a child started between the
# listing and the kill) is killed too. Never this process or one of its ancestors: a driver that is the caller or above it
# (the command was run from inside the run) gives `inside = TRUE` and nothing is killed (round 1, M1). Waits up to
# KILL_WAIT_S for all of them to be gone; when they are not, a driver still alive is resumed (round 1, M2: a suspended
# driver would hold the claude lock). list(inside, found, n_below, n_swept, gone, resumed).
kill_driver_tree <- function(run_id, st) {
  mine <- self_and_ancestors()
  h <- recorded_driver_handle(st)
  if (!is.null(h) && is_self_or_ancestor(st$driver_pid, st$driver_created, mine)) {
    return(list(inside = TRUE, found = TRUE, n_below = 0L, n_swept = 0L, gone = FALSE, resumed = FALSE))
  }
  below <- list()
  if (!is.null(h)) {
    try(ps::ps_suspend(h), silent = TRUE)
    below <- process_descendants(h)
    for (k in below) kill_handle(k)
    kill_handle(h)
  }
  tree <- c(below, if (!is.null(h)) list(h))
  swept <- run_marked_processes(run_id, mine, skip = vapply(tree, function(x) as.integer(ps::ps_pid(x)), 1L))
  for (k in swept) kill_handle(k)
  all <- c(tree, swept)
  t0 <- proc.time()[["elapsed"]]
  repeat {
    running <- any(vapply(all, handle_running, NA))
    if (!running || proc.time()[["elapsed"]] - t0 > KILL_WAIT_S) break
    Sys.sleep(0.1)
  }
  resumed <- FALSE
  if (running && !is.null(h) && handle_running(h)) resumed <- !inherits(try(ps::ps_resume(h), silent = TRUE), "try-error")
  list(inside = FALSE, found = !is.null(h), n_below = length(below), n_swept = length(swept), gone = !running, resumed = resumed)
}

INSIDE_MSG <- "this command runs inside the run's own driver (its process or one of its parents); run it from your own terminal"

kill_summary <- function(k) {
  paste0(if (k$found) sprintf("the driver and %d process(es) below it ended", k$n_below) else "no driver was running",
         if (k$n_swept > 0L) sprintf("; %d other process(es) of the run ended", k$n_swept) else "")
}

kill_failed_msg <- function(run_id, k, unchanged) {
  paste0("the driver of run ", run_id, " (or a process of the run) did not end",
         if (k$resumed) "; the driver was resumed and goes on" else "", "; ", unchanged)
}

# Kill the driver tree, then record the stop as a stop for a check (fix round 3, G1): the run's gate evidence, review
# naming and answer records are voided and the run gets an `outside` stop with a briefing and a ping (record_check_stop()),
# named stopped_mid_run when a live recorded driver was ended, driver_ended when none was found alive, with what the
# outside world shows (driver_ended_changes()). So `continue` never resumes a step Qwen's shell may have written with a
# planted answer it would review as Carl's. Refused unless the status is `running` (a stopped run has no driver; its stop
# record stays). The state is written only after the processes are gone. Exit status 0 when stopped.
cmd_stop <- function(run_id) command_guard(run_id, "stop", function() {
  st <- command_state(run_id)
  if (is.null(st)) return(no_such_run(run_id))
  if (!identical(st$status, "running")) {
    return(refuse("run ", run_id, " is not running (status ", shown(st$status, RUN_STATUSES), "); there is nothing to stop"))
  }
  k <- kill_driver_tree(run_id, st)
  if (k$inside) return(refuse(INSIDE_MSG))
  if (!k$gone) {
    message(kill_failed_msg(run_id, k, "the run's status is unchanged"))
    return(invisible(1L))
  }
  log_event(run_id, sprintf("stop: stopped by Carl (%s)", kill_summary(k)))
  names <- driver_ended_changes(run_id, st, name = if (isTRUE(k$found)) "stopped_mid_run" else "driver_ended", what = "stop")
  path <- record_check_stop(run_id, names, "stop")
  cat("run ", run_id, " stopped (", kill_summary(k), "). The relay checks the run before it goes on; ",
      if (is.character(path) && length(path) == 1L) paste0("read the briefing: ", path) else
        "its briefing could not be written (see logs/driver.log in the run folder)",
      "\n", sep = "")
  invisible(0L)
})

# --- vouch (option A, Task 5a) -------------------------------------------------------------------------------------------------

# Vouch for a run stopped by the send gate: through the data guard's own vouch script (program `vouch`, whose dialog
# Carl answers), it vouches exactly the hit files a vouch can clear, and prints one line of counts and no path. A hit
# file is a target when its resolved path (a tree-scan hit is relative to the run's review\ folder, a packet-scan hit
# absolute) lies inside the run folder (case-insensitive, either slash), the file exists, and file_sha256(F) or the
# sha256 of crlf_to_lf(<bytes of F>) is in stop$gate_shas; two hits on one file give one vouch. After each call the
# state allow list is read again: the vouch counts as added when a line appended since just before the call carries
# one of the file's two shas as its first field; otherwise it counts as not added (Carl declined in the guard's
# dialog, or the guard's isVouched() accepted a path vouched at older content and added no row). The guard's output is
# never printed or logged (it can name the path); no state field is changed. Refused (2, nothing was vouched) for
# any other status or stop kind, or when the gate's hits cannot be read.
cmd_vouch <- function(run_id) command_guard(run_id, "vouch", function() {
  st <- command_state(run_id)
  if (is.null(st)) return(no_such_run(run_id))
  if (!identical(st$status, "stopped") || !identical(st$stop$kind, "gate")) {
    return(refuse("run ", run_id, ": relay.R vouch works only on a run stopped by the send gate (status ",
                  shown(st$status, RUN_STATUSES), ", stop ", shown(st$stop$kind, STOP_KINDS), "); nothing was vouched"))
  }
  hits <- last_gate_hits(run_id)
  if (is.null(hits)) return(refuse("run ", run_id, ": the gate's hits cannot be read; nothing was vouched"))
  p <- run_paths(run_id)
  shas <- as.character(st$stop$gate_shas)
  canon <- function(x) tolower(sub("/+$", "", normalizePath(x, winslash = "/", mustWork = FALSE)))
  run_dir <- canon(p$run)
  # A tree-scan hit is relative to the run's review\ folder, a packet-scan hit absolute.
  resolve <- function(f) if (is_absolute_path(f)) native_path(f) else native_path(file.path(p$review, f))
  target <- character()    # the target files, native paths, one per distinct file
  seen <- character()      # the canon forms already counted, target or not
  for (f in hits$file) {
    path <- resolve(f)
    c1 <- canon(path)
    if (c1 %in% seen) next
    seen <- c(seen, c1)
    ok <- startsWith(c1, paste0(run_dir, "/")) && file.exists(path) && !dir.exists(path)
    if (ok) {
      s <- c(file_sha256(path), sha256_of_raw(crlf_to_lf(readBin(path, "raw", file.size(path)))))
      ok <- any(s %in% shas)
    }
    if (ok) target <- c(target, path)
  }
  allow <- file.path(state_root(), "guard", ALLOW_LIST_FILE_NAME)
  added <- 0L; not_added <- 0L
  for (path in target) {
    before <- if (file.exists(allow)) length(readLines(allow, warn = FALSE, encoding = "UTF-8")) else 0L
    run_prog("vouch", path, wd = p$run)   # no timeout: Carl answers the guard's dialog; its output is never echoed
    after <- if (file.exists(allow)) readLines(allow, warn = FALSE, encoding = "UTF-8") else character()
    appended <- if (length(after) > before) after[(before + 1L):length(after)] else character()
    s <- c(file_sha256(path), sha256_of_raw(crlf_to_lf(readBin(path, "raw", file.size(path)))))
    firsts <- vapply(strsplit(sub("\r$", "", appended), "\t", fixed = TRUE), function(x) if (length(x)) x[1] else "", "")
    if (any(firsts %in% s)) added <- added + 1L else not_added <- not_added + 1L
  }
  cat("vouch: ", added, " of ", length(target), " file(s) vouched; ", not_added,
      " not added by the guard (you declined in its dialog, or an older version of the file was vouched at the same ",
      "path: a known guard bug, fixed in the next task); ",
      length(seen) - length(target), " hit(s) a vouch cannot clear (lines added in the diff, or a file name)\n", sep = "")
  invisible(0L)
})

# --- take ----------------------------------------------------------------------------------------------------------------------

# Put the work the last Opus review approved on a new branch relay/<run id> in the brief's repo, as one commit on the run's
# base commit (take_branch(), workspace.R), and print the branch and the merge command; never merge. Carl runs it himself:
# his decision of 2026-11-13 lifts "never write to the source repos" for this command only; the driver and every automatic
# step still never write there. Refused (exit status 2, one line, nothing written) unless the run is done, brief.md still
# has the sha recorded at the start (it names the repo), its last review (in the run's logs folder, not voided by a
# run_control detection) says approved, the clone holds exactly the tree that review saw (clone_changes(), dry-run fix 4:
# an edit made after it must go through a review first), the source repo has its own user.name and user.email (the
# commit's author and committer, round 1, M6), and neither the branch, a branch `relay`, nor a branch below the new one
# exists (round 1, M3); take_branch() itself refuses a changed path that is a link, a submodule, or filtered at base.
# With push_dirs set, the changed paths outside them stay at base on the branch (round 1, I3) and the output says how many;
# so do stray files, which the review packet only named (second final review B2). When the approving review left Minor
# points open, the output says how many (TAKE_MINOR_SENTENCE, counts only; second final review C3).
TAKE_MINOR_SENTENCE <- "The last review approved the work with %d Minor point(s) open; the done briefing lists them."
cmd_take <- function(run_id) command_guard(run_id, "take", function() {
  st <- command_state(run_id)
  if (is.null(st)) return(no_such_run(run_id))
  p <- run_paths(run_id)
  if (!identical(st$status, "done")) {
    return(refuse("run ", run_id, " is not done (status ", shown(st$status, RUN_STATUSES), "); only a finished run's approved work can be taken"))
  }
  if (!identical(tryCatch(file_sha256(p$brief), error = function(e) NA_character_), st$brief_sha)) {
    return(refuse("run ", run_id, ": brief.md changed since the run started, so the relay cannot trust the repository it names; nothing was taken"))
  }
  review <- last_review_file(run_id, st)
  parsed <- if (is.null(review) || review_voided(st)) NULL else parse_review(read_lines_lenient(review))
  verdict <- if (is.null(parsed)) NA_character_ else parsed$verdict
  reviewed <- st$last_review_commit
  if (!identical(verdict, "approved") || !is.character(reviewed) || length(reviewed) != 1L || !grepl("^[0-9a-f]{40}$", reviewed)) {
    return(refuse("run ", run_id, ": its last review did not approve the work (or the relay cannot show which review was last); nothing was taken"))
  }
  changed <- clone_changes(run_id, reviewed)
  if (length(changed)) {
    return(refuse(sprintf("run %s: %d file(s) in the relay's clone changed after the last review, which did not see them; nothing was taken (an edit must go through a review first)",
                          run_id, length(changed))))
  }
  repo <- read_brief(p$brief)$fields$repo
  branch <- paste0("relay/", run_id)
  identity <- source_identity(repo)
  if (anyNA(identity)) {
    return(refuse("run ", run_id, ": the repository ", repo, " has no user.name and user.email set for its commits (git config); nothing was taken"))
  }
  if (source_branch_exists(repo, branch)) return(refuse("the branch ", branch, " exists already in ", repo, "; nothing was taken"))
  if (source_branch_exists(repo, "relay")) {
    return(refuse("a branch named relay exists in ", repo, ", so the branch ", branch, " cannot be created next to it; nothing was taken"))
  }
  if (length(source_branches_below(repo, branch))) {
    return(refuse("branches below ", branch, " exist in ", repo, ", so that branch cannot be created; nothing was taken"))
  }
  taken <- take_branch(run_id, repo, branch, reviewed, basename(review), identity)
  if (!is.null(taken$refuse)) return(refuse("run ", run_id, ": ", taken$refuse, "; nothing was taken"))
  short <- substr(taken$commit, 1L, 12L)
  log_event(run_id, sprintf("take: branch %s created in the source repository (commit %s)", branch, short))
  cat("run ", run_id, ": the approved work is on the new branch ", branch, " in ", repo, " (one commit, ", short,
      ", on the run's base commit; nothing else in the repository was changed).\n",
      if (taken$outside > 0L) paste0(sprintf(TAKE_OUTSIDE_SENTENCE, taken$outside), "\n"),
      if (taken$stray > 0L) paste0(sprintf(TAKE_STRAY_SENTENCE, taken$stray), "\n"),
      if (length(parsed$minor)) paste0(sprintf(TAKE_MINOR_SENTENCE, length(parsed$minor)), "\n"),
      "To take it, run in that repository: git merge ", branch, "\n", sep = "")
  invisible(0L)
})

# A handover leaves brief.md out of its starting prompt when the pending stop says Qwen's shell may have changed it: a stop
# whose recorded names include run_control, outside_record or outside_check (UNTRUSTED_RUN_NAMES), or an outside stop whose
# names are not recorded (round 1, M5).
handover_untrusted <- function(stop) {
  if (!is.list(stop)) return(FALSE)
  if (identical(stop$kind, "outside") && !is.character(stop$names)) return(TRUE)
  any(stop$names %in% UNTRUSTED_RUN_NAMES)
}

# End the relay's part (ruling T12.z): kill the driver tree; for a run that was `running`, or whose live recorded driver
# the kill ended, compare the outside world and void the run's records as `relay stop` does (driver_ended_changes(), names
# stopped_mid_run or driver_ended: fix round 4 I1, round 5 N9); for a run Carl stopped mid-round (`stopped_by_carl`),
# compare the outside world for that cut round (cut_round_changes(), final review I2). The names reach the briefing, and
# run_control, outside_record, outside_check, driver_ended or stopped_mid_run among them leave brief.md out and force
# counts only. Then set the state (status handed_over, stop kind handover, step unchanged) and conclude() writes the
# handover briefing (snapshot, gated_review_tree(), briefing; a failed briefing still pings). After a gate stop, a last
# gate run that did not pass, or a pending stop or names like those above (or no usable record) the briefing is counts
# only and names no packet file or review (ruling T12.4; final fix 2); both are read from the state and gate.tsv as they
# are after the kill (round 1, M4). Refused when the run has ended.
cmd_handover <- function(run_id) command_guard(run_id, "handover", function() {
  st <- command_state(run_id)
  if (is.null(st)) return(no_such_run(run_id))
  if (st$status %in% COMMAND_ENDED_STATUSES) return(refuse("run ", run_id, " has ended (status ", st$status, "); there is nothing to hand over"))
  k <- kill_driver_tree(run_id, st)
  if (k$inside) return(refuse(INSIDE_MSG))
  if (!k$gone) {
    message(kill_failed_msg(run_id, k, "the run was not handed over"))
    return(invisible(1L))
  }
  now <- read_state(run_id)
  # A running run (driver alive or already dead), and any run whose live recorded driver this handover ended whatever the
  # status says (round 5, N9: Qwen's shell can write a stopped status while its driver lives), gets the void-and-check
  # handling of `relay stop` (fix round 4, I1; G1):
  # driver_ended_changes() compares the outside world and voids the run's records, and the name (stopped_mid_run or
  # driver_ended) is untrusted, so the briefing gives counts only and names no review, packet copy or brief.md (a step
  # Qwen's shell wrote must not let a file it wrote pass as the last Opus review). A round Carl stopped before
  # (`stopped_by_carl`) never had its after-round comparison: it runs here, after the kill, as `continue` would (final
  # review, Opus I2). The names go into the briefing.
  names <- if (identical(st$status, "running") || isTRUE(k$found)) {
    driver_ended_changes(run_id, now, name = if (isTRUE(k$found)) "stopped_mid_run" else "driver_ended", what = "handover")
  } else if (cut_round(st)) cut_round_changes(run_id, now, what = "handover") else character()
  now <- read_state(run_id)
  untrusted <- handover_untrusted(now$stop) || any(names %in% UNTRUSTED_RUN_NAMES)
  # Counts only after a gate stop, a last gate run that did not pass (read before conclude() adds its own), or records
  # Qwen's shell may have changed: run_control in the pending stop or the cut round (A5 counts A3; final fix 2, I-1b).
  after_gate <- identical(now$stop$kind, "gate") || last_gate_failed(run_id) || untrusted
  apply_state(run_id, now, end_state(now, "handed_over", "handover"))
  log_event(run_id, "handover: the run is handed over by Carl")
  path <- conclude(run_id, step_out("handover", after_gate = after_gate, untrusted_brief = untrusted,
                                    names = if (length(names)) names))
  if (is.character(path) && length(path) == 1L) {
    cat("run ", run_id, " handed over; the briefing: ", path, "\n", sep = "")
  } else {
    message("run ", run_id, " is handed over, but its briefing could not be written (see logs/driver.log in the run folder)")
  }
  invisible(0L)
})
