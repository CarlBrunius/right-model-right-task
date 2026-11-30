# Task 6: the send gate (relay/R/gate.R). Most tests replace node with a fake (RELAY_FAKE_NODE, scoped with withr)
# that prints a chosen JSON line and exit code; one end-to-end test runs the real scanner (relay/node/gate_scan.mjs)
# with a temp policy and allow list (RELAY_POLICY, RELAY_ALLOW). Identifiers are synthetic (shape XQ[0-9]{5}).

# A run (brief + state + review folder, no workspace) and its packet folder with one prompt file and a DIFF.txt.
gate_run <- function(env = parent.frame()) {
  id <- toy_run(workspace_source(env = env), env = env)
  p <- run_paths(id)
  dir.create(p$packet, showWarnings = FALSE)
  write_lf("Review the change.", file.path(p$packet, "PROMPT-review.md"))
  write_lf("BASE: 1  HEAD: 2", file.path(p$packet, "DIFF.txt"))
  id
}

read_tsv_lines <- function(path) if (file.exists(path)) readLines(path, warn = FALSE, encoding = "UTF-8") else character()

# --- gate_class -----------------------------------------------------------------------------------------------------

test_that("gate_class accepts class a and refuses b, c, d and every other spelling", {
  dir <- withr::local_tempdir()
  repo <- list(dir = "C:/nowhere", base = "0000000")
  cls <- function(...) gate_class(read_brief(fixture_brief(repo, dir, ...)))
  expect_identical(cls(), "pass")                                   # the fixture says class: a
  for (v in c("b", "c", "d", "A", "\"a\"", "a # note", "")) expect_identical(cls(set = list(class = v)), "refused", info = v)
  expect_identical(cls(drop = "class"), "refused")
  expect_identical(cls(set = list(class = "d"), add = "class: a"), "refused")   # a second class line
  expect_identical(cls(add = "class: a"), "refused")                            # repeated, even when both say a
})

# --- gate_packet: exit codes and output ---------------------------------------------------------------------------

test_that("gate_packet maps exit 0, 1, 2 and garbage output to pass, hit, error, error", {
  id <- gate_run()
  p <- run_paths(id)
  prompt <- file.path(p$packet, "PROMPT-review.md")
  hit <- list(c(file = prompt, shape = "xq"))
  cases <- list(
    list(gate_json("pass", files = list(c(file = prompt, sha = strrep("a", 64)))), 0L, "pass"),
    list(gate_json("hit", hits = hit), 1L, "hit"),
    list(gate_json("error", error = "cannot read egress policy"), 2L, "error"),
    list("this is not JSON\n", 0L, "error"),
    list("", 0L, "error"),
    list(gate_json("pass"), 1L, "error"),                 # exit code and status disagree
    list(gate_json("hit"), 1L, "error"),                  # a hit without hits
    list(gate_json("pass", hits = hit), 0L, "error"),     # a pass with hits
    list(paste0(gate_json("pass"), gate_json("pass")), 0L, "error"),   # two lines
    list(gate_json("hit", hits = hit), 3L, "error")       # any other exit code
  )
  for (k in seq_along(cases)) {
    withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(cases[[k]][[1]], cases[[k]][[2]]))
    r <- gate_packet(id, "review", files = prompt)
    expect_identical(r$result, cases[[k]][[3]], info = paste("case", k))
  }
  r <- withr::with_envvar(c(RELAY_FAKE_NODE = fake_node_script(gate_json("error", error = "policy failed to load"), 2L)),
                          gate_packet(id, "review", files = prompt))
  expect_identical(r$error, "gate scanner: policy failed to load")
  expect_length(read_tsv_lines(p$gate_tsv), length(cases) + 2L)   # header + one row per call
})

test_that("ruling I1: only fixed error messages and safe shape names come back; details go to gate_stderr.log", {
  id <- gate_run()
  p <- run_paths(id)
  prompt <- file.path(p$packet, "PROMPT-review.md")
  # an error text outside the closed list is withheld; stderr goes to the log only
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("error", error = "shape XQ54321 will not compile"), 2L,
                                                         stderr = "detail: pattern (XQ67890 will not compile\n"))
  r <- gate_packet(id, "review", files = prompt)
  expect_identical(r$result, "error")
  expect_identical(r$error, "gate scanner: error (message withheld)")
  expect_match(paste(read_tsv_lines(file.path(p$logs, "gate_stderr.log")), collapse = "\n"), "XQ67890", fixed = TRUE)
  # a shape name outside the safe set makes the output unusable (an error), never a logged name
  bad <- list(c(file = prompt, shape = "XQ 54321!"))
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("hit", hits = bad), 1L))
  r2 <- gate_packet(id, "review", files = prompt)
  expect_identical(r2$result, "error")
  expect_identical(r2$error, "gate scanner output unusable")
  logged <- c(read_tsv_lines(p$gate_tsv), read_tsv_lines(file.path(p$logs, "gate_hits.tsv")))
  expect_false(any(grepl("XQ", logged, fixed = TRUE)))
  for (e in c(r$error, r2$error)) expect_true(e %in% GATE_ERRORS, info = e)
})

test_that("R-side failures give fixed messages too; the detail goes to gate_stderr.log", {
  id <- gate_run()
  p <- run_paths(id)
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("pass"), 0L))
  absent <- file.path(p$packet, "XQ54321-absent.md")
  r <- gate_packet(id, "review", files = absent)
  expect_identical(r$error, "packet file not found")
  expect_match(paste(read_tsv_lines(file.path(p$logs, "gate_stderr.log")), collapse = "\n"), "XQ54321-absent", fixed = TRUE)
  expect_false(any(grepl("XQ54321", read_tsv_lines(p$gate_tsv), fixed = TRUE)))
})

test_that("a relative packet path is resolved against the run folder, checked and scanned there (M2)", {
  id <- gate_run()
  p <- run_paths(id)
  args_file <- withr::local_tempfile()
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("pass"), 0L, args_file))
  withr::local_dir(withr::local_tempdir())                     # R's own working folder holds no packet/
  r <- gate_packet(id, "review", files = "packet/PROMPT-review.md", diff_file = "packet/DIFF.txt")
  expect_identical(r$result, "pass")
  a <- readLines(args_file)
  expect_identical(a[which(a == "--") + 1L], file.path(p$run, "packet", "PROMPT-review.md", fsep = "\\"))
  expect_identical(a[which(a == "--diff") + 1L], file.path(p$run, "packet", "DIFF.txt", fsep = "\\"))
  # a relative path that exists only in R's working folder is not found in the run folder
  dir.create("packet"); write_lf("x", file.path("packet", "only-here.md"))
  expect_identical(gate_packet(id, "review", files = "packet/only-here.md")$error, "packet file not found")
})

test_that("gate_packet passes the session dirs, manifest, diff and files to the scanner, and returns its shas", {
  local_gate_policy()
  id <- gate_run()
  p <- run_paths(id)
  prompt <- file.path(p$packet, "PROMPT-review.md")
  diff <- file.path(p$packet, "DIFF.txt")
  args_file <- withr::local_tempfile()
  out <- gate_json("pass", files = list(c(file = prompt, sha = strrep("a", 64)), c(file = diff, sha = strrep("b", 64))))
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(out, 0L, args_file))
  r <- gate_packet(id, "review", files = prompt, diff_file = diff)
  expect_identical(r$result, "pass")
  expect_identical(r$shas, stats::setNames(c(strrep("a", 64), strrep("b", 64)), c(prompt, diff)))
  a <- readLines(args_file)
  expect_match(a[1], "gate_scan\\.mjs$")
  expect_identical(a[2], "files")
  flag <- function(name) a[which(a == name) + 1L]
  repo <- read_brief(p$brief)$fields$repo
  # A7: the source repo's shape names are trusted, the review tree's (Qwen can write them) are not
  expect_identical(normalizePath(flag("--trusted-session-dir")), normalizePath(repo))
  expect_identical(normalizePath(flag("--session-dir")), normalizePath(p$review))
  expect_equal(sum(a == "--session-dir"), 1L); expect_equal(sum(a == "--trusted-session-dir"), 1L)
  expect_identical(normalizePath(flag("--diff")), normalizePath(diff))
  expect_identical(normalizePath(flag("--manifest"), mustWork = FALSE), normalizePath(p$manifest, mustWork = FALSE))
  expect_identical(flag("--policy"), native_path(Sys.getenv("RELAY_POLICY")))
  expect_identical(flag("--allow"), native_path(Sys.getenv("RELAY_ALLOW")))
  expect_identical(normalizePath(a[which(a == "--") + 1L]), normalizePath(prompt))   # files come after --
})

test_that("gate.tsv rows carry shape names but no file paths; gate_hits.tsv carries the paths", {
  id <- gate_run()
  p <- run_paths(id)
  prompt <- file.path(p$packet, "PROMPT-review.md")
  hits <- list(c(file = prompt, shape = "xq"), c(file = paste0(file.path(p$packet, "DIFF.txt"), " > R/zz_secret_name.R"),
                                                 shape = "personnummer"))
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("hit", hits = hits), 1L))
  r <- gate_packet(id, "review", files = prompt)
  expect_identical(r$result, "hit")
  expect_identical(r$hits$shape, c("xq", "personnummer"))
  gate <- read_tsv_lines(p$gate_tsv)
  expect_identical(gate[1], paste(GATE_TSV_COLUMNS, collapse = "\t"))
  row <- strsplit(gate[2], "\t", fixed = TRUE)[[1]]
  expect_identical(row[2:7], c(id, "review", "a", "hit", "2", "xq,personnummer"))
  expect_false(any(grepl("PROMPT-review|zz_secret_name|packet", gate)))
  hl <- read_tsv_lines(file.path(p$logs, "gate_hits.tsv"))
  expect_identical(hl[1], paste(GATE_HITS_COLUMNS, collapse = "\t"))
  expect_length(hl, 3L)
  expect_true(any(grepl("PROMPT-review.md", hl, fixed = TRUE)))
  expect_true(any(grepl("zz_secret_name", hl, fixed = TRUE)))
})

test_that("a brief changed since the start is an error and nothing is scanned", {
  id <- gate_run()
  p <- run_paths(id)
  args_file <- withr::local_tempfile()
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("pass"), 0L, args_file))
  write_lf(sub("^class: a$", "class: XQ54321", read_text_lines(p$brief)), p$brief)   # tampered, sha not updated
  r <- gate_packet(id, "review", files = file.path(p$packet, "PROMPT-review.md"))
  expect_identical(r$result, "error")
  expect_identical(r$error, "brief.md changed since the run started")
  expect_false(file.exists(args_file))
  expect_match(read_tsv_lines(p$gate_tsv)[2], "\treview\t\\?\terror\t0\t$")   # M1: class not read from it
  expect_false(any(grepl("XQ54321", read_tsv_lines(p$gate_tsv), fixed = TRUE)))
})

test_that("the tree gates log the class only while brief.md has its starting sha (A7)", {
  id <- gate_run()
  p <- run_paths(id)
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("pass"), 0L))
  gate_review_tree(id)
  expect_match(read_tsv_lines(p$gate_tsv)[2], "\treview_tree\ta\tpass\t")
  write_lf(sub("^class: a$", "class: XQ54321", read_text_lines(p$brief)), p$brief)   # tampered, sha not updated
  gate_review_tree(id)
  gate_workspace(id)
  rows <- read_tsv_lines(p$gate_tsv)
  expect_match(rows[3], "\treview_tree\t\\?\t"); expect_match(rows[4], "\tgate_ws\t\\?\t")
  expect_false(any(grepl("XQ54321", rows, fixed = TRUE)))
})

test_that("a packet whose brief says class d is refused at the packet: an error, nothing scanned", {
  id <- gate_run()
  p <- run_paths(id)
  write_lf(sub("^class: a$", "class: d", read_text_lines(p$brief)), p$brief)
  update_state(id, brief_sha = file_sha256(p$brief))
  args_file <- withr::local_tempfile()
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("pass"), 0L, args_file))
  r <- gate_packet(id, "review", files = file.path(p$packet, "PROMPT-review.md"))
  expect_identical(r$result, "error")
  expect_match(r$error, "class")
  expect_false(file.exists(args_file))
  expect_match(read_tsv_lines(p$gate_tsv)[2], "\treview\td\terror\t")
})

test_that("a packet file that does not exist is an error before the scanner runs", {
  id <- gate_run()
  p <- run_paths(id)
  args_file <- withr::local_tempfile()
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("pass"), 0L, args_file))
  expect_identical(gate_packet(id, "review", files = file.path(p$packet, "absent.md"))$result, "error")
  expect_identical(gate_packet(id, "review", files = character(), diff_file = NULL)$result, "error")
  expect_false(file.exists(args_file))
})

# --- the hit shas (option A, Task 2) -------------------------------------------------------------------------------

test_that("parse_gate_output keeps sha and lf_sha per hit and NA where absent", {
  a <- strrep("a", 64); b <- strrep("b", 64)
  x <- parse_gate_output(1L, gate_json("hit", hits = list(
    c(file = "R/a.R", shape = "xq", sha = a, lf_sha = b),
    c(file = "R/b.R", shape = "xq"),
    c(file = "packet/DIFF.txt > R/c.R", shape = "xq", sha = a))))
  expect_identical(x$result, "hit")
  expect_identical(x$hits$file, c("R/a.R", "R/b.R", "packet/DIFF.txt > R/c.R"))
  expect_identical(x$hits$sha, c(a, NA, a))
  expect_identical(x$hits$lf_sha, c(b, NA, NA))
  # a pass with no hits: the columns exist and are empty
  y <- parse_gate_output(0L, gate_json("pass"))
  expect_identical(names(y$hits), c("file", "shape", "sha", "lf_sha"))
  expect_identical(y$hits$sha, character())
  expect_identical(names(empty_hits()), c("file", "shape", "sha", "lf_sha"))
})

test_that("a malformed sha or lf_sha makes the output unusable", {
  a <- strrep("a", 64)
  bad <- list(
    list(c(file = "R/a.R", shape = "xq", sha = strrep("A", 64))),        # uppercase hex
    list(c(file = "R/a.R", shape = "xq", sha = "abc")),                   # too short
    list(c(file = "R/a.R", shape = "xq", sha = 123)),                     # not a string
    list(file = "R/a.R", shape = "xq", sha = c(a, a)),                   # two values
    list(c(file = "R/a.R", shape = "xq", lf_sha = strrep("g", 64)))       # not hex
  )
  for (k in seq_along(bad)) {
    x <- parse_gate_output(1L, gate_json("hit", hits = bad[[k]]))
    expect_identical(x$result, "error", info = paste("case", k))
    expect_identical(x$error, "gate scanner output unusable", info = paste("case", k))
  }
  # a hit without the keys at all still parses (NA where absent)
  x <- parse_gate_output(1L, gate_json("hit", hits = list(c(file = "R/a.R", shape = "xq"))))
  expect_identical(x$result, "hit")
  expect_identical(x$hits$sha, NA_character_)
  expect_identical(x$hits$lf_sha, NA_character_)
})

test_that("gate_hit_shas returns the unique shas of both columns", {
  a <- strrep("a", 64); b <- strrep("b", 64)
  hits <- data.frame(file = c("R/a.R", "R/b.R", "R/c.R"), shape = "xq",
                     sha = c(a, NA, a), lf_sha = c(NA, b, NA), stringsAsFactors = FALSE)
  expect_identical(gate_hit_shas(hits), c(a, b))
  expect_identical(gate_hit_shas(data.frame(file = "R/a.R", shape = "xq",
                                            sha = a, lf_sha = a, stringsAsFactors = FALSE)), a)
  expect_identical(gate_hit_shas(empty_hits()), character())
})

test_that("gate_hits.tsv keeps its five columns when hits carry shas", {
  id <- gate_run()
  p <- run_paths(id)
  prompt <- file.path(p$packet, "PROMPT-review.md")
  hits <- list(c(file = prompt, shape = "xq", sha = strrep("a", 64), lf_sha = strrep("b", 64)),
               c(file = "packet/DIFF.txt > R/zz.R", shape = "xq", sha = strrep("a", 64)))
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("hit", hits = hits), 1L))
  r <- gate_packet(id, "review", files = prompt)
  expect_identical(r$result, "hit")
  hl <- read_tsv_lines(file.path(p$logs, "gate_hits.tsv"))
  expect_identical(hl[1], paste(GATE_HITS_COLUMNS, collapse = "\t"))
  expect_true(all(vapply(strsplit(hl, "\t", fixed = TRUE), length, 0L) == 5L))
  expect_false(any(grepl(strrep("a", 16), hl, fixed = TRUE)))   # no sha or lf_sha in the tsv
})

test_that("the real scanner: a tree hit carries the scanned file's sha (option A)", {
  local_gate_policy()
  repo <- workspace_source(files = list("README.md" = "toy repository", "R/f.R" = paste0("f", 1:20, " <- ", 1:20),
                                        "doc/identifiers.tsv" = c("name\tpattern", "xq\tXQ[0-9]{5}")))
  id <- toy_run(repo)
  make_workspace(id)
  p <- run_paths(id)
  expect_identical(gate_workspace(id)$result, "pass")
  write_lf("id <- 'XQ12345'", file.path(p$ws, "R", "g.R"))
  snapshot(id, "round 1")
  t <- gate_review_tree(id)
  expect_identical(t$result, "hit")
  expect_identical(t$hits$file, "R/g.R")
  want <- file_sha256(file.path(p$review, "R", "g.R"))
  expect_identical(t$hits$sha, want)
  expect_identical(t$hits$lf_sha, want)
  expect_identical(gate_hit_shas(t$hits), want)
})

# --- policy and allow file ----------------------------------------------------------------------------------------

test_that("RELAY_POLICY and RELAY_ALLOW are refused outside test mode, and required for the real node in tests", {
  withr::local_envvar(RELAY_POLICY = "C:/x/policy.json", RELAY_ALLOW = "")
  withr::with_envvar(c(RELAY_TEST = "0", TESTTHAT = "false"),
                     expect_error(gate_policy_args(), "RELAY_POLICY"))
  withr::with_envvar(c(RELAY_TEST = "0", TESTTHAT = "false", RELAY_POLICY = "", RELAY_ALLOW = "C:/x/allow.tsv"),
                     expect_error(gate_policy_args(), "RELAY_ALLOW"))
  withr::with_envvar(c(RELAY_TEST = "0", TESTTHAT = "false", RELAY_POLICY = ""),
                     expect_identical(gate_policy_args(), character()))
  withr::with_envvar(c(RELAY_FAKE_NODE = ""), expect_error(gate_policy_args(), "temp"))
  withr::with_envvar(c(RELAY_FAKE_NODE = "", RELAY_ALLOW = "C:/x/allow.tsv"),
                     expect_identical(gate_policy_args(), c("--policy", "C:\\x\\policy.json", "--allow", "C:\\x\\allow.tsv")))
})

# --- gate_workspace and gate_review_tree (fake node) --------------------------------------------------------------

test_that("gate_workspace runs tree mode on the review folder, removes a stale manifest first, and logs gate_ws", {
  id <- gate_run()
  p <- run_paths(id)
  write_lf("stale\tmanifest", p$manifest)
  args_file <- withr::local_tempfile()
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("pass", unscannable = 2L), 0L, args_file))
  g <- gate_workspace(id)
  expect_identical(g$result, "pass")
  expect_identical(g$unscannable, 2L)
  expect_false(file.exists(p$manifest))                   # the fake wrote none; the stale one is gone
  a <- readLines(args_file)
  expect_identical(a[2], "tree")
  expect_identical(normalizePath(a[3]), normalizePath(p$review))
  expect_identical(normalizePath(a[which(a == "--manifest-out") + 1L], mustWork = FALSE), normalizePath(p$manifest, mustWork = FALSE))
  expect_false(any(c("--changed-only", "--unscannable-is-hit") %in% a))
  expect_match(read_tsv_lines(p$gate_tsv)[2], "\tgate_ws\ta\tpass\t0\t$")
})

test_that("gate_review_tree scans only what changed since base and counts new unscannable files as hits", {
  id <- gate_run()
  p <- run_paths(id)
  args_file <- withr::local_tempfile()
  hit <- list(c(file = "doc/fig.pdf", shape = "unscannable"))
  withr::local_envvar(RELAY_FAKE_NODE = fake_node_script(gate_json("hit", hits = hit), 1L, args_file))
  g <- gate_review_tree(id)
  expect_identical(g$result, "hit")
  expect_identical(g$hits$file, "doc/fig.pdf")
  a <- readLines(args_file)
  expect_identical(a[2:3], c("tree", p$review))
  expect_true(all(c("--changed-only", "--unscannable-is-hit") %in% a))
  expect_identical(a[which(a == "--manifest") + 1L], p$manifest)
  expect_false("--manifest-out" %in% a)
  expect_match(read_tsv_lines(p$gate_tsv)[2], "\treview_tree\ta\thit\t1\tunscannable$")
})

# --- end to end with the real scanner -----------------------------------------------------------------------------

test_that("the real scanner: base gate, review-tree gate and packet gate on a run", {
  local_gate_policy()
  repo <- workspace_source(files = list("README.md" = "toy repository", "R/f.R" = paste0("f", 1:20, " <- ", 1:20),
                                        "doc/identifiers.tsv" = c("name\tpattern", "xq\tXQ[0-9]{5}")))
  id <- toy_run(repo)
  make_workspace(id)
  p <- run_paths(id)

  g <- gate_workspace(id)
  expect_identical(g$result, "pass", info = g$error)
  man <- read_tsv_lines(p$manifest)
  expect_true(paste0("R/f.R\t", file_sha256(file.path(p$review, "R", "f.R"))) %in% man)
  expect_identical(gate_review_tree(id)$result, "pass")

  # Qwen adds a file holding an identifier: the review tree and the diff both carry it.
  write_lf(c("g <- 1", "id <- 'XQ12345'"), file.path(p$ws, "R", "g.R"))
  snapshot(id, "round 1")
  t <- gate_review_tree(id)
  expect_identical(t$result, "hit")
  expect_identical(t$hits$file, "R/g.R")
  dir.create(p$packet, showWarnings = FALSE)
  prompt <- file.path(p$packet, "PROMPT-review.md")
  diff <- file.path(p$packet, "DIFF.txt")
  write_lf("Review the change.", prompt)
  write_lf(diff_text(id, "base"), diff)
  r <- gate_packet(id, "review", files = prompt, diff_file = diff)
  expect_identical(r$result, "hit")
  expect_identical(unique(r$hits$shape), "xq")

  # The clean version passes, and the shas are those of the files as scanned.
  write_lf("g <- 1", file.path(p$ws, "R", "g.R"))
  snapshot(id, "round 2")
  write_lf(diff_text(id, "base"), diff)
  expect_identical(gate_review_tree(id)$result, "pass")
  r <- gate_packet(id, "review", files = prompt, diff_file = diff)
  expect_identical(r$result, "pass", info = r$error)
  expect_identical(unname(r$shas), c(file_sha256(prompt), file_sha256(diff)))

  logged <- c(read_tsv_lines(p$gate_tsv), read_tsv_lines(file.path(p$logs, "gate_hits.tsv")))
  expect_false(any(grepl("XQ12345", logged, fixed = TRUE)))
  expect_false(any(grepl("R/g.R", read_tsv_lines(p$gate_tsv), fixed = TRUE)))
  expect_true(any(grepl("R/g.R", read_tsv_lines(file.path(p$logs, "gate_hits.tsv")), fixed = TRUE)))
})
