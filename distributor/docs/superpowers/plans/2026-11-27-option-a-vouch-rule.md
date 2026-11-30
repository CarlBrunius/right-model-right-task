# Option A: vouch rule and outside checks — Implementation Plan

> **For agentic workers:** this plan runs on the llm-relay itself, **one task per relay run**, in order. Each run's spec
> is its task section below plus the header sections and the design doc. Each run is taken and landed on ROOT (while no
> run is active) before the next run starts. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Carl's vouches and other outside changes stop no relay run unless they could be tampering, and then the run
asks Carl in a Windows dialog instead of stopping; outside checks take seconds.

**Architecture:** The stop tier's `allow_list` value gains the file size, so appended rows can be read and classified
(gate-stop row, outside row, other). Gate stops record the shas of the files they hit, for the life of the run. A new
`dialog` program shows a Yes/No box. The classification is applied before Qwen, Sonnet and review calls, in the round
bracket, and at `continue`, which also asks about anything else that changed. The skills fingerprint lists `.venv` files
instead of hashing them. `relay.R vouch <run>` vouches a gate stop's hit files through the guard's own script.

**Tech Stack:** R (relay, testthat), Node (`relay/node/gate_scan.mjs`, `node --test`), Windows PowerShell 5.1 (the
dialog script, ASCII only).

**Spec:** `docs/superpowers/specs/2026-11-27-option-a-vouch-rule-design.md` (approved 2026-11-27), **including its
section 12, "Amendments after the plan review"**, which overrides 6.3, 6.5 and 6.7 where they differ. Section numbers
below are the spec's.

## Global Constraints

- Change only the files a task lists. `guard/` is never modified (Task 5 only runs its vouch script).
- Child processes only through `run_prog()` / `relay_program()` (`relay/tests/testthat/test-no-direct-processes.R`).
- No vouched or hit-file path in `outside_warnings`, the driver log, `logs\driver_errors.log`, any packet file,
  briefings, runs.tsv or any `relay.R` output: row numbers and counts only. Only dialog boxes show paths.
- The relay writes no state between a round's before-record and its after-record (spec 6.4). Where a check writes state
  before a round, the caller re-reads the state (the round's `pre`) and re-takes the before-record afterwards.
- Every new check fails closed: on any error, behave as today (the label counts as changed).
- Test runs: from the repo root in Git Bash, `export RENV_ACTIVATE_PROJECT=FALSE RENV_CONFIG_USER_PROFILE=FALSE` and
  `RELAY_ROOT` set to the repo; a filter runs as `Rscript -e 'testthat::test_dir("relay/tests/testthat", filter = "^checks$")'`.
  R code with a `|` goes in a script file, never `Rscript -e` from Git Bash.
- `.ps1` files are ASCII only (Windows PowerShell 5.1 reads a BOM-less file in the ANSI code page).
- Tests never show a real dialog or run the real vouch script: `dialog` and `vouch` are in `REFUSED_IN_TEST`, and
  `relay/tests/testthat/setup.R` gives every test the fakes `fake_dialog.R` (answers yes with no scenario) and
  `fake_vouch.R`. A test that asserts on a dialog sets `RELAY_FAKE_DIALOG_SCENARIO`.
- In tests the gate reads `RELAY_ALLOW` (a temp file from `local_gate_policy()`) while `allow_list` fingerprints
  `<RELAY_STATE>/guard/oc_data_guard_allow.tsv`: a test that vouches appends the same row to both (`vouch_in_test()`,
  Task 3; `fake_vouch.R` does the same).
- Tests that read other runs' state set a private `RELAY_WORK` (`withr::local_tempdir()`): the shared one holds runs left
  by earlier tests.
- Commits: the relay's take commits; nothing is pushed.

## Review Focus

1. **A `/vouch` caught mid-append** (the last line has no LF yet): read the allow list once more after
   `ALLOW_LIST_RETRY_S` (1 s) before calling it malformed; test in Task 3.
2. **A vouched path with å/ä/ö** (OneDrive folders): rows are read as UTF-8 and the file found and hashed; test in Task 3.
3. **No allow list at run start, created by the first vouch** (header + row): `absent` → ok; test in Task 3.
4. **Another run's `state.json` unreadable or half-written**: that run contributes no gate shas, nothing errors; test in
   Task 3.
5. **The dialog never answered, or killed with the driver** (`relay stop` while it waits): treated as No; tests in
   Task 2 (fake `hang`, short timeout) and Task 4 (an `exit2` answer stops the run).

Live fact (checked 2026-11-27 15:55): a Windows Forms box opened with `DefaultDesktopOnly` by a hidden process started
through `Start-Process -WindowStyle Hidden` appeared on Carl's desktop and returned Yes. The real path (a processx child
of the detached driver) is checked live after Task 4.

**Task split:** the spec's Task 2 is split into Tasks 2, 3 and 4 (gate shas and the dialog; the allow-list functions;
applying them in running runs; Tasks 3 and 4 split on 2026-11-27 by Carl, to keep each run's change and test time
small). The spec's Task 3 is Task 5 here. Five runs in all.

---

### Task 1: Fingerprint skills' `.venv` folders by listing, not content (spec 6.8)

**Files:**
- Modify: `relay/R/checks.R` (`skills_sums()`, about line 313, and the comment above `skills_tree_keep()`, line 254)
- Test: `relay/tests/testthat/test-checks.R`

**Interfaces:**
- Produces: `VENV_IN_SKILL <- "^[^/]+/(.+/)?\\.venv/"` (case-insensitive, matched against the path relative to
  `skills/`); `skills_sums(root, rel)` returns, for each `rel` matching it, `"meta:<size>:<mtime>"` (size in bytes;
  mtime as `sprintf("%.3f", as.numeric(file.mtime(...)))`), and its existing hash for every other file.

- [ ] **Step 1: Failing tests** in `test-checks.R`, using the existing outside-world fixture and `changed_by()`:
  - `a .venv file inside a skill rewritten with the same size and time leaves claude_skills unchanged`: put
    `claude/skills/meeting-notes/transcribe/.venv/Lib/site-packages/m.py` = `"aaaa"`, set its mtime with
    `Sys.setFileTime()`; rewrite it as `"bbbb"` with the same mtime → `no_change`.
  - `an added, removed or resized .venv file, or a new mtime, changes claude_skills`: each → `"claude_skills"`.
  - `.VENV in another letter case and at another depth is listed too`: `claude/skills/x/a/b/.VENV/f.py` rewritten with the
    same size and time → `no_change`.
  - `a .venv directly under skills is content-hashed`: `claude/skills/.venv/SKILL.md` rewritten with the same size and
    time → `"claude_skills"`.
  - `SKILL.md, scripts, .pyc and node_modules files beside a .venv are still content-hashed`: each rewritten with the same
    size and time → `"claude_skills"`.
- [ ] **Step 2: Run** `filter = "^checks$"`. Expected: the new tests FAIL; one known failure at base ("testthat_counts.R
  prints the counts line for a toy package") stays.
- [ ] **Step 3: Implement** in `skills_sums()`; keep the manifest normalisation it does today. Update the comment.
- [ ] **Step 4: Run** `filter = "^checks$"`. Expected: PASS except the known base failure.

**Acceptance after landing (Claude, from a script file):** time `outside_stop_tier("<a stopped run id>")` twice before
and twice after the landing on Carl's machine; report the four numbers. Goal: under 30 s. If missed, report which skill
folders dominate (no rule change in this task).

---

### Task 2: Gate shas kept for the run, and the dialog program (spec 6.5, 6.6, amendment 2)

**Files:**
- Modify: `relay/node/gate_scan.mjs`, `relay/node/test_gate_scan.mjs`
- Modify: `relay/R/gate.R` (`parse_gate_output()`), `relay/R/review.R` (the gate hit at line 622 and `ended()`),
  `relay/R/driver.R` (both `step_out()` returns of `review_step()`, lines 539 and 542; the takeover gates 586-591;
  `gate_ws` 663-664; the transition that stores `stop$names`, ~978), `relay/R/run.R` (`STATE_FIELDS`, `new_run()`
  defaults), `relay/R/programs.R` (`PROGRAM_NAMES`, `REFUSED_IN_TEST`, `real_program()`)
- Create: `relay/dialog/ask_carl.ps1` (ASCII), `relay/R/dialog.R`, `relay/tests/fakes/fake_dialog.R`,
  `relay/tests/testthat/test-dialog.R`
- Test: `relay/tests/testthat/test-gate.R`, `relay/tests/testthat/test-drive.R`, `relay/tests/testthat/test-programs.R`
  (the "names the nine programs" test becomes ten, line 295), `relay/tests/testthat/setup.R` (global `dialog` fake)

**Interfaces:**
- Produces (scanner): every hit that names a file carries `"sha"` (64 lowercase hex, of the bytes scanned) and
  `"lf_sha"` (the sha of those bytes with every CRLF turned into LF; equal to `sha` when there is none). A diff-section
  hit carries only `"sha"`: the section's base-manifest sha when the file is in the manifest; else neither. The preamble
  hit carries neither.
- Produces (R): `parse_gate_output()` hits get columns `sha` and `lf_sha` (character, `NA` where absent; a present value
  that is not 64 lowercase hex makes the output unusable). `gate_hit_shas(hits) -> character` (unique non-NA values of
  both columns). `step_out("gate_hit", gate_shas = <chr>)` from every tree, packet and `gate_ws` gate hit (not from
  answer scans or the review-to-Qwen scan); the transition stores them as `stop$gate_shas` **and appends them to the
  state field `gate_shas_seen`** (character, unique, never cleared; `character(0)` in `new_run()`; a run_state field).
- Produces (dialog): program name `"dialog"`; `real_program("dialog")` = `c(powershell_path(), "-NoProfile", "-File",
  <ROOT>\relay\dialog\ask_carl.ps1)`. `ask_carl(run_id, title, text, timeout_s = dialog_timeout_s()) -> "yes" | "no" |
  "error"`: runs `run_prog("dialog", character(), wd = <run folder>, env = child_env(run_id, extra =
  c(RELAY_DIALOG_TITLE = title, RELAY_DIALOG_TEXT = text)), timeout = timeout_s)`; exit 0 → yes, 1 → no, anything else
  or a timeout → error. Never logs `text`. `dialog_timeout_s()` = `RELAY_DIALOG_TIMEOUT_S` if set to a positive number,
  else 1800. `ask_carl.ps1`: Windows Forms MessageBox, buttons YesNo, icon Warning, default Button2, option
  `DefaultDesktopOnly`, title and text from the two variables; exit 0 on Yes, 1 otherwise.
- Fake: `fake_dialog.R`, scenario file `RELAY_FAKE_DIALOG_SCENARIO`, first line `yes` (also when there is no scenario),
  `no`, `exit2` or `hang` (sleeps 60 s); appends title and text to `<scenario>.text` and counts calls in `<scenario>.n`,
  as the other fakes do.

- [ ] **Step 1: Failing scanner tests** in `test_gate_scan.mjs`:
  - `a tree hit carries the sha and lf_sha of the bytes scanned` (an LF file: equal; a CRLF file: `lf_sha` = sha of the
    LF form, computed in the test).
  - `a packet-file hit carries sha and lf_sha`.
  - `a diff-section hit carries the base-manifest sha of its file, and no lf_sha`; a section for a new file carries
    neither.
  - `the preamble hit carries no sha`.
- [ ] **Step 2: Failing R tests:**
  - `test-gate.R`: `parse_gate_output keeps sha and lf_sha per hit and NA where absent`; `a malformed sha or lf_sha
    makes the output unusable`; `gate_hit_shas returns the unique shas of both columns`.
  - `test-drive.R`: `a review gate stop records the hit file's sha in stop$gate_shas and gate_shas_seen` (scenario
    `write R/f.R|x <- 'XQ12345'`: `file_sha256()` of the review folder's `R/f.R` in both); `a takeover gate stop records
    them`; `a gate_ws hit records them`; `an answer-scan gate stop records none`; `gate_shas_seen survives continue and a
    second gate stop adds to it` (the driver clears `stop` at start, `driver.R:949-950`; `gate_shas_seen` stays).
  - `test-dialog.R`: `ask_carl maps the fake's yes, no and exit2 to yes, no, error`; `ask_carl passes the title and
    text to the dialog and logs neither` (the text holds `DIALOG-TEXT-MARKER`; the driver log and
    `logs\driver_errors.log` do not); `a dialog that does not answer within the timeout is error`
    (`RELAY_DIALOG_TIMEOUT_S = "2"`, scenario `hang`); `the real dialog program is refused in test mode`.
- [ ] **Step 3: Run** `node --test relay/node/test_gate_scan.mjs` and the filters `^gate$`, `^drive$`, `^dialog$`,
  `^programs$`. Expected: the new tests FAIL.
- [ ] **Step 4: Implement** as the Interfaces say. Thread the hits from the gate result through `ended()` and both
  `review_step()` returns into `step_out()`.
- [ ] **Step 5: Run** the same commands, then `filter = "^(review|commands|no-direct-processes|briefing)$"`.
  Expected: PASS.

Tasks 3 to 5 read the scanner's output, `gate_shas_seen` and `ask_carl()`.

---

### Task 3: Read and classify appended allow-list rows (spec 6.1-6.3, amendments 1-2)

Split from the original Task 3 on 2026-11-27 (Carl): this task adds the allow-list functions and the new `allow_list`
value, with unit tests; nothing in the driver calls the new functions yet. Task 4 applies them in running runs.

**Files:**
- Modify: `relay/R/checks.R` (`outside_stop_tier()` line 636: its `allow_list` entry, line 651, uses `allow_list_fp()`;
  the new allow-list functions)
- Test: `relay/tests/testthat/test-checks.R` (also the stop-value test at line 462: `allow_list` now matches
  `^[0-9a-f]{32}/[0-9]+$`), `relay/tests/testthat/helper-drive.R` (`vouch_in_test()`)

**Interfaces:**
- Consumes: `gate_shas_seen` (Task 2).
- Produces:
  - `ALLOW_HEADER <- "sha256\tpath\tadded"`; `ALLOW_LIST_RETRY_S <- 1`.
  - `allow_list_fp(path) -> chr`: `"<md5>/<bytes>"`, or `"absent"` / `"unreadable"`; used for the `allow_list` label.
  - `allow_list_rows(old_value, allow_file) -> list(ok = lgl, rows = data.frame(line = int, sha = chr, path = chr))`
    (spec 6.2; one re-read after `ALLOW_LIST_RETRY_S` when the last line lacks its LF).
  - `runs_gate_shas() -> named list` (run id → `gate_shas_seen`) over every run under `work_root()`, this run included;
    a run whose state cannot be read is left out.
  - `classify_allow_rows(run_id, rows) -> chr` per row, `"gate"`, `"outside"` or `"other"`:
    - check A (spec 6.3) must hold for every class but `other`;
    - `"gate"`: `sha(F)` or `sha(lf(F))` is in run R's `gate_shas_seen` **and** the path lies inside `WORK\<R>`; check B
      applies only when R is not `run_id`;
    - `"outside"`: not gate; check B holds; the path lies outside `WORK\<run_id>` and outside the brief's `repo`;
    - check B: no file under `ws\`, `review\` or `packet\` of `run_id`, `.git` folders excluded, has `sha(F)` or
      `sha(lf(F))`.
  - `allow_list_verdict(run_id, old_value) -> list(kind = "silent" | "askable" | "stop", rows, classes)` (silent: all
    gate; askable: none other, at least one outside; else stop); any error → `kind = "stop"` and a line in
    `logs\driver_errors.log`.
  - `accept_allow_list(run_id, verdict, fresh_stop, how = c("gate", "yes"), write = TRUE) -> list(warning = chr,
    log_line = chr, fields = list(outside_chain = chain_of(fresh_stop)))`. Warning:
    `<time> allow_list: <k> row(s) accepted (<j> for a gate stop, <m> by your Yes); rows <lines>`. With `write = TRUE`
    it appends the warning to `outside_warnings`, logs the line and writes `fields`; with `write = FALSE` it only
    returns them.
- Test helper: `vouch_in_test(fx, file, sha = file_sha256(file)) -> int` appends `<sha>\t<normalised absolute
  path>\t<time>` to both `Sys.getenv("RELAY_ALLOW")` and `<RELAY_STATE>/guard/oc_data_guard_allow.tsv` (creating the
  latter with `ALLOW_HEADER`), returns the row number.

- [ ] **Step 1: Failing unit tests** in `test-checks.R` (private `RELAY_WORK` where other runs are involved):
  - `allow_list_fp holds the md5 and the size`; `absent` and a directory → `"absent"`.
  - `allow_list_rows reads one appended row`; `from absent: header then a row is ok`;
    `not ok: a removed, an edited or a reordered row; a truncated file; 2 or 4 fields; a bad sha; a relative path; a bare
    md5 old value`.
  - `a last line without LF is read again after a pause` (mock `Sys.sleep`; the second read has the LF) → ok; still
    without → not ok.
  - `a vouched path with å, ä or ö is read and hashed` (UTF-8 file under a temp folder named `vouch-åäö`).
  - classification:
    - `a row for another run's hit file inside that run's folder is gate`;
    - `this run's own hit file inside its own folder is gate, though it is in its ws` (check B skipped);
    - `the same hit bytes vouched at a path outside every run folder are outside, not gate` (amendment 1);
    - `the CRLF and LF rows of one vouch of a CRLF copy inside the run folder are both gate`;
    - `a gate sha with a path holding other bytes is other`;
    - `a path in this run's ws or repo (other case, forward slashes) that no gate hit is other`;
    - `a sha equal to a file in ws, review or packet is other; a file only in ws\.git does not count`;
    - `a file gone since the vouch is other`; `another run's unreadable state adds no gate shas`.
  - `allow_list_verdict: all gate rows → silent; gate and outside rows → askable; any other row → stop`.
  - `accept_allow_list with write = FALSE writes nothing and returns the warning and fields`.
- [ ] **Step 2: Run** filter `^checks$`. Expected: the new tests FAIL; the known base failure stays.
- [ ] **Step 3: Implement** as the Interfaces say.
- [ ] **Step 4: Run** `^checks$`, then `^(drive|claude)$` (the new `allow_list` value must not break them).
  Expected: PASS (`checks`: the known base failure only). Do not run `^commands$` (about 22 minutes; Claude runs it at
  landing).

---

### Task 4: Apply the allow-list verdict in running runs (spec 6.4, 6.6)

Split from the original Task 3 on 2026-11-27 (Carl). Its line numbers are from before Task 2; re-anchor them in the
brief after Task 2 lands.

**Files:**
- Modify: `relay/R/checks.R` (`judge_allow_list()`; the comment at 432-439 for the before-round writes),
  `relay/R/driver.R` (`chain_moved()` 337, `outside_after()` 317, the before-records and `pre` at 442-449 and 594-597),
  `relay/R/claude.R` (the check inside the lock, 488), `relay/R/review.R` (a check before the review's `claude_call()`),
  `relay/R/commands.R` (`cut_round_compare()` 428, `driver_ended_changes()` 525)
- Test: `relay/tests/testthat/test-drive.R`, `relay/tests/testthat/test-claude.R`,
  `relay/tests/testthat/test-commands.R`

**Interfaces:**
- Consumes: `gate_shas_seen`, `ask_carl()` (Task 2); `allow_list_fp()`, `allow_list_rows()`, `allow_list_verdict()`,
  `accept_allow_list()`, `vouch_in_test()` (Task 3).
- Produces:
  - `judge_allow_list(run_id, changed, old_value, fresh_stop, where, ask = TRUE, write = TRUE) -> chr`: `changed`
    without `allow_list` when `allow_list` is its only label and the verdict is silent, or askable and `ask_carl()` says
    yes; otherwise `changed` as given. `ask = FALSE`: an askable verdict leaves `allow_list` in `changed`. (The
    takeover lock below calls `allow_list_verdict()` directly instead.) Dialog title `llm-relay run <id>: allow list`;
    text per spec 6.6 (rows with their paths).
  - `outside_after(..., accept_allow = TRUE)`.
- Call sites (spec 6.4):
  - `chain_moved()` (before a Qwen or Sonnet round): `judge_allow_list(..., where = "before round")`. When it accepted,
    the step re-reads the state (its new `pre`), takes the before-record again and runs `chain_changes()` on it; any
    label still changed is `outside_before` (no second judging).
  - `run_review()`, before its `claude_call()`: the same check and judging (no bracket there; writes are fine).
  - `claude_call()` lock: role `sonnet` (inside the takeover's bracket): a silent or askable `allow_list`-only change
    lets the call go ahead with nothing written; the bracket judges it afterwards. Role `review`: no acceptance (stop as
    today; the check just before the call has judged everything older).
  - `outside_after()`: when `accept_allow` and `allow_list` is the only stop-tier label in the difference,
    `judge_allow_list(..., where = "round")` after the after-record; its warning line after the comparison (F3).
  - `cut_round_compare()` passes `accept_allow = FALSE`; `driver_ended_changes()` does not judge.

- [ ] **Step 1: Failing run tests** in `test-drive.R` (`drive_fixture()`; another run made with `toy_run()` and given
  `gate_shas_seen = <sha of a file put in its review folder>`; dialog scenario files where the dialog matters):
  - `a vouch for another run's gate stop between rounds: the next round runs, no dialog, outside_warnings has counts and
    row numbers but no path, the chain is re-based, no run_state stop`.
  - `the same vouch during a Qwen round (plant_in_first_fix): no stop, no dialog`.
  - `an outside vouch during a Qwen round: dialog yes → no stop; no → an outside stop naming allow_list; exit2 → the same
    stop`.
  - `an outside vouch before a review call: dialog yes → the review runs; no → outside_before`.
  - `an outside vouch inside the takeover's lock: the call is made, nothing written in the lock; the bracket after it
    asks`.
  - `a change between the accepted check and the re-taken before-record (settings.json written by a mock of
    outside_fingerprints' second call) is outside_before`.
  - `a vouch plus a changed settings.json: a stop naming both labels, no dialog, the chain not re-based`.
  - `a removed allow-list row during a round: an outside stop, no dialog`.
  - `no vouched path appears in outside_warnings, driver.log, driver_errors.log, runs.tsv or any packet file`
    (a vouched path holding `VOUCH-PATH-MARKER`, checked after the scenarios above).
- [ ] **Step 2: Failing test** in `test-commands.R`: `a cut round with only a gate-stop vouch still stops at continue
  (no acceptance in the cut-round check)`.
- [ ] **Step 3: Run** filters `^drive$`, `^claude$`, `^commands$`, `^review$`. Expected: the new tests FAIL.
- [ ] **Step 4: Implement** as the Interfaces say; update the comment at `checks.R:432-439` for the before-round writes.
- [ ] **Step 5: Run** the four filters, then `^(checks|gate|dialog|briefing|programs)$`. Expected: PASS (`checks`: the
  known base failure only).

**Live check after landing (Claude and Carl):** a toy run; during its first Qwen round Carl vouches an unrelated file
in opencode; at the round's end the real dialog appears from the real driver; Yes → the run goes on.

Task 5 calls `allow_list_verdict()`, `accept_allow_list(write = FALSE)` and `ask_carl()` from `continue`.

---

### Task 5: The check at `continue`, the dialog for outside stops, and `relay.R vouch` (spec 6.7, amendments 3-4)

**Files:**
- Modify: `relay/R/commands.R` (`cmd_continue()` 547, `resume_plan()` 284, new `cmd_vouch()`), `relay/R/briefing.R`
  (the general gate body, lines 497-519 only), `relay/R/programs.R` (program `vouch`), `relay/tests/testthat/setup.R`
  (global `vouch` fake)
- Create: `relay/tests/fakes/fake_vouch.R`
- Test: `relay/tests/testthat/test-commands.R` (existing tests that continue an `outside` stop rely on the global
  dialog fake answering yes), `relay/tests/testthat/test-briefing.R`, `relay/tests/testthat/test-programs.R` (eleven
  programs)

**Interfaces:**
- Consumes: `allow_list_verdict()`, `accept_allow_list(write = FALSE)`, `chain_changes()`, `ask_carl()`,
  `gate_shas_seen`, `OUTSIDE_GLOSS`, `last_gate_hits()`.
- Produces:
  - `continue_outside_check(run_id, st) -> list(fields = <named list>, lines = <chr>, warning = <chr>)` or
    `list(msg = <chr>)`. Runs for stop kinds `carl`, `gate`, `harness`, `ceiling` whose `stop$names` is empty (else
    returns empty fields). `fields` holds `outside_chain` and `fingerprints` from one `outside_fingerprints()` call when
    something was accepted.
  - The `outside` branch of `resume_plan()` asks `ask_carl()` before it re-takes the record: title `llm-relay run <id>:
    continue`, text naming the stop's labels with glosses and "Has this been looked at, and should the run go on?". No or
    error → `list(msg = "run <id>: nothing was restarted: you did not confirm the outside change(s) in the dialog. Look
    at them, then run continue again.")`.
  - Program `vouch`: `real_program("vouch")` = `c(<node>, <ROOT>\guard\oc_data_guard_vouch.mjs)`; in
    `REFUSED_IN_TEST`. `fake_vouch.R` mimics the guard script: when its argument's path is already in the state allow
    list it prints `Already vouched ...` and adds nothing; otherwise it appends a row for the argument to `RELAY_ALLOW`
    and the state allow list and prints `Vouched: 1 file`. It counts calls.
  - `cmd_vouch(run_id) -> exit status`: refused (2) unless the run is stopped with stop kind `gate`. Targets: the hits
    of the last gate run (`last_gate_hits()`) that name a file inside the run folder (tree hits resolved against
    `review\`, packet hits as recorded), whose current sha is in `stop$gate_shas`, unique. For each, `run_prog("vouch",
    <absolute path>)` (the guard's dialog confirms each). After each, it checks that the allow list now holds a row
    with the file's sha (either line-ending form): the guard's `isVouched()` accepts a path vouched at older content
    and then adds no row ("Already vouched"; seen 2026-11-27 on BiancaTransfer and b1-t7; fixed in the guard task).
    Prints only `vouch: <k> of <n> file(s) vouched; <a> not added by the guard (an older version of the file was
    vouched at the same path: a known guard bug, fixed in the next task); <m> hit(s) a vouch cannot clear (lines added
    in the diff, or a file name)`. Exit 0.

Behaviour of `continue_outside_check()` (spec 6.7 steps 1-6): an error or `outside_record` → skip (one fixed driver-log
line). Only a silent `allow_list` change → accept, line `continue: accepted <k> new allow-list row(s) vouching the
file(s) the gate stopped on (rows <lines>)`. Anything else changed → `ask_carl()` once, title `llm-relay run <id>:
continue`, text naming every changed label with its gloss and, for the allow list, the appended rows with paths, or "a
row was removed or edited". Yes → accept, line `continue: you confirmed the changes to <labels>`, warning `<time>
confirmed by Carl at continue: <labels>`. No or error → `msg` = `run <id>: nothing was restarted: <labels> changed
outside the workspace while the run was stopped and you did not confirm it. Look at it, then run continue again.`
`cmd_continue()` runs it after `resume_plan()` and **before** the `--note` file is written and before
`answer_continue_check()`; its fields and warning join the plan's single `update_state()`; on `msg`, exit status 2 and
nothing written.

General gate-stop briefing (briefing.R 497-519 only; the answer and review-to-Qwen bodies say a vouch cannot clear them
and stay as they are), exact lines added under the options:
- `To vouch for the matched file(s), PowerShell: Rscript C:/Users/carbr446/Dev/llm-relay/relay.R vouch <run id>`
  (the relay root as `relay_root()` gives it, forward slashes).
- `Then continue, PowerShell: Rscript C:/Users/carbr446/Dev/llm-relay/relay.R continue <run id>`
- `continue accepts those vouches by itself and says so. Hits on lines added in the diff cannot be vouched: edit the
  file instead.`

- [ ] **Step 1: Failing tests** in `test-commands.R`:
  - `gate stop on a REPORT.md hit; relay.R vouch vouches packet\REPORT.md; continue prints the acceptance line, no
    dialog, the driver starts, and the review runs without an outside stop` (end to end with `drive_here()`; the Qwen
    report text holds `XQ12345`, as in `test-briefing.R:365`).
  - `relay.R vouch: refused unless stopped on a gate; vouches only hit files inside the run folder whose sha is in
    stop$gate_shas; counts a diff added-line hit as not clearable; prints no path` (`VOUCH-PATH-MARKER` in a hit file
    name stays out of the output).
  - `relay.R vouch on a hit file whose path was vouched at older content reports it as not added by the guard, and
    continue then asks the dialog` (vouch the file, change its content, gate stop, `cmd_vouch()`).
  - `the same row on a carl stop asks the dialog`.
  - `claude_skills changed while stopped: dialog yes → outside_chain and fingerprints re-taken, the warning line, the
    driver starts; dialog no → exit status 2 and state.json byte-identical`.
  - `a removed allow-list row while stopped asks the dialog; no → refused`.
  - `continue of an outside stop asks the dialog: yes → as today; no → refused, nothing written`.
  - `a refusal comes before the --note file is written and before the answer scan`.
  - `outside_record, stopped_by_carl, a running run with a dead driver and a harness stop naming outside labels: no new
    check, today's behaviour`.
  - `an old-format allow_list record (bare md5) with an appended row asks the dialog`.
  - `the continue output and the warning name no vouched path`.
- [ ] **Step 2: Failing test** in `test-briefing.R`: `the general gate-stop briefing gives the vouch and continue lines
  for PowerShell with the run id`; `the answer and review-to-Qwen gate bodies are unchanged`.
- [ ] **Step 3: Run** filters `^commands$`, `^briefing$`, `^programs$`. Expected: the new tests FAIL.
- [ ] **Step 4: Implement** as the Interfaces say; `relay.R` dispatches `vouch` to `cmd_vouch()` as it does the other
  commands (check `parse_command_args()`).
- [ ] **Step 5: Run** the three filters, then the full suite. Expected: PASS except the known `checks` base failure.

**After landing (Claude and Carl):** one live gate stop on a toy run with a REPORT.md hit: Carl runs the briefing's
`relay.R vouch` line (the guard's dialog), then its `continue` line; the acceptance line shows, and the run reaches its
review without an outside stop.
