# Briefings, handovers and the ping: what the relay writes (and sends to Carl's phone) when it stops and needs him.
# A briefing is a file in briefings\NN-<kind>.md, in plain language (spec 6.9): a recap, the question or decision, the
# options, what the relay does after the answer, then (for the kinds a Claude session may take up) a continue block with
# a ready-to-paste starting prompt for a fresh Opus session. Carl reads it, and its starting prompt hands it to a Claude
# session, so a briefing is held to the same rules as a review packet (rulings R1-R3, T9.2, T10.1-T10.3):
#   - for a governed source (state$push_dirs set), changed paths outside push_dirs are only counted, through the
#     same helper the packet uses (outside_push_dirs() and diff_text(hide = ));
#   - a starting prompt never points a Claude session at ws\.relay\ (Qwen's own files, unreadable to a Claude session in
#     a governed source); it names the gated copies in packet\ (PLAN.md, REPORT.md, DIFF.txt), the review in logs\, the
#     brief and the newest spec;
#   - GATE EVIDENCE (ruling G): a briefing names a file only when the relay can show that exactly that content was gated
#     and passed. state$packet_gated (the gate's shas of packet\, written at a pass of gate_packet()) must match every
#     file now in packet\, or no packet\ path is named; state$tree_gated_head (the review repo's HEAD at a pass of
#     gate_review_tree()) must equal the current HEAD, or the diff stat gives counts only. Both are cleared before each
#     gate run (review.R: gated_review_tree(), gated_packet()), so a hit, an error or an R error leaves them empty.
#     gate.tsv is not read to decide this. Absence of evidence means "not gated";
#   - no briefing quotes gate error text, scanner stderr, a hit file or an R condition message: the cause is a fixed
#     message at most;
#   - paths in continue blocks and starting prompts use "/".

STOP_KINDS <- c("carl", "gate", "refused", "outside", "ceiling", "harness", "takeover_failed")
BRIEFING_KINDS <- c(STOP_KINDS, "handover", "done")
# The kinds a Claude session may take up (relay continue); handover and takeover_failed end the relay's part instead.
BRIEFING_CONTINUE_KINDS <- c("carl", "ceiling", "harness", "outside")
BRIEFING_CAUSES <- c("anyway", "relay")   # decision 12: would have happened anyway / caused by the relay
# Line 5 of a briefing, under its machine-read `Cause:` line: what the cause means for the measurement, for Carl.
BRIEFING_CAUSE_GLOSS <- c(
  anyway = paste("(anyway: this question would have come up working with Claude alone; the discussion is logged, and only an",
                 "estimate of its re-reading of the run's files counts against the relay.)"),
  relay = "(relay: the relay caused this stop; the discussion counts against the relay.)")
PING_KINDS <- c(STOP_KINDS, "handover", "done")
PING_TIMEOUT_S <- 60
# Stand for the takeover prompt's list of files to read (one line each in a handover or takeover_failed body), filled in
# by write_briefing() with prompt_read_lines(), so that its `untrusted_brief` reaches that list too (review of Task 11,
# round 1, M6). The second form forces the counts-only form (the body was built with after_gate = TRUE).
BRIEFING_READ <- "@@BRIEFING_READ@@"
BRIEFING_READ_AFTER_GATE <- "@@BRIEFING_READ_AFTER_GATE@@"
# What each outside-world check name means, in words Carl can use (the names are the relay's own labels, never paths).
OUTSIDE_GLOSS <- c(
  guard = "the llm-relay's data guard folder", oc_config = "the opencode configuration file",
  agents = "the opencode AGENTS.md file", oc_tree = "the opencode configuration folder",
  egress_policy = "your Claude egress policy file", claude_settings = "your Claude Code settings file",
  claude_hooks = "your Claude Code hooks folder", claude_md = "your global CLAUDE.md file",
  claude_skills = "your Claude Code skills folder", claude_agents = "your Claude Code agents folder",
  claude_commands = "your Claude Code commands folder", allow_list = "the data guard's allow list",
  relay_code = "the relay's own code",
  run_control = "this run's own control files (the brief, the base manifest, the saved ground rules, the checked packet, the reviews, fixed state fields and the gate records)",
  run_state = "this run's own state record (state.json: its step, status, counters, ceilings, flags and the answers listed for Qwen); a change during a round means the relay may now act on values it did not write",
  driver_record = "the run's record of which process is its driver",
  git_global = "your global git configuration (~/.gitconfig)", git_xdg = "your git configuration in ~/.config/git/config",
  git_system = "Git for Windows' system configuration (etc/gitconfig)",
  claude_json_allow = "the allow rules in your ~/.claude.json or ~/.claude/.config.json project entries",
  rlib = "your R library", src_status = "the source repository's git status", oc_temp = "opencode's temporary folder",
  claude_plugins = "your Claude Code plugins folder", r_profile = "your R startup file (~/.Rprofile)",
  r_environ = "your R environment file (~/.Renviron)", bashrc = "your bash startup file (~/.bashrc)",
  bash_profile = "your bash login file (~/.bash_profile)", ps_profile = "your PowerShell profile files",
  # Not fingerprints: what `continue` reports when a round that was cut short cannot be compared (Task 12 round 1, I3).
  outside_record = "the outside-world record before this round is missing",
  outside_check = "the relay could not compare the outside world with how it was before this round",
  # Not a fingerprint: what `continue` reports for a run whose driver died (second final review E1).
  driver_ended = "the run's driver ended without a stop (killed, crashed, the machine restarted or it could not be started); the relay cannot show that its records and state are its own",
  # Not a fingerprint: what `relay stop` reports when it ended a live driver (fix round 3, G1).
  stopped_mid_run = "Carl stopped the run while it was running; the relay cannot show that its records and state are its own"
)
# Outside-world names that mean the run's own control files (brief.md, packet\, the reviews, the gate records in state)
# may have been changed by Qwen's shell, or cannot be shown not to have been: a briefing then leaves brief.md out and
# gives counts only, naming no packet file (final review, Fable F2 and Opus I2).
UNTRUSTED_RUN_NAMES <- c("run_control", "outside_record", "outside_check", "driver_ended", "stopped_mid_run")
# The done briefing's first line when the run reached done without an approving last review (second final review F2).
DONE_NOT_APPROVED_SENTENCE <- paste("The run reached its end without an approving review: the last review the relay can show did not",
                                    "approve the work (or there is none), so `relay take` will refuse it.")
# Why a takeover failed, in the relay's own words (briefing_body(reason =)).
TAKEOVER_FAILED_REASONS <- c(
  no_result = "the Sonnet takeover did not finish (no usable result).",
  empty_diff = "the Sonnet takeover changed nothing.",
  not_approved = "the Opus review after the Sonnet takeover did not approve the result."
)
STEP_GLOSS <- c(
  gate_ws = "preparing the workspace and checking it may be sent to Claude", plan = "Qwen writing the plan",
  plan_review = "Opus reviewing the plan", implement = "Qwen writing the code", review = "Opus reviewing the code",
  fix = "Qwen fixing the review findings", plan_revise = "Qwen revising the plan",
  sonnet = "Sonnet taking over after two fix rounds", review_after_sonnet = "Opus reviewing Sonnet's work", done = "finished"
)

# --- small helpers ----------------------------------------------------------------------------------------------------

slash_path <- function(x) gsub("\\", "/", x, fixed = TRUE)

# One PowerShell single-quoted string. PowerShell also reads the typographic single quotes (U+2018, U+2019, U+201A,
# U+201B) as quotes, so each of them is doubled like an ASCII one.
ps_quote <- function(x) {
  quotes <- paste0("(['", intToUtf8(c(0x2018, 0x2019, 0x201A, 0x201B)), "])")
  paste0("'", gsub(quotes, "\\1\\1", x, perl = TRUE), "'")
}

# `path` as it is written into a command Carl pastes into PowerShell: unquoted when it holds only plain characters.
ps_arg <- function(path) if (grepl("^[A-Za-z0-9_./:-]+$", path)) path else ps_quote(path)

briefing_path <- function(run_id, n, kind) native_file(run_paths(run_id)$briefings, sprintf("%02d-%s.md", n, kind))

# Is the review repo's current HEAD the one gate_review_tree() last passed (state$tree_gated_head, ruling G)? Then the
# names of the files changed up to it were scanned and are clean. FALSE without that evidence, or when HEAD moved.
tree_gated_now <- function(st, head) {
  g <- st$tree_gated_head
  is.character(g) && length(g) == 1L && !is.na(g) && identical(g, head)
}

# Is every file now in packet\ exactly what gate_packet() last passed (state$packet_gated, ruling G)? Listed from disk:
# a file that is not in the record, a changed file, a subfolder, an empty folder or no record at all is FALSE.
packet_gated_ok <- function(run_id, st) {
  g <- unlist(st$packet_gated)
  if (!length(g) || is.null(names(g))) return(FALSE)
  p <- run_paths(run_id)
  disk <- list.files(p$packet, all.files = TRUE, no.. = TRUE)
  if (!length(disk)) return(FALSE)
  key <- function(x) tolower(native_path(x))
  full <- native_file(p$packet, disk)
  at <- match(key(full), key(names(g)))
  if (anyNA(at)) return(FALSE)
  now <- vapply(full, function(f) tryCatch(file_sha256(f), error = function(e) NA_character_), "", USE.NAMES = FALSE)
  all(!is.na(now) & now == unname(g[at]))
}

# Is `f` one path inside the run's logs folder (compared after normalizing, case-insensitively)? The one check for a
# review path read from state (last_review_file(), write_packet()).
inside_logs <- function(run_id, f) {
  if (!is.character(f) || length(f) != 1L || is.na(f)) return(FALSE)
  logs <- tolower(normalizePath(run_paths(run_id)$logs, winslash = "/", mustWork = FALSE))
  startsWith(tolower(normalizePath(f, winslash = "/", mustWork = FALSE)), paste0(logs, "/"))
}

# The last review's file when state holds one inside the run's logs folder and it exists, else NULL.
last_review_file <- function(run_id, st) {
  f <- st$last_review
  if (!inside_logs(run_id, f) || !file.exists(f)) return(NULL)
  f
}

# The last review's file as a briefing may name it (final fix 2, I-1a): last_review_file() only when the briefing gives
# more than counts (`after_gate` FALSE), trusts the run's records (`untrusted_brief` FALSE) and the review is not voided
# by a run_control detection (review_voided(), checks.R); else NULL. The run flow itself (a fix round's findings, the
# re-review's PREVIOUS_REVIEW.md) keeps using last_review_file().
named_review_file <- function(run_id, st, after_gate = FALSE, untrusted_brief = FALSE) {
  if (isTRUE(after_gate) || isTRUE(untrusted_brief) || review_voided(st)) return(NULL)
  last_review_file(run_id, st)
}

# The next spec file's number: the newest spec's version plus one.
next_spec_version <- function(run_id) as.integer(sub("^spec-v([0-9]+)\\.md$", "\\1", basename(newest_spec(run_id)))) + 1L

# The files a starting prompt names, as "- <path> (<what>)" lines with "/" separators: this briefing, the brief (only
# while brief.md still has the sha recorded at the start and `untrusted_brief` is FALSE; otherwise the gated copy
# packet\BRIEF.md, if there is evidence for it), the newest spec, the gated copies in packet\ that exist (only with gate
# evidence for the whole folder, ruling G, and not when `after_gate` forces counts only), then the last review (only as
# named_review_file() allows: not with `after_gate` or `untrusted_brief`, nor while voided).
prompt_read_lines <- function(run_id, briefing, after_gate, untrusted_brief = FALSE) {
  p <- run_paths(run_id); st <- read_state(run_id)
  item <- function(path, what) paste0("- ", slash_path(path), " (", what, ")")
  gated <- !isTRUE(after_gate) && packet_gated_ok(run_id, st)
  copy <- function(name, what) if (gated && file.exists(file.path(p$packet, name))) item(file.path(p$packet, name), what)
  brief_ok <- !isTRUE(untrusted_brief) && identical(tryCatch(file_sha256(p$brief), error = function(e) NA_character_), st$brief_sha)
  review <- named_review_file(run_id, st, after_gate, untrusted_brief)
  as <- "a copy the relay checked before sending it to Claude, as of the last review"
  c(item(briefing, "this briefing"),
    if (brief_ok) item(p$brief, "the task brief") else copy("BRIEF.md", paste("the task brief,", as)),
    item(newest_spec(run_id), "the newest spec"),
    copy("PLAN.md", paste("the current plan,", as)), copy("REPORT.md", paste("what Qwen reported,", as)),
    copy("DIFF.txt", paste("the changes so far,", as)),
    if (!is.null(review)) item(review, "the last Opus review"))
}

# --- the continue block -----------------------------------------------------------------------------------------------

# Part (b): one line to resume the reviewer's own session, from the packet folder with the review folder added and the
# same deny rules as the review call (ruling T10.3), each rule quoted so that a path with a space stays one argument.
# The flags match the review call it resumes (claude_call(): --strict-mcp-config, --tools Read,Grep,Glob). Left out,
# with the reason in fixed words, unless the relay can show that the folder it starts in (packet\) holds only gated
# files (ruling G) and `after_gate` does not force counts only; also without a review session, or when the review
# folder does not pass the deny-rule check. Both gate evidences are required (ruling I4): packet\ holds only gated files
# AND the review repo's HEAD is the one gate_review_tree() last passed (the command adds the review folder). When there
# are deny rules (a governed source) each one names a folder outside push_dirs, so the command is never printed in the
# briefing, which a Claude session reads: it is written to logs\backup_resume-NN.ps1 (UTF-8 with a BOM, LF) for Carl's own
# terminal, and the briefing only says where it is. Without rules the command stays inline.
backup_lines <- function(run_id, st, after_gate, n) {
  p <- run_paths(run_id)
  session <- st$review_session
  if (!is.character(session) || length(session) != 1L || is.na(session) || !grepl(CLAUDE_SESSION_PATTERN, session)) {
    return("(b) There is no backup resume line: no review session exists yet.")
  }
  head_gated <- tryCatch(tree_gated_now(st, git_one(p$review, c("rev-parse", "HEAD"))), error = function(e) FALSE)
  if (isTRUE(after_gate) || !packet_gated_ok(run_id, st) || !head_gated) {
    return("(b) No backup resume line is given: the relay cannot show that the folders it reads were checked.")
  }
  rules <- tryCatch(review_deny_rules(p$review, st$push_dirs), error = function(e) NULL)
  if (is.null(rules)) return("(b) The backup resume line is left out: the review folder did not pass the relay's own check.")
  # --fork-session: Carl's resumed discussion gets its own session id and log, so the measurement (profile.R), which leaves
  # the relay's own review sessions out by id, still counts it (Task 13 re-review, N1).
  command <- paste0("cd ", ps_quote(slash_path(p$packet)), "; claude --resume ", session, " --fork-session --add-dir ", ps_quote(slash_path(p$review)),
                    " --setting-sources user --strict-mcp-config --tools ", ps_quote(CLAUDE_REVIEW_TOOLS),
                    if (length(rules)) paste0(" --disallowedTools ", paste(ps_quote(rules), collapse = " ")))
  if (length(rules)) {
    script <- sprintf("backup_resume-%02d.ps1", n)
    dir.create(p$logs, showWarnings = FALSE)
    write_lf(command, native_file(p$logs, script), bom = TRUE)   # PowerShell 5.1 reads a BOM-less script as ANSI
    return(sprintf("(b) Backup, only if the starting prompt above does not work: the resume command is in logs/%s. Open it in your own terminal, not through Claude.", script))
  }
  c("(b) Backup, only if the starting prompt above does not work: resume the reviewer's own session (PowerShell).", "",
    "```", command, "```")
}

# The continue block of briefing number `n` of kind `kind`: the ready-to-paste starting prompt (a) and the backup (b).
# `after_gate = TRUE` forces the counts-only form (no packet\ path, no backup line) even where evidence exists; it never
# allows more than the gate evidence does. `untrusted_brief`: leave brief.md out (Qwen's shell may have rewritten it).
continue_block <- function(run_id, n, kind, after_gate = FALSE, untrusted_brief = FALSE) {
  p <- run_paths(run_id); st <- read_state(run_id)
  relay_cmd <- paste("Rscript", ps_arg(slash_path(file.path(relay_root(), "relay.R"))), "continue", run_id)
  txt <- qwen_template("continue_block", list(
    RUN = run_id,
    READ = paste(prompt_read_lines(run_id, briefing_path(run_id, n, kind), after_gate, untrusted_brief), collapse = "\n"),
    ANSWER = slash_path(file.path(p$answers, sprintf("answer-%02d.md", n))),
    NEXT_SPEC = slash_path(file.path(p$spec, sprintf("spec-v%d.md", next_spec_version(run_id)))),
    SPEC = slash_path(newest_spec(run_id)),
    RELAY_CMD = relay_cmd,
    BACKUP = paste(backup_lines(run_id, st, after_gate, n), collapse = "\n")))
  strsplit(txt, "\n", fixed = TRUE)[[1]]
}

# --- writing a briefing -----------------------------------------------------------------------------------------------

# Write briefings\NN-<kind>.md (NN = briefing_count + 1; the count is raised before the file is written, so a failed
# write uses its number up: final review M6) and return its path. Layout: `# run <id>: <kind>`, blank, `Cause:
# <anyway|relay>` (line 3, which briefing_file_cause() reads), blank, the cause's gloss (line 5, BRIEFING_CAUSE_GLOSS),
# blank, `body`, then for carl, ceiling, harness and outside the continue block. Body lines in the form of a reviewer's
# Cause line (REVIEW_CAUSE_LINE: plain, bold or in backticks) are left out: the quoted reviewer's briefing ends with one,
# which only repeats the header's cause (taken from it by parse_review()) with no meaning to a reader. handover and
# takeover_failed carry their own takeover starting prompt in `body` (briefing_body()) and never mention relay continue; a
# BRIEFING_READ line in `body` (the takeover prompt's file list, which names this briefing, whose number is only known here) is replaced by
# prompt_read_lines() with this call's `after_gate` and `untrusted_brief`. `after_gate` and `untrusted_brief`: see continue_block().
write_briefing <- function(run_id, kind, body, cause = "relay", after_gate = FALSE, untrusted_brief = FALSE) {
  if (!is.character(kind) || length(kind) != 1L || !kind %in% BRIEFING_KINDS) {
    stop("write_briefing: kind must be one of ", paste(BRIEFING_KINDS, collapse = ", "), call. = FALSE)
  }
  if (!is.character(cause) || length(cause) != 1L || !cause %in% BRIEFING_CAUSES) {
    stop("write_briefing: cause must be one of ", paste(BRIEFING_CAUSES, collapse = ", "), call. = FALSE)
  }
  if (!is.character(body) || anyNA(body)) stop("write_briefing: body must be character text", call. = FALSE)
  p <- run_paths(run_id)
  n <- read_state(run_id)$briefing_count + 1L
  update_state(run_id, briefing_count = n)   # raised first: a failure below never makes a later briefing reuse this number (M6)
  path <- briefing_path(run_id, n, kind)
  if (file.exists(path)) stop("write_briefing: ", path, " exists already (briefing_count is out of step)", call. = FALSE)
  dir.create(p$briefings, showWarnings = FALSE)
  body <- body[!grepl(REVIEW_CAUSE_LINE, body, ignore.case = TRUE)]
  for (i in rev(which(body %in% c(BRIEFING_READ, BRIEFING_READ_AFTER_GATE)))) {
    read <- prompt_read_lines(run_id, path, isTRUE(after_gate) || identical(body[i], BRIEFING_READ_AFTER_GATE), untrusted_brief)
    body <- append(body[-i], read, after = i - 1L)
  }
  text <- c(paste0("# run ", run_id, ": ", kind), "", paste0("Cause: ", cause), "", BRIEFING_CAUSE_GLOSS[[cause]], "", body,
            if (kind %in% BRIEFING_CONTINUE_KINDS) c("", continue_block(run_id, n, kind, after_gate, untrusted_brief)))
  write_lf(text, path)
  path
}

# --- the bodies -------------------------------------------------------------------------------------------------------

four_parts <- function(recap, decision, options, after) {
  c("## Recap", "", recap, "", "## The question or decision", "", decision, "", "## Options", "", options, "",
    "## What the relay does after the answer", "", after)
}

recap_lines <- function(run_id, st) {
  step <- if (is.character(st$step) && st$step %in% names(STEP_GLOSS)) paste0(st$step, " (", STEP_GLOSS[[st$step]], ")") else "unknown"
  task <- tryCatch(read_brief(run_paths(run_id)$brief)$fields$id, error = function(e) NULL)
  c(sprintf("Run %s%s.", run_id, if (is.character(task) && length(task) == 1L && nzchar(task)) paste0(" (task ", task, ")") else ""),
    sprintf("It is at the step %s, with %d fix round(s) and %d plan revision(s) so far, after %.1f hour(s) of working time.",
            step, as.integer(st$fix_round), as.integer(st$plan_revisions), as.numeric(st$active_seconds) / 3600))
}

# The stat of the changes since the starting code, read from the review repo with the packet's own hiding (rulings R1,
# T9.6): for a governed source the changed paths outside push_dirs are left out of the stat and only counted. File names
# are listed only with gate evidence (ruling G): the current HEAD is the one gate_review_tree() last passed, and
# `after_gate` is not forcing counts only; otherwise `stat` is NULL and only the counts are given (a path name can be
# the gate's very hit). NULL when the review repo cannot be read: a fixed line goes to the driver log, no git error
# text is kept (it can name a path).
briefing_diff_stat <- function(run_id, after_gate = FALSE) {
  p <- run_paths(run_id)
  tryCatch({
    st <- read_state(run_id)
    head <- git_one(p$review, c("rev-parse", "HEAD"))
    changed <- review_changed_paths(run_id, "base", head)
    outside <- unique(outside_push_dirs(st, changed))
    stat <- NULL
    if (!isTRUE(after_gate) && tree_gated_now(st, head)) {
      # every changed path is `exclude`d from the hunks: a briefing shows the stat only
      x <- diff_text(run_id, "base", to = head, exclude = changed, hide = outside)
      gaps <- which(x == "")   # diff_text(): BASE line, "", log line, "", stat, "", hunks
      stat <- if (length(gaps) >= 3L && gaps[3] > gaps[2] + 1L) x[(gaps[2] + 1L):(gaps[3] - 1L)] else character()
    }
    list(stat = stat, n_changed = length(changed), n_outside = length(outside))
  }, error = function(e) {
    tryCatch(log_event(run_id, "briefing: the changes since the starting code could not be summarised"), error = function(e2) NULL)
    NULL
  })
}

diff_stat_lines <- function(run_id, after_gate = FALSE) {
  s <- briefing_diff_stat(run_id, after_gate)
  if (is.null(s)) return("The changes since the starting code could not be summarised (see logs/driver.log).")
  outside <- if (s$n_outside > 0L) sprintf("%d changed file(s) outside the shared folders, not shown", s$n_outside)
  if (is.null(s$stat)) {
    return(c(sprintf("%d file(s) changed since the starting code%s. File names are not listed: the relay cannot show that exactly these files passed the send gate.",
                     s$n_changed, if (s$n_outside > 0L) sprintf(", %d of them outside the shared folders", s$n_outside) else "")))
  }
  c("Changes since the starting code, as of the last review snapshot:", "", "```",
    if (length(s$stat)) s$stat else "(no changes)", "```", if (!is.null(outside)) c("", outside))
}

# How many files differ between the review repo's HEAD (after conclude()'s final snapshot) and the commit the last review
# looked at (state$last_review_commit): trees are compared, counts only (dry-run fix 4). NA when no last reviewed commit
# is recorded or the comparison cannot run (a fixed line goes to the driver log; git's error text can name a path).
unreviewed_count <- function(run_id, st) {
  last <- st$last_review_commit
  if (!is.character(last) || length(last) != 1L || is.na(last)) return(NA_integer_)
  tryCatch(length(review_changed_paths(run_id, last, git_one(run_paths(run_id)$review, c("rev-parse", "HEAD")))),
           error = function(e) {
             log_quiet(run_id, "briefing: the clone could not be compared with the last reviewed commit")
             NA_integer_
           })
}

# "Tests after the last round: passed N, failed M (starting code: passed A, failed B)" from the newest checks file's
# first line (the relay wrote it: numbers only) and state$base_counts.
test_count_line <- function(run_id, st) {
  base <- if (is.list(st$base_counts)) sprintf("starting code: passed %s, failed %s", format(st$base_counts$passed),
                                               format(st$base_counts$failed)) else "starting code: not recorded"
  lines <- latest_checks_lines(run_id)
  m <- regmatches(lines, regexec("^tests passed ([0-9]+|NA) failed ([0-9]+|NA) ran (yes|no)( |$)", lines))
  m <- Filter(function(x) length(x) == 5L, m)
  if (!length(m)) return(sprintf("No test result from a round is recorded (%s).", base))
  m <- m[[1]]
  if (identical(m[4], "no")) return(sprintf("The test suite did not run in the last round (%s).", base))
  sprintf("Tests after the last round: passed %s, failed %s (%s).", m[2], m[3], base)
}

# The done briefing's section on the Minor findings the last review approved with (trial fix 7; approved_minor_points()),
# so Carl sees them before `take`: quoted as the reviewer wrote them when the briefing may name that review (`review`,
# named_review_file()), else only counted; character(0) when the last review has none (a clean approval).
minor_points_lines <- function(run_id, st, review) {
  f <- if (is.null(review)) last_review_file(run_id, st) else review
  parsed <- if (is.null(f)) NULL else parse_review(read_lines_lenient(f))
  minor <- if (is.null(parsed) || !identical(parsed$verdict, "approved")) character() else parsed$minor
  if (!length(minor)) return(character())
  c("## Minor review points not fixed", "",
    if (is.null(review)) {
      sprintf(paste("The last review approved the work with %d Minor point(s) open. They are not quoted here: the relay",
                    "cannot show that the run's review records are its own, or this briefing gives counts only."), length(minor))
    } else {
      c("The last review approved the work with these Minor points open; no round fixed them. Look at them before you take the work:",
        "", unlist(lapply(minor, function(m) c(strsplit(m, "\n", fixed = TRUE)[[1]], ""))))
    }, if (is.null(review)) "")
}

# The done briefing's section on the Minor points of the plan review that approved the plan (second final review C2;
# plan_review_points(), review.R), beside the last review's: quoted when the briefing may name reviews (`quote`: it names
# the last review, named_review_file()), else only counted; character(0) when there are none.
plan_minor_points_lines <- function(run_id, st, quote) {
  points <- plan_review_points(run_id, st)
  if (!length(points$minor)) return(character())
  c("## Minor points of the plan review", "",
    if (isTRUE(quote)) {
      c(sprintf(paste("The plan review %s approved the plan with these Minor points. The implementer was asked to apply them,",
                      "and the first code review to check each one (%s in its packet); its review says which were not applied:"),
                slash_path(points$file), PLAN_REVIEW_POINTS_FILE),
        "", unlist(lapply(points$minor, function(m) c(strsplit(m, "\n", fixed = TRUE)[[1]], ""))))
    } else {
      c(sprintf(paste("The plan review approved the plan with %d Minor point(s). They are not quoted here: the relay cannot",
                      "show that the run's review records are its own, or this briefing gives counts only."), length(points$minor)), "")
    })
}

# The ready-to-paste starting prompt of a handover or takeover_failed briefing. With `after_gate` (the send gate withheld
# or could not check content in the clone, or the run's own records may be Qwen's) it names only the real repository,
# never the relay's clone (final review, Opus I3); otherwise it offers both.
takeover_prompt <- function(run_id, after_gate) {
  p <- run_paths(run_id)
  repo <- tryCatch(read_brief(p$brief)$fields$repo, error = function(e) NULL)
  real <- if (is.character(repo) && length(repo) == 1L) paste0(" ", slash_path(repo)) else ""
  where <- if (isTRUE(after_gate)) {
    sprintf("Work with Carl in the real repository%s only, never in the relay's clone of it: the briefing says why.", real)
  } else {
    sprintf("Work with Carl, either in the relay's clone %s or in the real repository%s; ask him which.", slash_path(p$ws), real)
  }
  c("```",
    sprintf("You take over a coding task from the llm-relay (run %s), which its own models could not finish or which Carl stopped. %s",
            run_id, where),
    "Read these files first:",
    if (isTRUE(after_gate)) BRIEFING_READ_AFTER_GATE else BRIEFING_READ,   # filled in by write_briefing() (M6)
    "The briefing says what was done, what is settled and what is open. Check the work against the brief and the spec before you change anything, run the tests, and tell Carl what you find.",
    "```")
}

# The gate's last hits as one sentence: the number of files and the shape names (only names GATE_SAFE_SHAPE allows; the
# scanner prints `withheld` for any it cannot trust), never a file or a match. NULL without hits.
gate_hits_sentence <- function(hits) {
  if (!is.data.frame(hits) || !nrow(hits)) return(NULL)
  shapes <- unique(hits$shape[grepl(GATE_SAFE_SHAPE, hits$shape)])
  sprintf("%d file(s), of %d identifier shape(s): %s", length(unique(hits$file)), length(shapes),
          if (length(shapes)) paste(shapes, collapse = ", ") else "none named")
}

# A handover or takeover_failed briefing given counts only (final review, Opus I3): the clone holds content the send gate
# withheld (counts and shape names from the last gate run, as the gate briefing gives them) or that the relay cannot show
# was checked, and Carl resolves that in his own terminal before any Claude session works on the task.
withheld_lines <- function(run_id) {
  said <- gate_hits_sentence(tryCatch(last_gate_hits(run_id), error = function(e) NULL))
  c("## Content the send gate withheld", "",
    if (!is.null(said)) paste0("The relay's clone of the repository holds content the send gate withheld: ", said, ".") else
      "The relay's clone of the repository may hold content the send gate withheld or could not check, so no file in it is named here.",
    "Resolve this in your own terminal first (logs/gate_hits.tsv in the run folder names the files the gate matched; open it there, not through Claude). No Claude session should work in the clone: the starting prompt below names only the real repository.")
}

# A gate hit in a reviewer's copy of one of Carl's answers (packet\CARL_answer-NN.md, dry-run fix 6): the gate briefing
# sends Carl to his own answer file, without naming the hit file (ruling T10.2). An answer edited after its `continue` is
# no longer given to a reviewer as his (review.R carl_answers_recorded()), which the sentence says.
GATE_ANSWER_COPY_PATTERN <- "^CARL_answer-[0-9]+\\.md$"
GATE_ANSWER_COPY_SENTENCE <- paste(
  "Some of what the gate matched is in the reviewer's copy of one of your own answers (a file answers/answer-NN.md in the",
  "run folder; logs/gate_hits.tsv names the copy). To clear it, edit that answer file in your own terminal, then continue.",
  "An answer edited after your continue is no longer given to a reviewer as yours (the relay cannot show the new text is",
  "what you sent), so the review goes on without it.")

# The relay-written body of a briefing of `kind` (character lines). Arguments by kind:
#   gate             hits: the gate's hits (data frame file, shape); only the number of files and the shape names are used;
#                    answer: list(file, said) when the gate stopped one of Carl's answers before Qwen (driver.R
#                    answers_checked()): its own recap (Qwen on OpenLLM, the answer file), options (edit it, or stop or
#                    hand over; no vouch) and the count and shape sentence instead of the general gate wording;
#                    review: list(file, said) when the gate stopped the last review before a Qwen prompt (driver.R
#                    review_checked()): the same shape of wording for the review file (look at it; reword a false
#                    alarm, then continue; or stop or hand over)
#   refused          none (the class is read from the brief)
#   outside          names: the labels of what changed outside the workspace (plain labels only)
#   ceiling          none (state$stop$what says which ceiling)
#   harness          message: quoted only when it is one of the gate's fixed messages (GATE_ERRORS), else not at all
#   takeover_failed  reason: no_result, empty_diff or not_approved
#   handover, done   none; done also takes unscannable: the number of files the send gate could not scan at the starting code
# done, takeover_failed and handover say how many files in the clone changed after the last review (unreviewed_count(),
# counts only); done says the last review approved "the work" only when there are none (dry-run fix 4). `snapshot_ok`
# FALSE (conclude()'s final snapshot did not complete) makes that count unknown (dry-run fix 4, round 1, M1).
# `after_gate`: see write_briefing(); a handover or takeover_failed body with it also says that the clone holds content the
# send gate withheld (withheld_lines()), and its starting prompt names only the real repository (final review, Opus I3).
# A body never holds a path outside push_dirs, a hit file, gate error text or stderr.
briefing_body <- function(run_id, kind, hits = NULL, names = NULL, message = NULL, reason = "no_result",
                          unscannable = NA_integer_, after_gate = FALSE, answer = NULL, review = NULL, snapshot_ok = TRUE) {
  if (!is.character(kind) || length(kind) != 1L || !kind %in% setdiff(BRIEFING_KINDS, "carl")) {
    stop("briefing_body: kind must be one of ", paste(setdiff(BRIEFING_KINDS, "carl"), collapse = ", "), call. = FALSE)
  }
  p <- run_paths(run_id); st <- read_state(run_id)
  after_gate <- isTRUE(after_gate)
  unreviewed <- function() if (isTRUE(snapshot_ok)) unreviewed_count(run_id, st) else NA_integer_
  recap <- recap_lines(run_id, st)
  cont <- paste0("When you have decided, run `Rscript ", ps_arg(slash_path(file.path(relay_root(), "relay.R"))), " continue ", run_id,
                 "` in your own terminal (the continue block below has the details).")
  # Who takes over, with the clone named only while the gate has not withheld anything there (final review, Opus I3).
  takeover_options <- c(
    if (after_gate) "A. A fresh Claude session takes over, in the real repository only (the starting prompt below), once you have resolved the withheld content." else
      "A. A fresh Claude session takes over, in the relay's clone or in the real repository (the starting prompt below).",
    "B. You take over yourself. Cost if wrong: none for the relay; the work so far is in the clone.")
  switch(kind,
    gate = if (is.list(review)) {
      # The send gate stopped the last review before it went into Qwen's prompt (follow-up fix round 2, PROBE-R): the
      # receiver is Qwen on OpenLLM, and no vouch clears it (empty allow list); counts and shape names only.
      four_parts(
        c(recap, paste0("The send gate (the check that nothing personal leaves this machine) stopped the last review before it went into Qwen's prompt (Qwen runs on OpenLLM): ",
                        review$file, ". Nothing was sent.")),
        "Is what the gate matched in that review real, or a false alarm?",
        c(paste0("What the check found: ", review$said, ". The file and shape names are in logs/gate_hits.tsv in the run folder; open this in your own terminal, not through Claude."),
          "A vouch in the data guard does not clear this check: the review is scanned with nothing vouched.", "",
          paste0("A. Look at that file in your own terminal. If it is a false alarm, reword the matched part in that file, then continue; ",
                 "the relay scans it again before Qwen's round. If it is real, do not continue: take B. Cost if wrong: Qwen works without what you took out."),
          "B. Stop the run or hand it over (Rscript relay.R stop or handover). Cost if wrong: the work so far is picked up by hand."),
        paste0("After A, run `Rscript ", ps_arg(slash_path(file.path(relay_root(), "relay.R"))), " continue ", run_id,
               "` in your own terminal. The relay scans the review again before Qwen's round."))
    } else if (is.list(answer)) {
      # The send gate stopped one of Carl's answers before Qwen (follow-up review M-1): the receiver is Qwen on OpenLLM,
      # and no vouch clears it (the answer scan has an empty allow list); counts and shape names only.
      four_parts(
        c(recap, paste0("The send gate (the check that nothing personal leaves this machine) stopped one of your answers before it went to Qwen (on OpenLLM): ",
                        answer$file, ". Nothing was sent.")),
        "Is what the gate matched in your answer really meant to go to Qwen, or can it be said another way?",
        c(paste0("What the check found: ", answer$said, ". The file and shape names are in logs/gate_hits.tsv in the run folder; open this in your own terminal, not through Claude."),
          "A vouch in the data guard does not clear this check: answers are scanned with nothing vouched.", "",
          paste0("A. Edit or reword the answer file ", answer$file, " in your own terminal so that it no longer holds what matched, then continue. ",
                 "Cost if wrong: Qwen works without the part you took out."),
          paste("B. Stop the run or hand it over (Rscript relay.R stop or handover). Cost if wrong: the work so far is picked up by hand.")),
        paste0("After A, run `Rscript ", ps_arg(slash_path(file.path(relay_root(), "relay.R"))), " continue ", run_id,
               "` in your own terminal. The relay scans the answer again before Qwen's round."))
    } else {
      said <- gate_hits_sentence(hits)
      four_parts(
        c(recap, "The send gate (the check that nothing personal leaves this machine) withheld what the relay was about to send to Claude. Nothing was sent."),
        "Is what the gate matched really sensitive, or is it a false match?",
        c(if (!is.null(said)) paste0("The gate matched ", said, ".") else
            if (is.data.frame(hits)) "The gate matched 0 file(s), of 0 identifier shape(s): none named." else
            "The number of matches is not available here.",
          "The files and shape names are in logs/gate_hits.tsv in the run folder; open this in your own terminal, not through Claude.", "",
          paste("A. The match is real: change it in the relay's clone (its workspace) or in the spec (the brief cannot change during a run),",
                "then continue; at a review step or Sonnet's takeover the relay first takes a new snapshot of the clone, so your edit counts. Cost if wrong:",
                "the run goes on with content that must not leave the machine; that is why the gate stopped it."),
          paste("B. The match is a false alarm, or the content is allowed: vouch for it in the data guard in your own terminal (/vouch).",
                "This helps only for a whole file that was already there at the starting code; a match in lines the run added or",
                "changed (in the diff) is checked again whatever is vouched, so for those use A. Cost if wrong: that content is sent to Claude."),
          paste("A match in what Qwen reported or planned, or in the relay's checks (the files REPORT.md, PLAN.md or CHECKS.md that",
                "logs/gate_hits.tsv names), is in a file the relay writes from its own records, not from the clone: changing the clone",
                "does not clear it, while vouching for that whole file as it is (B) does, until its content changes."),
          if (is.data.frame(hits) && any(grepl(GATE_ANSWER_COPY_PATTERN, basename(native_path(hits$file)), ignore.case = TRUE))) {
            c("", GATE_ANSWER_COPY_SENTENCE)
          },
          c("",
            paste0("To vouch for the matched file(s), PowerShell: Rscript ",
                   ps_arg(slash_path(file.path(relay_root(), "relay.R"))), " vouch ", run_id),
            paste0("Then continue, PowerShell: Rscript ", ps_arg(slash_path(file.path(relay_root(), "relay.R"))),
                   " continue ", run_id),
            paste("continue accepts those vouches by itself and says so.",
                  "Hits on lines added in the diff cannot be vouched: edit the file instead."))),
        paste0("When you have dealt with the match, run `Rscript ", ps_arg(slash_path(file.path(relay_root(), "relay.R"))),
               " continue ", run_id, "` in your own terminal. The relay repeats the stopped step and checks again."))
    },
    refused = {
      cls <- tryCatch(read_brief(p$brief)$fields$class, error = function(e) NULL)
      cls <- if (is.character(cls) && length(cls) == 1L && grepl("^[b-d]$", cls)) cls else NA_character_
      need <- c(b = "needs blinding before any model sees it", c = "needs your own review", d = "has no route to any language model")
      four_parts(
        c(recap, "The relay refused to start: the brief's data class says this task cannot be sent to Claude in Stage 2 (only class a can). Nothing was sent."),
        sprintf("The brief is class %s%s. Should the task be handled another way?", if (is.na(cls)) "that is not valid" else cls,
                if (is.na(cls)) "" else paste0(": it ", need[[cls]])),
        c("A. Do the task yourself or with a route that suits its class. Cost if wrong: none for the relay.",
          "B. Change the brief's class only if the routing rules allow it, then start a new run. Cost if wrong: personal data could be sent."),
        "Nothing. This run is finished (refused).")
    },
    outside = {
      ok <- names[names %in% base::names(OUTSIDE_GLOSS)]    # only the relay's own labels, each with its meaning
      other <- length(names) - length(ok)
      resume <- if (is.list(st$stop) && is.character(st$stop$resume_step) && length(st$stop$resume_step) == 1L &&
                    st$stop$resume_step %in% names(STEP_GLOSS)) st$stop$resume_step else NA_character_
      # The run_state fields the relay put back (stop record `fields`, second final review F1): names from STATE_FIELDS only.
      restored <- if (is.list(st$stop) && is.character(st$stop$fields)) intersect(st$stop$fields, STATE_FIELDS) else character()
      four_parts(
        c(recap, "A check found that something outside the workspace changed while Qwen was working, or since the relay last checked it."),
        paste0("Did you change it yourself, or did Qwen's shell touch it?",
               if (length(ok)) paste0(" What changed: ", paste0(ok, " (", OUTSIDE_GLOSS[ok], ")", collapse = ", "),
                                      if (other > 0L) sprintf(", and %d other check(s)", other), ".") else
                 " The names of the checks are in logs/driver.log.",
               if (length(restored)) sprintf(paste(" The state fields that changed during the round: %s; the relay has put back",
                                                   "their values from before the round."), paste(restored, collapse = ", "))),
        c("A. You changed it yourself: nothing is wrong; let the run go on. Cost if wrong: a change Qwen made stays unnoticed.",
          if (length(restored) && all(ok %in% "run_state") && !other)
            "B. Qwen's shell changed it: the relay has put the state fields back already; look at what else the round did before you let the run go on, or hand it over. Cost if wrong: the run goes on after a round that tampered with its state." else
            paste0("B. Qwen's shell changed it: look at it in your own terminal and put it back first",
                   if (length(restored)) " (the state fields named above are put back already)", ". Cost if wrong: the run goes on with a tampered setup.")),
        paste(if (is.na(resume)) "The relay resumes the step its stop record names." else
                sprintf("The relay resumes at the step %s (%s).", resume, STEP_GLOSS[[resume]]), cont))
    },
    ceiling = {
      what <- if (is.list(st$stop)) st$stop$what else NULL
      hours_cap <- if (is.list(st$bonus) && is.numeric(st$bonus$hours)) 10 + 4 * st$bonus$hours else NA_real_
      said <- if (identical(what, "hours")) sprintf("The run used its time ceiling: %.1f hour(s) of working time%s.", as.numeric(st$active_seconds) / 3600,
                                                    if (is.na(hours_cap)) "" else sprintf(", the ceiling was %g hour(s)", hours_cap)) else
        if (identical(what, "revisions")) sprintf("The run used its plan-revision ceiling: %d plan revision(s).", as.integer(st$plan_revisions)) else
          "The run reached one of its ceilings."
      four_parts(c(recap, said),
        "Should the run get more room, or is it going in circles?",
        c("A. Give it more room (one more plan revision, or four more hours of working time). Cost if wrong: more quota spent on a run that may not converge.",
          "B. Stop here and take over yourself, or hand the task to a Claude session. Cost if wrong: the work done so far has to be picked up by hand."),
        paste("With more room the relay resumes the stopped step.", cont))
    },
    harness = {
      # The only messages a briefing quotes as a cause: the gate's own fixed ones (GATE_ERRORS, gate.R). Anything else is
      # not quoted.
      fixed <- is.character(message) && length(message) == 1L && !is.na(message) && message %in% GATE_ERRORS
      cause_line <- if (after_gate || fixed) {
        paste0("The send gate could not give a clear answer", if (fixed) paste0(" (", message, ")") else "", ". Nothing was sent to Claude.")
      } else {
        paste0("The relay hit a problem it cannot get past by itself", if (fixed) paste0(" (", message, ")") else "", ".")
      }
      four_parts(c(recap, cause_line),
        "Can the problem be fixed so that the run can go on?",
        c(if (!fixed) "What went wrong is in logs/driver.log in the run folder; open it in your own terminal.",
          "A. Fix the cause (a broken setup, a file that changed, a stuck program), then let the run repeat the step. Cost if wrong: the same stop again.",
          "B. Give up on the run and take the task over yourself. Cost if wrong: the work so far is picked up by hand."),
        paste("After you have fixed it the relay repeats the stopped step.", cont))
    },
    takeover_failed = {
      why <- TAKEOVER_FAILED_REASONS[[match.arg(reason, names(TAKEOVER_FAILED_REASONS))]]
      n_unreviewed <- unreviewed()
      c(four_parts(c(recap, paste0("The relay's models could not finish the task: ", why),
                     if (isTRUE(n_unreviewed > 0L)) sprintf("%d file(s) in the clone changed after the last review; no review saw them.", n_unreviewed)),
                   "Who takes the task over, and where?", takeover_options,
                   "Nothing. The relay does not go on with this run."),
        if (after_gate) c("", withheld_lines(run_id)),
        "", "## State of the work", "", diff_stat_lines(run_id, after_gate), "", test_count_line(run_id, st), "",
        "## Starting prompt to take the task over", "", takeover_prompt(run_id, after_gate))
    },
    handover = {
      review <- named_review_file(run_id, st, after_gate)   # not with counts only, nor while voided (final fix 2, I-1a)
      withheld_review <- is.null(review) && !is.null(last_review_file(run_id, st))
      verdict <- if (is.null(review)) NA_character_ else parse_review(read_lines_lenient(review))$verdict
      plan <- newest_numbered(p$plan, "PLAN")
      plan_copy <- file.path(p$packet, "PLAN.md")
      plan_line <- if (is.null(plan)) "No plan file exists yet." else if (!after_gate && packet_gated_ok(run_id, st) && file.exists(plan_copy)) {
        paste0("The current plan, as a copy the relay checked before sending it to Claude, as of the last review: ", slash_path(plan_copy), ".")
      } else {
        sprintf("Plan version %s exists; no checked copy of it is named here.", sub("^PLAN-v([0-9]+)\\.md$", "\\1", basename(plan)))
      }
      c(four_parts(c(recap, "The relay stopped working on this task and hands it over."),
                   "Who takes the task over, and where?", takeover_options,
                   "Nothing. The relay does not go on with this run."),
        if (after_gate) c("", withheld_lines(run_id)),
        "", "## State of the work", "", diff_stat_lines(run_id, after_gate), "", test_count_line(run_id, st), "",
        "## What is settled", "",
        plan_line,
        if (withheld_review) "The last review is not named here: the relay cannot show that the run's review records are its own." else
          if (is.na(verdict)) "There is no review with a verdict yet." else {
            n_unreviewed <- unreviewed()   # as takeover_failed: a count above 0 only (dry-run fix 4, round 1, M3)
            paste0("The verdict of the last review: ", verdict, ".",
                   if (isTRUE(n_unreviewed > 0L)) sprintf(" %d file(s) in the clone changed after that review; no review saw them.", n_unreviewed))
          }, "",
        "## What is open", "",
        if (withheld_review) "See the last review's note above." else
          if (is.null(review)) "No review exists yet." else paste0("The last review, with its findings: ", slash_path(review), "."), "",
        "## Starting prompt to take the task over", "", takeover_prompt(run_id, after_gate))
    },
    done = {
      review <- named_review_file(run_id, st, after_gate)
      diff_file <- file.path(p$packet, "DIFF.txt")
      specs <- list.files(p$spec, pattern = "^spec-v[0-9]+\\.md$")
      specs <- specs[as.numeric(sub("^spec-v([0-9]+)\\.md$", "\\1", specs)) >= 2]
      warn_n <- length(st$outside_warnings)
      # Never "approved the work" for a final clone the last review did not see (dry-run fix 4): counts only.
      n_unreviewed <- unreviewed()
      # Never "approved" when the last review (as take reads it: not voided, its parsed verdict) did not approve (second
      # final review F2): a run can reach done that way, e.g. a step state.json was given between rounds.
      last <- if (review_voided(st)) NULL else last_review_file(run_id, st)
      approved <- !is.null(last) && identical(tryCatch(parse_review(read_lines_lenient(last))$verdict, error = function(e) NA_character_), "approved")
      finished <- if (!approved) DONE_NOT_APPROVED_SENTENCE else
        if (identical(n_unreviewed, 0L)) "The run is finished: the last Opus review approved the work." else
        if (is.na(n_unreviewed)) paste("The run is finished: the last Opus review approved the work it saw; the relay could not check",
                                       "whether the clone changed after that review.") else
          sprintf("The run is finished: the last Opus review approved the work it saw, but %d file(s) in the clone changed after that review and no review saw them.",
                  n_unreviewed)
      c(four_parts(c(recap, finished),
                   "What do you want to keep? Nothing has been copied into the real repository.",
                   c("A. Take the changes as they are. Cost if wrong: an error the review and the tests missed.",
                     "B. Take parts of them, or none. Cost if wrong: work is thrown away."),
                   paste0("Nothing by itself: the run is done. To take the approved work, run `Rscript ",
                          ps_arg(slash_path(file.path(relay_root(), "relay.R"))), " take ", run_id,
                          "` in your own terminal: it puts the work on a new branch relay/", run_id,
                          " in the real repository (one commit on the run's base commit) and prints the merge command; it merges nothing and refuses when the clone changed after the last review.")),
        "", "## What was done", "", diff_stat_lines(run_id, after_gate), "", test_count_line(run_id, st), "",
        minor_points_lines(run_id, st, review),
        plan_minor_points_lines(run_id, st, quote = !is.null(review)),
        "## Where to look", "",
        if (is.null(review)) "The final review file is not named here." else paste0("The final review: ", slash_path(review), "."),
        if (!after_gate && packet_gated_ok(run_id, st) && file.exists(diff_file)) {
          paste0("The changes the reviewer saw: ", slash_path(diff_file), ".")
        } else "No checked copy of the reviewer's DIFF.txt is named here.", "",
        "## What was not checked", "",
        if (is.na(unscannable)) "The number of files the send gate could not scan at the starting code was not recorded." else
          sprintf("%d file(s) at the starting code could not be scanned by the send gate; the reviewer could read them unscanned.", as.integer(unscannable)),
        sprintf("%d outside-world warning(s) were raised during the run (their text is in state.json; open it in your own terminal).", warn_n), "",
        "## Spec changes to take into the real repository", "",
        if (length(specs)) c("These spec versions exist beyond the first; take the changes into the real repository:",
                             paste0("- ", slash_path(file.path(p$spec, specs)))) else "No spec changes during the run.", "",
        "Carl decides what to keep.")
    })
}

# --- the ping ---------------------------------------------------------------------------------------------------------

# A desktop toast and a phone push (toast.ps1 -Phone -Title llm-relay -Text <status>). The text is status only, built
# here from the run id and a kind from the fixed set (ntfy.sh is a third-party server): `run <id>: needs you (<kind>)`,
# `run <id>: done` or `run <id>: handed over`. There is no free-text argument. A failure is logged, never fatal;
# toast.ps1 exits 0 even when the phone push fails, so that failure is read from its output ("phone push failed"). The
# toast's own output is never copied into the log. Returns TRUE when nothing failed.
ping <- function(run_id, kind) {
  run_paths(run_id)   # a valid run id
  if (!is.character(kind) || length(kind) != 1L || is.na(kind) || !kind %in% PING_KINDS) {
    stop("ping: kind must be one of ", paste(PING_KINDS, collapse = ", "), call. = FALSE)
  }
  text <- switch(kind, done = sprintf("run %s: done", run_id), handover = sprintf("run %s: handed over", run_id),
                 sprintf("run %s: needs you (%s)", run_id, kind))
  note <- function(msg) tryCatch(log_event(run_id, paste0("ping (", kind, "): ", msg)), error = function(e) NULL)
  r <- tryCatch(run_prog("toast", c("-Phone", "-Title", "llm-relay", "-Text", text), wd = tempdir(), timeout = PING_TIMEOUT_S),
                error = function(e) NULL)
  if (is.null(r)) { note("the toast could not be run"); return(invisible(FALSE)) }
  failed <- character()
  if (isTRUE(r$timed_out)) {
    failed <- c(failed, "the toast timed out")
  } else if (!identical(r$status, 0L)) {
    failed <- c(failed, sprintf("the toast exited with status %s", format(r$status)))
  }
  if (grepl("phone push failed", r$stdout, fixed = TRUE)) failed <- c(failed, "the phone push failed")
  if (grepl("toast failed", r$stdout, fixed = TRUE)) failed <- c(failed, "the desktop toast failed")
  for (f in failed) note(f)
  invisible(!length(failed))
}
