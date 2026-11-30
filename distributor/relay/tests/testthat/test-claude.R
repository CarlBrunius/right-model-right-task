# Task 8: the Claude calls (review: Opus, read-only, in the packet folder with the review tree added and deny rules for
# the tree's entries outside push_dirs; takeover: Sonnet with the verified allow and deny lists), the machine-wide lock,
# the packet re-check inside it, and the stream-json parser. Every claude start is fake_claude.R (setup.R); nothing
# here starts the real claude or sends anything to a model.

norm_path <- function(x) tolower(normalizePath(x, winslash = "/", mustWork = FALSE))

init_line <- '{"type":"system","subtype":"init","cwd":"C:\\\\x","session_id":"sess-init-1","model":"claude-opus-5-5","tools":["Read"]}'
result_line <- function(text = "VERDICT: approved", is_error = "false", subtype = "success", session = "sess-res-1") {
  paste0('{"type":"result","subtype":"', subtype, '","is_error":', is_error, ',"num_turns":7,"result":"', text,
         '","session_id":"', session, '","usage":{"input_tokens":3,"cache_creation_input_tokens":34102,',
         '"cache_read_input_tokens":1200,"output_tokens":456}}')
}
tool_result_line <- function(text, is_error = "true") {
  paste0('{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"', text,
         '","is_error":', is_error, ',"tool_use_id":"toolu_1"}]},"session_id":"sess-init-1"}')
}

# --- parse_stream ---------------------------------------------------------------------------------------------------

test_that("parse_stream reads session, usage and text", {
  f <- stream_file(c('{"type":"system","subtype":"hook_started","session_id":"sess-init-1"}', init_line,
                     '{"type":"assistant","message":{"content":[{"type":"text","text":"looking"}]}}',
                     result_line("All good.\\nVERDICT: approved")), crlf = TRUE)
  s <- parse_stream(f)
  expect_equal(s$session, "sess-res-1")
  expect_equal(s$model, "claude-opus-5-5")
  expect_equal(s$text, "All good.\nVERDICT: approved")
  expect_false(s$is_error)
  expect_equal(s$usage, c(input = 3, cache_write = 34102, cache_read = 1200, output = 456))
  expect_equal(s$turns, 7)
  expect_false(s$hook_error); expect_equal(s$guard_blocks, 0L)
  expect_true(s$ok)
  # the session id comes from system/init when the result line has none
  f2 <- stream_file(c(init_line, sub(',"session_id":"sess-res-1"', "", result_line(), fixed = TRUE)))
  expect_equal(parse_stream(f2)$session, "sess-init-1")
  # a session id that could read as an option is not taken
  f3 <- stream_file(c(init_line, result_line(session = "--dangerously-skip-permissions")))
  expect_equal(parse_stream(f3)$session, "sess-init-1")
})

test_that("a stream without a result line is not ok", {
  f <- stream_file(c(init_line, '{"type":"assistant","message":{"content":[{"type":"text","text":"VERDICT: approved"}]}}'))
  s <- parse_stream(f)
  expect_false(s$ok)
  expect_equal(s$session, "sess-init-1")
  expect_true(all(is.na(s$usage)))
  expect_false(parse_stream(stream_file(character()))$ok)
  expect_false(parse_stream(file.path(tempdir(), "no-such-stream.jsonl"))$ok)
  # a garbled last line: the result is not there
  expect_false(parse_stream(stream_file(c(init_line, substr(result_line(), 1, 60))))$ok)
})

test_that("is_error is not ok even with text", {
  expect_false(parse_stream(stream_file(c(init_line, result_line(is_error = "true"))))$ok)
  expect_true(parse_stream(stream_file(c(init_line, result_line(is_error = "true"))))$is_error)
  # T8.3: the result's subtype must be success
  expect_false(parse_stream(stream_file(c(init_line, result_line(subtype = "error_max_turns"))))$ok)
  # an empty or blank verdict text
  expect_false(parse_stream(stream_file(c(init_line, result_line(text = ""))))$ok)
  expect_false(parse_stream(stream_file(c(init_line, result_line(text = "  \\n "))))$ok)
  # is_error missing is not read as false
  no_flag <- sub('"is_error":false,', "", result_line(), fixed = TRUE)
  expect_false(parse_stream(stream_file(c(init_line, no_flag)))$ok)
  # only the last result line counts
  expect_false(parse_stream(stream_file(c(init_line, result_line(), result_line(is_error = "true"))))$ok)
})

test_that("a stream with a hook error is not ok even with a verdict", {
  hook <- tool_result_line("PreToolUse:Read hook error: [node guard.js]: failed; blocking because Git Bash wasn't found")
  s <- parse_stream(stream_file(c(init_line, hook, result_line())))
  expect_true(s$hook_error); expect_false(s$ok)
  # the same in the list form of tool_result content
  listed <- paste0('{"type":"user","message":{"content":[{"type":"tool_result","content":[{"type":"text","text":',
                   '"PreToolUse:Grep Hook Error: failed"}],"is_error":true}]}}')
  expect_true(parse_stream(stream_file(c(init_line, listed, result_line())))$hook_error)
})

test_that("an egress-guard refusal is counted, not a hook error", {
  guard <- tool_result_line(paste0("PreToolUse:Read hook error: [node llm-egress-guard.js]: BLOCKED by llm-egress-guard ",
                                   "[R4/outside-push-dirs]\\nC:/w/review/devel/a.R"))
  s <- parse_stream(stream_file(c(init_line, guard, guard, result_line())))
  expect_false(s$hook_error); expect_equal(s$guard_blocks, 2L); expect_true(s$ok)
  # a guard refusal does not hide a broken hook elsewhere in the stream
  hook <- tool_result_line("PreToolUse:Read hook error: failed; blocking because Git Bash wasn't found")
  s2 <- parse_stream(stream_file(c(init_line, guard, hook, result_line())))
  expect_true(s2$hook_error); expect_equal(s2$guard_blocks, 1L); expect_false(s2$ok)
  # "hook error" in the model's own text or a system notice is not a tool result
  said <- '{"type":"assistant","message":{"content":[{"type":"text","text":"a hook error happened"}]}}'
  notice <- '{"type":"system","subtype":"notification","key":"stop-hook-error","text":"Stop hook error occurred"}'
  expect_false(parse_stream(stream_file(c(init_line, said, notice, result_line())))$hook_error)
})

# --- permission paths and deny rules ----------------------------------------------------------------------------------

test_that("perm_path gives the //c/ form, also for paths with spaces", {
  expect_equal(perm_path("C:\\Users\\me\\AppData\\Local\\llm-relay-work\\r1\\review"),
               "//c/Users/me/AppData/Local/llm-relay-work/r1/review")
  expect_equal(perm_path("C:\\Users\\me\\OneDrive - Uppsala universitet\\x"), "//c/Users/me/OneDrive - Uppsala universitet/x")
  expect_equal(perm_path("D:/a//b/"), "//d/a/b")
  expect_error(perm_path("relative\\dir"), "absolute")
  expect_error(perm_path("\\\\server\\share\\x"), "absolute")
  expect_error(perm_path("C:\\a\\..\\b"), "\\.\\.")
  # characters a permission pattern would not read literally
  for (bad in c("C:\\a[1]\\b", "C:\\a{x}", "C:\\a(b)", "C:\\a,b")) expect_error(perm_path(bad), "cannot", info = bad)
})

test_that("review_deny_rules mirrors the guard's push_dirs rule", {
  tree <- make_tree(file.path(withr::local_tempdir(), "review"))
  expect_setequal(review_deny_rules(tree, c("analysis", "src", "doc")), paste0("Read(", perm_path(tree),
    c("/CLAUDE.md)", "/devel/**)", "/scenario/**)", "/.git/**)")))
  # .git is denied even without a .git folder, and even if push_dirs named it
  tree2 <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = c("src", ".git"), files = character(),
                     dirs = "src")
  expect_equal(review_deny_rules(tree2, c("src", ".git")), paste0("Read(", perm_path(tree2), "/.git/**)"))
  # the guard's exception list, in any case
  tree3 <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = "src",
                     files = c("ReadMe.MD", ".GitIgnore", ".gitattributes"), dirs = c("src", ".Claude"))
  expect_equal(review_deny_rules(tree3, "src"), paste0("Read(", perm_path(tree3), "/.git/**)"))
})

test_that("review_deny_rules is empty without sync.conf and errors without push_dirs", {
  plain <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = NULL)
  expect_identical(review_deny_rules(plain, NULL), character())
  # base declared no push_dirs
  empty <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = character())
  expect_error(review_deny_rules(empty, character()), "no push_dirs")
})

test_that("review_deny_rules refuses a review tree whose sync.conf differs from base's (T8.1)", {
  pd <- c("analysis", "src", "doc")
  # deleted in the tree
  gone <- make_tree(file.path(withr::local_tempdir(), "review"))
  unlink(file.path(gone, "sync.conf"))
  expect_error(review_deny_rules(gone, pd), "sync.conf is gone")
  # widened in the tree: devel added to push_dirs
  wide <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = c(pd, "devel"))
  expect_error(review_deny_rules(wide, pd), "sync.conf declares other push_dirs")
  # added in the tree when base had none
  added <- make_tree(file.path(withr::local_tempdir(), "review"))
  expect_error(review_deny_rules(added, NULL), "sync.conf but the source had none")
  # a sync.conf folder is not a sync.conf
  sdir <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = NULL)
  dir.create(file.path(sdir, "sync.conf"))
  expect_error(review_deny_rules(sdir, pd), "sync.conf is gone")
  # same push_dirs in another order, a comment, CRLF and a later duplicate key that the guard would read last
  same <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = NULL)
  writeBin(charToRaw("# c\r\npush_dirs = devel\r\npush_dirs =  doc\tsrc analysis \r\nother = 1\r\n"), file.path(same, "sync.conf"))
  expect_true(length(review_deny_rules(same, pd)) > 0)
  # the guard reads the last push_dirs line: here it widens
  last <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = NULL)
  write_lf(c("push_dirs = analysis src doc", "push_dirs = analysis src doc devel"), file.path(last, "sync.conf"))
  expect_error(review_deny_rules(last, pd), "sync.conf declares other push_dirs")
})

test_that("parse_push_dirs reads sync.conf as the guard does", {
  nbsp <- intToUtf8(0xA0)
  expect_equal(parse_push_dirs(c("# push_dirs = x", "  push_dirs = a  b", "push_dirs=c d")), c("c", "d"))
  expect_equal(parse_push_dirs(paste0("push_dirs = a", nbsp, "b")), c("a", "b"))   # JS \s includes U+00A0
  expect_equal(parse_push_dirs("push_dirs ="), character())
  expect_null(parse_push_dirs(c("# nothing", "other = 1")))
  expect_null(parse_push_dirs("Push_Dirs = a"))   # the key is case-sensitive in the guard
  expect_equal(parse_push_dirs("x # push_dirs = a"), NULL)   # no '=' key match: key is 'x # push_dirs'
  # lines are split on \r?\n only, as the guard's split(/\r?\n/): a lone CR stays inside the line (round 1, I1)
  expect_equal(parse_push_dirs("push_dirs = src doc devel\rpush_dirs = src doc\n"),
               c("src", "doc", "devel", "push_dirs", "=", "src", "doc"))
  expect_equal(parse_push_dirs("# c\r\npush_dirs = a b\r\n"), c("a", "b"))
  expect_equal(parse_push_dirs(paste0(intToUtf8(0xFEFF), "push_dirs = a")), "a")   # JS trim() drops a BOM
})

test_that("a lone-CR sync.conf in the review tree is read as the guard reads it and refused (round 1, I1)", {
  t <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = NULL)
  writeBin(charToRaw("push_dirs = src doc devel\rpush_dirs = src doc\n"), file.path(t, "sync.conf"))
  expect_error(review_deny_rules(t, c("src", "doc")), "declares other push_dirs")
  # NUL bytes and invalid UTF-8 are refused, not guessed
  writeBin(as.raw(c(0x70, 0x00, 0x0a)), file.path(t, "sync.conf"))
  expect_error(review_deny_rules(t, c("src", "doc")), "NUL")
  writeBin(as.raw(c(0x70, 0xff, 0x0a)), file.path(t, "sync.conf"))
  expect_error(review_deny_rules(t, c("src", "doc")), "UTF-8")
})

test_that("review_deny_rules is not bypassed by case, spaces, hidden entries, links or a missing push_dir", {
  # case: an entry matches push_dirs case-insensitively, as in the guard; a denied entry keeps its on-disk name
  t1 <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = c("src", "Doc"), files = character(),
                  dirs = c("SRC", "doc", "Devel"))
  expect_setequal(review_deny_rules(t1, c("src", "Doc")), paste0("Read(", perm_path(t1), c("/Devel/**)", "/.git/**)")))
  # an entry with spaces is denied under its own name
  t2 <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = "src", files = "old notes.txt",
                  dirs = c("src", "old stuff"))
  expect_setequal(review_deny_rules(t2, "src"),
                  paste0("Read(", perm_path(t2), c("/old notes.txt)", "/old stuff/**)", "/.git/**)")))
  # hidden entries (a dot name and the Windows hidden attribute) are listed and denied
  t3 <- make_tree(file.path(withr::local_tempdir(), "review"), push_dirs = "src", files = c(".secret", "hid.txt"),
                  dirs = "src")
  r <- run_prog("powershell", c("-NoProfile", "-Command", sprintf("attrib +h '%s'", file.path(t3, "hid.txt"))), wd = t3)
  expect_equal(r$status, 0L)
  expect_setequal(review_deny_rules(t3, "src"), paste0("Read(", perm_path(t3), c("/.secret)", "/hid.txt)", "/.git/**)")))
  # a push_dir missing from the tree: no rule for it, no error
  t4 <- make_tree(file.path(withr::local_tempdir(), "review"), files = character(), dirs = "src")
  expect_equal(review_deny_rules(t4, c("analysis", "src", "doc")), paste0("Read(", perm_path(t4), "/.git/**)"))
  # a junction at the top level (in push_dirs or not) is refused: its target is outside the tree
  outside <- withr::local_tempdir()
  write_lf("secret", file.path(outside, "s.txt"))
  for (name in c("src", "elsewhere")) {
    t5 <- make_tree(file.path(withr::local_tempdir(), "review"), files = character(), dirs = character())
    r <- run_prog("powershell", c("-NoProfile", "-Command",
                                  sprintf("New-Item -ItemType Junction -Path '%s' -Target '%s' | Out-Null",
                                          file.path(t5, name), outside)), wd = t5)
    expect_equal(r$status, 0L)
    e <- expect_error(review_deny_rules(t5, c("analysis", "src", "doc")), "link", info = name)
    expect_false(grepl(name, conditionMessage(e), fixed = TRUE))   # entry names are Qwen's: never in a message
  }
  # an entry name a permission pattern would not read literally
  t6 <- make_tree(file.path(withr::local_tempdir(), "review"), files = character(), dirs = c("src", "x[1]"))
  e6 <- expect_error(review_deny_rules(t6, c("analysis", "src", "doc")), "cannot")
  expect_false(grepl("x[1]", conditionMessage(e6), fixed = TRUE))
})

# --- the takeover lists -----------------------------------------------------------------------------------------------

test_that("SONNET_DISALLOWED is every shell allow rule of the user settings, read at call time", {
  d <- withr::local_tempdir()
  withr::local_envvar(RELAY_CLAUDE_DIR = d)
  write_lf(c('{"permissions": {',
             '  "allow": ["Bash(npx gsd-core *)", "Read(.planning/*)", "PowerShell(Get-ChildItem *)", "Edit(STATE.md)"],',
             '  "deny": ["Bash(qwentin guard override*)"]}}'), file.path(d, "settings.json"))
  expect_equal(sonnet_disallowed(), c("Bash(npx gsd-core *)", "PowerShell(Get-ChildItem *)"))
  # read again at each call: a rule added later is denied too, and a bare Bash allow rule is denied
  write_lf('{"permissions": {"allow": ["Bash", "Bash(npx gsd-core *)"]}}', file.path(d, "settings.json"))
  expect_equal(sonnet_disallowed(), c("Bash", "Bash(npx gsd-core *)"))
  unlink(file.path(d, "settings.json"))
  expect_identical(sonnet_disallowed(), character())
  write_lf("{ not json", file.path(d, "settings.json"))
  expect_error(sonnet_disallowed(), "settings.json")
})

test_that("SONNET_ALLOWED is the verified list with the workspace filled in", {
  expect_equal(sonnet_allowed("C:\\w\\run 1\\ws"),
               c("Edit(//c/w/run 1/ws/**)", "Write(//c/w/run 1/ws/**)", "Bash(Rscript:*)", "Bash(git:*)"))
})

# --- review calls -----------------------------------------------------------------------------------------------------

test_that("review calls are read-only", {
  fx <- claude_fixture("ok {OK}")
  r <- claude_call(fx$id, "review1", "review", "Review the packet.", fx$p$packet)
  argv <- claude_args(fx)
  expect_true(all(c("--tools", "Read,Grep,Glob", "--permission-mode", "dontAsk") %in% argv))
  expect_equal(flag_values(argv, "--tools"), "Read,Grep,Glob")
  expect_false(any(grepl("Bash|Edit|Write", argv[which(argv == "--tools") + 1])))
  expect_false("--allowedTools" %in% argv)
  expect_false(any(grepl("allowedtools", argv, ignore.case = TRUE) & argv != "--disallowedTools"))
  expect_equal(flag_values(argv, "--model"), "opus"); expect_equal(flag_values(argv, "--effort"), "high")
  expect_equal(flag_values(argv, "--max-turns"), "60")
  expect_equal(flag_values(argv, "--output-format"), "stream-json"); expect_true("--verbose" %in% argv)
  expect_equal(flag_values(argv, "--setting-sources"), "user"); expect_true("--strict-mcp-config" %in% argv)   # T8.2
  expect_equal(argv[1:2], c("-p", "Review the packet."))
  expect_true(r$ok); expect_equal(r$text, "VERDICT: approved"); expect_equal(r$rc, 0L)
})

test_that("review calls run in the packet dir with the review dir added", {
  fx <- claude_fixture("ok {OK}")
  claude_call(fx$id, "review1", "review", "Review the packet.", fx$p$packet)
  expect_equal(norm_path(claude_probe(fx)$cwd), norm_path(fx$p$packet))
  expect_equal(flag_values(claude_args(fx), "--add-dir"), fx$p$review)
  # a review started anywhere else would read that folder without any rule: refused, nothing sent
  expect_error(claude_call(fx$id, "review2", "review", "x", fx$p$ws), "packet")
  expect_equal(claude_calls(fx), 1L)
})

test_that("a review of an ungoverned tree has no deny list; a governed one gets the tree's deny rules", {
  fx <- claude_fixture("ok {OK}\nok {OK}")
  claude_call(fx$id, "review1", "review", "x", fx$p$packet)
  expect_false("--disallowedTools" %in% claude_args(fx, 1))
  make_tree(fx$p$review)
  update_state(fx$id, push_dirs = c("analysis", "src", "doc"))
  claude_call(fx$id, "review2", "review", "x", fx$p$packet)
  expect_setequal(flag_values(claude_args(fx, 2), "--disallowedTools"),
                  paste0("Read(", perm_path(fx$p$review), c("/CLAUDE.md)", "/devel/**)", "/scenario/**)", "/.git/**)")))
})

test_that("a review is refused when the review tree's sync.conf changed; nothing is sent", {
  fx <- claude_fixture("ok {OK}")
  make_tree(fx$p$review, push_dirs = c("analysis", "src", "doc", "devel"))
  update_state(fx$id, push_dirs = c("analysis", "src", "doc"))
  expect_error(claude_call(fx$id, "review1", "review", "x", fx$p$packet), "sync.conf declares other push_dirs")
  expect_equal(claude_calls(fx), 0L)
})

test_that("CLAUDECODE is not passed to claude", {
  fx <- claude_fixture("ok {OK}")
  withr::local_envvar(CLAUDECODE = "1", CLAUDE_CODE_ENTRYPOINT = "cli")
  claude_call(fx$id, "review1", "review", "x", fx$p$packet)
  pr <- claude_probe(fx)
  expect_equal(pr$CLAUDECODE, "<unset>"); expect_equal(pr$CLAUDE_CODE_ENTRYPOINT, "<unset>")
  expect_false(identical(pr$CLAUDE_CODE_GIT_BASH_PATH, "<unset>"))   # FACTS fact 3: the hook needs it
  expect_equal(norm_path(pr$HOME), norm_path(Sys.getenv("USERPROFILE")))
})

test_that("a long prompt goes to a file in the packet, named by the label", {
  fx <- claude_fixture("ok {OK}\nok {OK}")
  long <- strrep("review this carefully. ", 1200)
  claude_call(fx$id, "review1", "review", long, fx$p$packet)
  pf <- file.path(fx$p$packet, "PROMPT-review1.md", fsep = "\\")
  expect_true(file.exists(pf))
  expect_equal(paste(readLines(pf, warn = FALSE), collapse = "\n"), long)
  argv <- claude_args(fx)
  expect_match(argv[2], "PROMPT-review1.md", fixed = TRUE); expect_lt(nchar(argv[2]), 1000)
  # a takeover's prompt file goes to the packet too, never to ws (T8.5)
  claude_call(fx$id, "sonnet1", "sonnet", long, fx$p$ws)
  expect_true(file.exists(file.path(fx$p$packet, "PROMPT-sonnet1.md")))
  expect_length(list.files(fx$p$ws, pattern = "PROMPT", recursive = TRUE, all.files = TRUE), 0L)
})

test_that("resume adds --resume <id>; an id that is not a plain session id is refused", {
  fx <- claude_fixture("ok {OK}")
  r <- claude_call(fx$id, "review1", "review", "x", fx$p$packet, resume = "1b2c-3d4e")
  expect_equal(flag_values(claude_args(fx), "--resume"), "1b2c-3d4e")
  expect_equal(r$session, "1b2c-3d4e")
  expect_error(claude_call(fx$id, "review2", "review", "x", fx$p$packet, resume = "--dangerously-skip-permissions"), "resume")
  expect_equal(claude_calls(fx), 1L)
})

test_that("a claude call writes one counted runs.tsv row with its usage", {
  fx <- claude_fixture("ok {OK}\nerror")
  claude_call(fx$id, "review1", "review", "x", fx$p$packet)
  r2 <- claude_call(fx$id, "review2", "review", "x", fx$p$packet)
  expect_false(r2$ok)
  rows <- utils::read.delim(fx$p$runs_tsv, stringsAsFactors = FALSE, na.strings = "NA")
  expect_equal(nrow(rows), 2L)
  expect_equal(rows$counted, c("yes", "yes")); expect_equal(rows$role, c("review", "review"))
  expect_equal(rows$label, c("review1", "review2"))
  expect_equal(rows$input[1], 12); expect_equal(rows$cache_write[1], 34102); expect_equal(rows$cache_read[1], 500)
  expect_equal(rows$output[1], 40); expect_equal(rows$turns[1], 3)
  expect_equal(rows$outcome, c("ok", "error"))
  expect_true(file.exists(file.path(fx$p$logs, "review1.jsonl"))); expect_true(file.exists(file.path(fx$p$logs, "review1.err")))
})

test_that("a call that is cut off by its cap or ends without a result is not ok", {
  fx <- claude_fixture("noresult\nhook; ok {OK}\nok {OK}; exit 1\nok {OK}; sleep 60")
  expect_false(claude_call(fx$id, "r1", "review", "x", fx$p$packet)$ok)
  h <- claude_call(fx$id, "r2", "review", "x", fx$p$packet)
  expect_true(h$hook_error); expect_false(h$ok)
  expect_false(claude_call(fx$id, "r3", "review", "x", fx$p$packet)$ok)   # a non-zero exit after a result
  # a call that wrote a full success result and was then killed by its cap (M5, round 1)
  withr::local_envvar(RELAY_CLAUDE_CAP_S = "4")
  t <- claude_call(fx$id, "r4", "review", "x", fx$p$packet)
  expect_true(t$timed_out); expect_true(is.na(t$rc)); expect_false(t$ok)
  expect_true(parse_stream(file.path(fx$p$logs, "r4.jsonl"))$ok)   # the stream alone looked fine
  expect_lt(t$seconds, 30)
  rows <- utils::read.delim(fx$p$runs_tsv, stringsAsFactors = FALSE, na.strings = "NA")
  expect_equal(rows$outcome, c("no_result", "hook_error", "failed", "timeout"))
  # the rule itself, independent of run_prog() reporting a timed-out call with status NA
  expect_false(call_ok(list(ok = TRUE), list(timed_out = TRUE, status = 0L)))
  expect_false(call_ok(list(ok = TRUE), list(timed_out = FALSE, status = 1L)))
  expect_false(call_ok(list(ok = FALSE), list(timed_out = FALSE, status = 0L)))
  expect_true(call_ok(list(ok = TRUE), list(timed_out = FALSE, status = 0L)))
})

test_that("a takeover is refused when ws's sync.conf differs from base's; nothing is sent", {
  fx <- claude_fixture("ok {OK}")
  make_tree(fx$p$ws, push_dirs = c("analysis", "src", "doc", "devel"))
  update_state(fx$id, push_dirs = c("analysis", "src", "doc"))
  expect_error(claude_call(fx$id, "sonnet1", "sonnet", "x", fx$p$ws), "declares other push_dirs")
  expect_equal(claude_calls(fx), 0L)
})

test_that("user settings that open file tools outside the working folders refuse the call (M3, round 1)", {
  fx <- claude_fixture("ok {OK}")
  sf <- file.path(Sys.getenv("RELAY_CLAUDE_DIR"), "settings.json")
  bad <- list(abs = "Read(//c/Users/secret/**)", home = "Read(~/notes/**)", settings_rel = "Grep(/projects/**)",
              up = "Edit(../other/**)", drive = "Write(C:/x/**)", bare = "Glob")
  for (nm in names(bad)) {
    write_lf(sprintf('{"permissions": {"allow": ["Bash(npx gsd-core *)", "%s"]}}', bad[[nm]]), sf)
    e <- expect_error(claude_call(fx$id, paste0("r", nm), "review", "x", fx$p$packet), "refusing the claude call", info = nm)
    pattern <- sub("^[A-Za-z]+\\(?(.*?)\\)?$", "\\1", bad[[nm]])
    if (nzchar(pattern)) expect_false(grepl(pattern, conditionMessage(e), fixed = TRUE), info = nm)   # never quotes a rule
  }
  write_lf('{"permissions": {"allow": [], "additionalDirectories": ["C:/data"]}}', sf)
  e <- expect_error(claude_call(fx$id, "radd", "sonnet", "x", fx$p$ws), "additionalDirectories")
  expect_false(grepl("C:/data", conditionMessage(e), fixed = TRUE))
  expect_equal(claude_calls(fx), 0L)
  # today's relative rules are fine (the edit is Carl's: recorded as the chain, as `continue` after an outside stop does)
  write_lf('{"permissions": {"allow": ["Read(.planning/*)", "Edit(STATE.md)", "Bash(npx gsd-core *)"]}}', sf)
  record_chain(fx$id)
  expect_true(claude_call(fx$id, "rok", "review", "x", fx$p$packet)$ok)
})

test_that("a stop-tier change since the chain record refuses the call inside the lock; nothing is sent (final review F1)", {
  fx <- claude_fixture("ok {OK}\nok {OK}")
  write_lf('{"permissions": {"allow": ["Bash(npx gsd-core *)"]}, "hooks": {}}', file.path(Sys.getenv("RELAY_CLAUDE_DIR"), "settings.json"))
  r <- claude_call(fx$id, "review1", "review", "x", fx$p$packet)
  expect_false(r$ok)
  expect_equal(r$outside, "claude_settings")
  expect_equal(claude_calls(fx), 0L)
  expect_false(file.exists(fx$p$runs_tsv))                                            # no call, no runs.tsv row
  expect_match(log_text(fx$p$driver_log), "claude call review1: not made; changed outside the workspace since the last check: claude_settings")
  # no chain record at all fails closed
  update_state(fx$id, outside_chain = NULL)
  expect_equal(claude_call(fx$id, "review2", "review", "x", fx$p$packet)$outside, "outside_record")
  expect_equal(claude_calls(fx), 0L)
  # the same world recorded again: the call goes out
  record_chain(fx$id)
  expect_true(claude_call(fx$id, "review3", "review", "x", fx$p$packet)$ok)
  expect_equal(claude_calls(fx), 1L)
})

test_that("a set CLAUDE_CONFIG_DIR refuses the call (M8, round 1)", {
  fx <- claude_fixture("ok {OK}")
  withr::local_envvar(CLAUDE_CONFIG_DIR = withr::local_tempdir())
  expect_error(claude_call(fx$id, "r1", "review", "x", fx$p$packet), "CLAUDE_CONFIG_DIR")
  expect_equal(claude_calls(fx), 0L)
})

# --- takeover calls ---------------------------------------------------------------------------------------------------

test_that("takeover calls get exactly the verified allow and deny lists", {
  fx <- claude_fixture("ok {OK}")
  # a governed source: ws holds sync.conf (push_dirs analysis src doc), CLAUDE.md, devel/, scenario/, .git/
  make_tree(fx$p$ws)
  update_state(fx$id, push_dirs = c("analysis", "src", "doc"))
  r <- claude_call(fx$id, "sonnet1", "sonnet", "Take over.", fx$p$ws)
  argv <- claude_args(fx)
  allowed_arg <- flag_values(argv, "--allowedTools"); disallowed_arg <- flag_values(argv, "--disallowedTools")
  w <- perm_path(fx$p$ws)
  SONNET_ALLOWED_FILLED <- c(paste0("Edit(", w, "/**)"), paste0("Write(", w, "/**)"), "Bash(Rscript:*)", "Bash(git:*)")
  # ruling I4 (round 1): the fixture settings.json's two shell rules, then ws's deny rules (as for a review of ws)
  SONNET_DISALLOWED <- c("Bash(npx gsd-core *)", "PowerShell(Get-ChildItem *)",
                         paste0("Read(", w, "/CLAUDE.md)"), paste0("Read(", w, "/devel/**)"),
                         paste0("Read(", w, "/scenario/**)"), paste0("Read(", w, "/.git/**)"))
  expect_equal(allowed_arg, SONNET_ALLOWED_FILLED)
  expect_equal(disallowed_arg[1:2], SONNET_DISALLOWED[1:2]); expect_setequal(disallowed_arg, SONNET_DISALLOWED)
  expect_length(disallowed_arg, 6L)
  expect_equal(flag_values(argv, "--tools"), "Read,Grep,Glob,Edit,Write,Bash")
  expect_equal(flag_values(argv, "--model"), "sonnet"); expect_equal(flag_values(argv, "--effort"), "high")
  expect_equal(flag_values(argv, "--max-turns"), "200"); expect_equal(flag_values(argv, "--permission-mode"), "dontAsk")
  expect_equal(flag_values(argv, "--setting-sources"), "user"); expect_true("--strict-mcp-config" %in% argv)
  expect_equal(flag_values(argv, "--add-dir"), fx$p$packet)   # T8.5
  expect_equal(flag_values(argv, "--output-format"), "stream-json"); expect_true("--verbose" %in% argv)
  pr <- claude_probe(fx)
  expect_equal(norm_path(pr$cwd), norm_path(fx$p$ws))
  expect_equal(norm_path(pr$TEMP), norm_path(fx$p$tmp)); expect_equal(norm_path(pr$R_LIBS), norm_path(fx$p$rlib))
  expect_true(r$ok)
  # a takeover started anywhere but ws is refused
  expect_error(claude_call(fx$id, "sonnet2", "sonnet", "x", fx$p$packet), "ws")
})

test_that("a takeover without shell allow rules in the user settings passes no --disallowedTools", {
  fx <- claude_fixture("ok {OK}")
  write_lf('{"permissions": {"allow": ["Read(.planning/*)"]}}', file.path(Sys.getenv("RELAY_CLAUDE_DIR"), "settings.json"))
  record_chain(fx$id)
  claude_call(fx$id, "sonnet1", "sonnet", "x", fx$p$ws)
  expect_false("--disallowedTools" %in% claude_args(fx))
})

# --- the lock ---------------------------------------------------------------------------------------------------------

test_that("the lock serialises two calls and records the wait", {
  fx <- claude_fixture("ok {OK}")   # for its private RELAY_STATE and fast poll
  a <- start_lock_child(4); b <- start_lock_child(4)
  withr::defer({ a$proc$kill_tree(); b$proc$kill_tree() })
  ra <- lock_child_result(a); rb <- lock_child_result(b)
  first <- if (ra[1] <= rb[1]) ra else rb; second <- if (ra[1] <= rb[1]) rb else ra
  expect_gte(second[1], first[2] - 0.05)   # the second held the lock only after the first let go
  expect_gt(second[3], 1)                   # and it recorded its wait
  expect_false(dir.exists(file.path(state_root(), "claude.lock")))
})

test_that("claude_call takes the lock itself and waits for a holder", {
  fx <- claude_fixture("ok {OK}")
  child <- start_lock_child(3)
  withr::defer(child$proc$kill_tree())
  wait_for_lock_holder()
  r <- claude_call(fx$id, "review1", "review", "x", fx$p$packet)
  held <- lock_child_result(child)
  expect_gte(claude_times(fx)[1], held[2] - 0.05)
  expect_gt(r$wait_s, 1)
  rows <- utils::read.delim(fx$p$runs_tsv, stringsAsFactors = FALSE, na.strings = "NA")
  expect_gt(rows$queue_wait_s, 1)
})

test_that("a stale lock from a dead pid is cleared", {
  fx <- claude_fixture("ok {OK}")
  lock <- file.path(state_root(), "claude.lock")
  dead <- processx::process$new(file.path(R.home("bin"), "Rscript.exe"), c("-e", "invisible(0)"))
  pid <- dead$get_pid(); created <- as.numeric(dead$get_start_time())
  dead$wait(30000)
  expect_false(pid_alive(pid, created))
  dir.create(lock); write_lock_owner(lock, pid, created, "old-run", "tok-dead")
  r <- within_seconds(15, with_claude_lock(fx$id, "inside"))
  expect_equal(r$value, "inside"); expect_lt(r$wait_s, 5)
  expect_false(dir.exists(lock))
  # a live pid whose create time does not match is a reused pid: dead too
  expect_true(pid_alive(Sys.getpid(), as.numeric(ps::ps_create_time(ps::ps_handle()))))
  expect_false(pid_alive(Sys.getpid(), 12345))
  dir.create(lock); write_lock_owner(lock, Sys.getpid(), 12345, "old-run", "tok-reused")
  expect_equal(within_seconds(15, with_claude_lock(fx$id, 42))$value, 42)
  expect_length(list.files(state_root(), pattern = "^claude\\.lock"), 0L)
})

test_that("the lock is not re-entrant: a nested take is an error, not a deadlock", {
  fx <- claude_fixture("ok {OK}")
  expect_error(within_seconds(15, with_claude_lock(fx$id, with_claude_lock(fx$id, 1))), "re-entrant")
  expect_false(dir.exists(file.path(state_root(), "claude.lock")))
  # an error inside the lock releases it
  expect_error(with_claude_lock(fx$id, stop("boom")), "boom")
  expect_false(dir.exists(file.path(state_root(), "claude.lock")))
})

test_that("a lock recorded before the last boot is stale even if its pid looks alive (I2, round 1)", {
  fx <- claude_fixture("ok {OK}")
  lock <- file.path(state_root(), "claude.lock")
  mock_relay_fn("pid_alive", function(pid, created = NULL) TRUE)   # e.g. the pid now belongs to another live process
  dir.create(lock); write_lock_owner(lock, 4242, machine_boot_time() - 100, "before-boot", "tok-old")
  expect_equal(within_seconds(15, with_claude_lock(fx$id, "taken"))$value, "taken")
  expect_false(dir.exists(lock))
})

test_that("a pid whose create time ps cannot read is not a lock holder (I2, round 1)", {
  fx <- claude_fixture("ok {OK}")
  mine <- self_created()
  expect_true(pid_alive(Sys.getpid(), mine))
  mock_relay_fn("process_create_time", function(pid) stop("os_error: cannot read the create time"))
  expect_false(pid_alive(Sys.getpid(), mine))
  lock <- file.path(state_root(), "claude.lock")
  dir.create(lock); write_lock_owner(lock, Sys.getpid(), mine + 1, "unreadable", "tok-unreadable")
  expect_equal(within_seconds(15, with_claude_lock(fx$id, 7))$value, 7)
})

test_that("waiting longer than RELAY_LOCK_MAX_WAIT_S is an error naming the holder's run (I2, round 1)", {
  fx <- claude_fixture("ok {OK}")
  withr::local_envvar(RELAY_LOCK_MAX_WAIT_S = "1")
  mock_relay_fn("pid_alive", function(pid, created = NULL) TRUE)
  lock <- file.path(state_root(), "claude.lock")
  dir.create(lock); write_lock_owner(lock, 4242, as.numeric(Sys.time()), "holder-run", "tok-live")
  expect_error(within_seconds(20, with_claude_lock(fx$id, 1)), "holder-run")
  expect_true(dir.exists(lock))   # a live holder's lock is never taken
  # the override is honoured in test mode only
  withr::local_envvar(RELAY_TEST = NA, TESTTHAT = NA, RELAY_FAKE_OPENCODE = NA, RELAY_FAKE_OCSTATS = NA,
                      RELAY_FAKE_CLAUDE = NA, RELAY_FAKE_TOAST = NA)
  expect_error(test_override("RELAY_LOCK_MAX_WAIT_S", CLAUDE_LOCK_MAX_WAIT_S), "outside test mode")
})

test_that("reading a lock owner file mid-rename muffles only its Permission-denied warning and still gives NULL (final fix 3)", {
  fx <- claude_fixture("ok {OK}")
  lock <- file.path(state_root(), "claude.lock")
  dir.create(lock); write_lock_owner(lock, 4242, 1, "a-run", "tok-x")
  real <- read_lines_lenient
  mock_relay_fn("read_lines_lenient", function(path) {
    warning("cannot open file 'owner': Permission denied"); stop("cannot open the connection")
  })
  expect_no_warning(o <- read_lock_owner(lock))
  expect_null(o)
  mock_relay_fn("read_lines_lenient", function(path) { warning("some other warning"); real(path) })
  expect_warning(o <- read_lock_owner(lock), "some other warning")
  expect_equal(o$token, "tok-x")
  unlink(lock, recursive = TRUE)
})

test_that("a stale lock that cannot be renamed away still ends at the cap, a harness error (Task 8 round 1, N1)", {
  fx <- claude_fixture("ok {OK}")
  withr::local_envvar(RELAY_LOCK_MAX_WAIT_S = "1")
  lock <- file.path(state_root(), "claude.lock")
  dir.create(lock); write_lock_owner(lock, 4242, 1, "dead-run", "tok-dead")       # stale: a long-dead owner
  mock_relay_fn("take_stale_lock", function(lock, stale_token) FALSE)           # the rename keeps failing
  expect_error(within_seconds(20, with_claude_lock(fx$id, 1)), "stale but could not be taken over")
  expect_true(dir.exists(lock))
})

test_that("user settings are checked trimmed and case-insensitively (Task 8 round 1, N2)", {
  fx <- claude_fixture("ok {OK}")
  sf <- file.path(Sys.getenv("RELAY_CLAUDE_DIR"), "settings.json")
  for (rule in c(" Read ", "read(//c/Users/secret/**)", "READ( //c/x/** )", " Glob(~/notes/**)", "edit (../x/**)")) {
    write_lf(sprintf('{"permissions": {"allow": [%s]}}', jsonlite::toJSON(rule, auto_unbox = TRUE)), sf)
    expect_error(check_user_settings(), "refusing the claude call", info = rule)
  }
  write_lf('{"permissions": {"allow": [" read(.planning/*) ", "Bash(npx gsd-core *)"]}}', sf)
  expect_true(check_user_settings())
})

test_that("take_stale_lock puts back a live holder's lock and removes only the stale one (I3, round 1)", {
  fx <- claude_fixture("ok {OK}")
  lock <- file.path(state_root(), "claude.lock")
  child <- start_lock_child(4)
  withr::defer(child$proc$kill_tree())
  wait_for_lock_holder()
  live <- read_lock_owner(lock)$token
  # judged stale under another (dead) token, but a live child holds the lock by the time of the rename
  expect_true(take_stale_lock(lock, "tok-judged-dead"))
  expect_true(dir.exists(lock)); expect_equal(read_lock_owner(lock)$token, live)
  expect_length(list.files(state_root(), pattern = "^claude\\.lock\\.stale-"), 0L)
  lock_child_result(child)
  # the token it judged dead: removed
  dir.create(lock); write_lock_owner(lock, 4242, 1, "dead-run", "tok-dead")
  expect_true(take_stale_lock(lock, "tok-dead"))
  expect_false(dir.exists(lock))
  expect_length(list.files(state_root(), pattern = "^claude\\.lock"), 0L)
  # nothing to rename: FALSE (the caller then waits a poll instead of spinning)
  expect_false(take_stale_lock(lock, "tok-dead"))
})

# --- the packet re-check (T8.7) -------------------------------------------------------------------------------------

packet_shas <- function(fx) {
  files <- file.path(fx$p$packet, list.files(fx$p$packet), fsep = "\\")
  stats::setNames(vapply(files, file_sha256, ""), files)
}

test_that("packet shas are re-checked inside the lock: a change while waiting sends nothing", {
  fx <- claude_fixture("ok {OK}")
  diff <- file.path(fx$p$packet, "DIFF.txt", fsep = "\\")
  shas <- packet_shas(fx)
  child <- start_lock_child(2, touch = diff)   # changes DIFF.txt just before it lets go
  withr::defer(child$proc$kill_tree())
  wait_for_lock_holder()
  expect_error(claude_call(fx$id, "review1", "review", "x", fx$p$packet, packet_sha = shas), "changed")
  expect_equal(claude_calls(fx), 0L)
  lock_child_result(child)
})

test_that("packet shas that match let the call through; a file not gated is refused", {
  fx <- claude_fixture("ok {OK}\nok {OK}")
  shas <- packet_shas(fx)
  long <- strrep("p ", 13000)   # its prompt file is this call's own, not a gated packet file
  expect_true(claude_call(fx$id, "review1", "review", long, fx$p$packet, packet_sha = shas)$ok)
  write_lf("planted", file.path(fx$p$packet, "EXTRA.md"))
  e <- expect_error(claude_call(fx$id, "review2", "review", "x", fx$p$packet, packet_sha = shas), "not gated")
  expect_false(grepl("EXTRA", conditionMessage(e), fixed = TRUE))
  # a missing gated file
  unlink(file.path(fx$p$packet, "EXTRA.md")); unlink(file.path(fx$p$packet, "DIFF.txt"))
  expect_error(claude_call(fx$id, "review3", "review", "x", fx$p$packet, packet_sha = shas), "changed")
  expect_equal(claude_calls(fx), 1L)
})
