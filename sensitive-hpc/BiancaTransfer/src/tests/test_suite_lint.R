# =============================================================================
# src/tests/test_suite_lint.R — the suite lints itself: no guard may swallow
# assertions in silence.
#
# THE FAILURE THIS EXISTS FOR. An `expect()` inside an `if (...)` whose condition
# turns out FALSE does not fail. It does not run. The block's assertions are
# absent, the runner prints `0 failed`, and nothing anywhere says a scenario was
# skipped. T-33 names this shape and names the grep; this is that grep, made
# permanent.
#
# It is not hypothetical. Scenario 21b in test_move_sh.R was copied from 21 and
# dropped 21's `expect(length(k21) == 1L, ...)` line on the way. Mutating the
# journal line in move.sh that both scenarios anchor to (2026-09-09) produced
# ONE failure naming 21, while 21b's five assertions vanished without a word and
# the pass count did not move. A count in a prose file is the only thing that
# would have caught that, and only if a human compared two numbers.
#
# WHY A LINT AND NOT A COUNT CHECK. A total-assertion check cannot be written
# honestly: the count legitimately varies with bash availability (292
# assertions), with whether this R has both sha256 implementations (2 on
# Windows, 3 on POSIX) and with the OS (2 more). That is four hand-maintained
# numbers, each going stale in silence the moment an assertion is added inside
# one of those blocks — the third-parser liability again. The syntactic cause is
# checkable; the arithmetic is not. Same reasoning as the SIGPIPE lint in
# test_move_sh.R, and the same warning applies: a lint nobody extends stops
# covering what gets written after it.
#
# FAIL CLOSED. A guard holding assertions must do ONE of three things:
#   1. be preceded by an assertion of the same condition  -- the majority idiom,
#      e.g. `expect(length(BID) == 1L, ...)` before `if (length(BID) == 1L)`;
#   2. announce the skip at run time -- bash_skip_note(), a cat()/message()
#      carrying "SKIPPED", or `expect(FALSE, "SKIPPED: n assertions ...")`;
#   3. carry `# GUARD-OK: <reason>` on its own line or the line above, for the
#      guards that are environmental or correct-by-design and can do neither.
# Anything else fails, which is the point: a new guard has to say which it is.
# =============================================================================

EXPECT_FNS <- c("expect", "expect_equal", "expect_error")

# Walk a call tree WITHOUT descending into function bodies: a guard inside a
# helper runs once per call and is not the silent-skip shape.
lint_walk <- function(e, f) {
  if (!is.call(e)) return(invisible(NULL))
  if (identical(e[[1]], as.name("function"))) return(invisible(NULL))
  f(e)
  for (i in seq_along(e)) {
    el <- tryCatch({ q <- e[[i]]; if (identical(q, quote(expr = ))) NULL else q },
                   error = function(...) NULL)
    if (!is.null(el) && is.call(el)) lint_walk(el, f)
  }
  invisible(NULL)
}

lint_n_expects <- function(e) {
  n <- 0L
  lint_walk(e, function(x) if (is.name(x[[1]]) && as.character(x[[1]]) %in% EXPECT_FNS)
                             n <<- n + 1L)
  n
}

lint_dp <- function(x) paste(deparse(x, width.cutoff = 500L), collapse = " ")

# Rule 2. Deliberately narrow: it recognises the three forms this suite actually
# uses and nothing else. A guard that explains itself in prose the lint cannot
# read must take rule 3 instead -- explicit beats a fuzzy pattern match, which is
# how the SIGPIPE lint's first version let three spellings through.
lint_announces <- function(e) {
  hit <- FALSE
  lint_walk(e, function(x) {
    fn <- if (is.name(x[[1]])) as.character(x[[1]]) else ""
    args <- vapply(as.list(x)[-1], function(a) if (is.character(a)) a else "", character(1))
    if (fn == "bash_skip_note") hit <<- TRUE
    if (fn %in% c("cat", "message") && any(grepl("SKIPPED", args, fixed = TRUE))) hit <<- TRUE
    if (fn %in% EXPECT_FNS && length(x) >= 2L && identical(x[[2]], FALSE) &&
        is.character(x[[length(x)]]) && grepl("SKIPPED", x[[length(x)]], fixed = TRUE))
      hit <<- TRUE
  })
  hit
}

# Rule 1. Textual identity of the deparsed condition, with expect_equal(a, b)
# read as `a == b` -- test_iris_scenario.R:308 uses that form and it is the same
# guarantee. Identity rather than a looser match, so that a precondition which
# asserts something ADJACENT to the guard does not count as covering it.
lint_guards <- function(prev, cond) {
  if (is.null(prev) || !is.call(prev) || !is.name(prev[[1]])) return(FALSE)
  fn <- as.character(prev[[1]])
  if (!(fn %in% EXPECT_FNS)) return(FALSE)
  target <- lint_dp(cond)
  if (fn == "expect_equal" && length(prev) >= 3L)
    return(identical(lint_dp(call("==", prev[[2]], prev[[3]])), target))
  identical(lint_dp(prev[[2]]), target)
}

# Rule 3. On the `if` line itself, or anywhere in the CONTIGUOUS comment block
# directly above it. Adjacency is the whole point -- deleting or moving the guard
# takes its licence with it -- but this file's house style is a multi-line prose
# comment, and requiring the marker on the last line of one would put the reason
# and its heading in different places. The block ends at the first line that is
# not a comment, so a marker cannot reach across code.
# The `tag` argument was added with section 3, which needs the identical
# adjacency rule for a different marker (NEG-OK). One implementation, so the two
# markers cannot drift into meaning subtly different things about adjacency.
lint_marked <- function(src, line, tag = "GUARD-OK") {
  if (is.na(line) || line < 1L || line > length(src)) return(FALSE)
  cand <- src[line]
  i <- line - 1L
  while (i >= 1L && grepl("^\\s*#", src[i])) { cand <- c(cand, src[i]); i <- i - 1L }
  any(grepl(paste0("#\\s*", tag, ":\\s*\\S"), cand))
}

# Returns one row per `if` that holds at least one assertion.
lint_scan <- function(path) {
  src <- readLines(path, warn = FALSE)
  ex  <- parse(path, keep.source = TRUE)
  refs <- utils::getSrcref(ex)
  out <- list()
  # A `{` block's srcref list carries an entry for the BRACE itself at position 1,
  # so it is one longer than the block's elements. Indexing it directly puts every
  # nested guard's line number one too low -- which reads as plausible and quietly
  # makes the GUARD-OK marker, whose whole mechanism is line adjacency, look at
  # the wrong line. Measured 2026-09-09, not assumed.
  block_lines <- function(b) {
    sr <- attr(b, "srcref")
    if (!is.null(sr) && length(sr) >= 2L)
      vapply(sr[-1], function(s) as.integer(s)[1], integer(1))
    else rep(NA_integer_, max(0L, length(b) - 1L))
  }
  scan <- function(exprs, lines) {
    for (i in seq_along(exprs)) {
      e <- exprs[[i]]
      if (!is.call(e) || identical(e[[1]], as.name("function"))) next
      if (identical(e[[1]], as.name("if"))) {
        n <- lint_n_expects(e)
        if (n > 0L) {
          ln <- lines[i]
          ok <- lint_guards(if (i > 1L) exprs[[i - 1L]] else NULL, e[[2]]) ||
                lint_announces(e) || lint_marked(src, ln)
          out[[length(out) + 1L]] <<- data.frame(
            file = basename(path), line = ln, n = n, ok = ok,
            cond = substr(lint_dp(e[[2]]), 1L, 60L), stringsAsFactors = FALSE)
        }
        for (k in seq.int(3L, length(e))) {
          br <- tryCatch(e[[k]], error = function(...) NULL)
          if (!is.null(br) && is.call(br) && identical(br[[1]], as.name("{")))
            scan(as.list(br)[-1], block_lines(br))
        }
      } else if (identical(e[[1]], as.name("{"))) {
        scan(as.list(e)[-1], block_lines(e))
      } else if (is.name(e[[1]]) && as.character(e[[1]]) %in% c("for", "while", "repeat")) {
        # A guard in a loop body swallows assertions exactly as one at the top
        # level does. Leaving loops out was not a decision -- it was an omission,
        # and it hid a third dead `if (!is.null(BASH))` in test_config.R.
        body <- e[[length(e)]]
        if (is.call(body) && identical(body[[1]], as.name("{")))
          scan(as.list(body)[-1], block_lines(body))
        else scan(list(body), as.integer(NA))
      }
    }
  }
  scan(as.list(ex), vapply(seq_along(ex), function(i) as.integer(refs[[i]])[1], integer(1)))
  if (!length(out)) return(NULL)
  do.call(rbind, out)
}

## --- positive controls, before the lint is trusted ---------------------------
# A lint that cannot return FALSE passes everything, which is the exact class of
# defect T-33 exists to find. These three drive lint_scan() over fixtures whose
# verdict is known, through the same code path as the real files.
.lintfx <- function(txt) {
  p <- tempfile(fileext = ".R")
  # Trailing LF, and writeBin rather than writeLines: a text connection would
  # translate to CRLF on Windows, and parse() warns on an incomplete final line.
  writeBin(charToRaw(paste0(paste(txt, collapse = "\n"), "\n")), p)
  on.exit(unlink(p), add = TRUE)
  lint_scan(p)
}

.bare <- .lintfx(c('x <- 1', 'if (x == 2) {', '  expect(TRUE, "swallowed")', '}'))
expect(identical(.bare$ok, FALSE),
       "POSITIVE CONTROL: an unguarded, unannounced, unmarked guard is FLAGGED -- without this the lint below could be passing vacuously")
expect_equal(.bare$n, 1L, "...and it reports how many assertions the guard holds")

.pre <- .lintfx(c('x <- 1', 'expect(x == 2, "precondition")', 'if (x == 2) {',
                  '  expect(TRUE, "covered")', '}'))
expect(identical(.pre$ok, TRUE), "NEGATIVE CONTROL: a matching precondition satisfies the lint")

.adj <- .lintfx(c('x <- 1', 'expect(x == 3, "asserts something else")', 'if (x == 2) {',
                  '  expect(TRUE, "still swallowed")', '}'))
expect(identical(.adj$ok, FALSE),
       "a precondition on a DIFFERENT condition does not count -- identity, not proximity")

.mark <- .lintfx(c('x <- 1', '# GUARD-OK: environmental, cannot be arranged here',
                   'if (x == 2) {', '  expect(TRUE, "declared")', '}'))
expect(identical(.mark$ok, TRUE), "a GUARD-OK marker on the line above satisfies the lint")

# A NESTED guard, with its marker on the `if` line itself, so that the brace entry
# in a block's srcref list -- which made every nested line number one too low --
# cannot come back unnoticed. Under the off-by-one this fixture reports line 3 and
# looks for the marker on lines 2 and 3, finds none, and both assertions fail.
.nest <- .lintfx(c('x <- 1', '{', '  y <- 2',
                   '  if (x == 2) {   # GUARD-OK: trailing marker, on the if line',
                   '    expect(TRUE, "nested")', '  }', '}'))
expect_equal(.nest$line, 4L,
             "a nested guard's reported line is its own `if` line, not the line before it")
expect(identical(.nest$ok, TRUE), "...so a marker trailing that same line is found")

.loop <- .lintfx(c('for (i in 1:2) {', '  if (i == 3) {', '    expect(TRUE, "in a loop body")',
                   '  }', '}'))
expect(identical(.loop$ok, FALSE),
       "a guard inside a for/while body is scanned too -- leaving loops out hid a dead guard in test_config.R")

# The marker may sit anywhere in the comment block above, which is how this file
# writes reasons; but the block must not reach across a line of code.
.blk <- .lintfx(c('x <- 1', '# GUARD-OK: the heading line', '# and the reason, continued',
                  '# over three lines', 'if (x == 2) {', '  expect(TRUE, "declared")', '}'))
expect(identical(.blk$ok, TRUE), "a GUARD-OK anywhere in the contiguous comment block above counts")

.far <- .lintfx(c('# GUARD-OK: stranded above a line of code', 'x <- 1',
                  'if (x == 2) {', '  expect(TRUE, "not declared")', '}'))
expect(identical(.far$ok, FALSE), "...but the block stops at the first non-comment line")

## --- the lint ----------------------------------------------------------------
.rows <- do.call(rbind, lapply(
  sort(list.files("src/tests", pattern = "^test_.*[.]R$", full.names = TRUE)), lint_scan))

# Vacuity guard: if the parse walked nothing -- a renamed directory, a changed
# helper name -- every assertion below would pass over an empty set.
expect(!is.null(.rows) && nrow(.rows) > 20L,
       paste("PRECONDITION: the lint actually found the suite's guards (found",
             if (is.null(.rows)) 0L else nrow(.rows), "expected > 20 )"))

.bad <- .rows[!.rows$ok, , drop = FALSE]
expect_equal(nrow(.bad), 0L,
             paste0("a guard holds assertions and does not account for not running -- ",
                    "give it a matching precondition assertion, announce the skip, or mark it ",
                    "`# GUARD-OK: <reason>`. Offenders: ",
                    paste0(.bad$file, ":", .bad$line, " (", .bad$n, " assertions, ",
                           .bad$cond, ")", collapse = "; ")))

# =============================================================================
# SECTION 2 (T-33, 2026-09-10) — the SKIP guard: `if (cond) next`.
#
# Section 1 finds an `if` that HOLDS assertions. It cannot see the other spelling
# of the same failure, and the difference is invisible in a diff:
#
#     for (x in xs) { if (cond) next;  expect(...) }      <- swallows, unseen
#     for (x in xs) { if (!cond) { expect(...) } }        <- swallows, seen
#
# The first form holds no assertions inside the `if`, so `lint_n_expects()`
# returns 0 and section 1 records nothing at all. Found in
# test_iris_scenario.R:216, where `if (U$hash_mode(rel) != "text") next` guarded
# five CRLF assertions over eight artifacts: reclassifying .tsv or .txt as binary
# would have taken all five away with the run still reporting `0 failed`.
#
# Same three ways out as section 1, because it is the same obligation.
# =============================================================================

# `next`, `break`, or a block containing only those.
#
# Matched on the DEPARSE, not on `is.name()`. R parses a bare `next` as a CALL,
# not a symbol (`typeof(quote(next))` is "language"), so the obvious
# `is.name(e) && as.character(e) == "next"` test is FALSE for every `next` there
# is -- which made the first version of this scanner return NULL for its own
# positive control. The control is the only reason that was noticed within a
# minute rather than shipping as a lint that flagged nothing.
# A block counts when its LAST statement is next/break, not only when it is the
# block's only statement. Requiring a bare `next` made escape route 2 -- announce
# the skip -- unreachable: writing `if (c) { cat("SKIPPED: ..."); next }` made the
# guard stop being recognised as a skip guard at all, so the lint fell silent for
# the wrong reason and a developer following the file's own instructions would
# have read that silence as approval.
lint_is_skip <- function(e) {
  d <- lint_dp(e)
  if (d %in% c("next", "break")) return(TRUE)
  if (is.call(e) && identical(e[[1]], as.name("{")) && length(e) >= 2L)
    return(lint_dp(e[[length(e)]]) %in% c("next", "break"))
  FALSE
}

# Rule 1 for a SKIP guard is the mirror image of rule 1 for a holding guard: the
# block runs when the condition is FALSE, so the precondition that covers it
# asserts the NEGATION. Both spellings are accepted -- `expect(!cond)` and, when
# the condition is a comparison, the flipped operator -- because writing
# `expect(!(hash_mode(rel) != "text"))` to satisfy a lint would be worse code
# than the thing it certifies.
lint_skip_covered <- function(prev, cond) {
  if (lint_guards(prev, cond)) return(TRUE)
  if (lint_guards(prev, call("!", cond))) return(TRUE)
  FLIP <- c("!=" = "==", "==" = "!=", "<" = ">=", ">=" = "<", ">" = "<=", "<=" = ">")
  if (is.call(cond) && is.name(cond[[1]]) && length(cond) == 3L) {
    op <- as.character(cond[[1]])
    if (!is.na(FLIP[op]))
      return(lint_guards(prev, call(unname(FLIP[op]), cond[[2]], cond[[3]])))
  }
  FALSE
}

lint_skip_scan <- function(path) {
  src <- readLines(path, warn = FALSE)
  ex  <- parse(path, keep.source = TRUE)
  out <- list()
  blines <- function(b) {
    sr <- attr(b, "srcref")
    if (!is.null(sr) && length(sr) >= 2L)
      vapply(sr[-1], function(s) as.integer(s)[1], integer(1))
    else rep(NA_integer_, max(0L, length(b) - 1L))
  }
  # Only a LOOP body can be skipped by `next`; `break` leaves one too. An `if
  # (cond) next` at the top level of a file is a syntax error in R, so there is
  # no non-loop case to worry about.
  scan_body <- function(exprs, lines, file) {
    for (i in seq_along(exprs)) {
      e <- exprs[[i]]
      if (!is.call(e) || !identical(e[[1]], as.name("if")) || length(e) < 3L) next
      if (!lint_is_skip(e[[3]])) next
      # How many assertions does this guard stand in front of?
      rest <- exprs[seq_len(length(exprs))[-seq_len(i)]]
      n <- sum(vapply(rest, function(x) if (is.call(x)) lint_n_expects(x) else 0L, integer(1)))
      if (n == 0L) next
      ln <- if (i <= length(lines)) lines[i] else NA_integer_
      ok <- lint_skip_covered(if (i > 1L) exprs[[i - 1L]] else NULL, e[[2]]) ||
            lint_announces(e) || lint_marked(src, ln)
      out[[length(out) + 1L]] <<- data.frame(
        file = file, line = ln, n = n, ok = ok,
        cond = substr(lint_dp(e[[2]]), 1L, 60L), stringsAsFactors = FALSE)
    }
  }
  walk_loops <- function(exprs, lines) {
    for (i in seq_along(exprs)) {
      e <- exprs[[i]]
      if (!is.call(e)) next
      hd <- if (is.name(e[[1]])) as.character(e[[1]]) else ""
      if (hd %in% c("for", "while", "repeat")) {
        body <- e[[length(e)]]
        if (is.call(body) && identical(body[[1]], as.name("{"))) {
          bl <- as.list(body)[-1]
          scan_body(bl, blines(body), basename(path))
          walk_loops(bl, blines(body))
        }
      } else if (hd %in% c("{", "if", "function", "<-", "=")) {
        for (k in seq_along(e)[-1]) {
          br <- tryCatch(e[[k]], error = function(...) NULL)
          if (!is.null(br) && is.call(br)) {
            if (identical(br[[1]], as.name("{"))) walk_loops(as.list(br)[-1], blines(br))
            else walk_loops(list(br), rep(NA_integer_, 1L))
          }
        }
      }
    }
  }
  refs <- utils::getSrcref(ex)
  walk_loops(as.list(ex), vapply(seq_along(ex), function(i) as.integer(refs[[i]])[1], integer(1)))
  if (!length(out)) return(NULL)
  do.call(rbind, out)
}

# =============================================================================
# SECTION 1b (T-33, 2026-09-10) — expect_error() must not pass on a broken test.
#
# All 58 expect_error() sites in this suite NAME the refusal they expect -- "a
# mode outside {text,binary}", "duplicate paths in the manifest". The original
# implementation asserted only that SOMETHING threw, so a typo in the test's own
# setup line passed, wearing the label of a refusal it never reached. The
# over-determined refusal at the R level.
#
# helpers.R now rejects the four error shapes that are unambiguously R saying the
# TEST is broken. These controls are what make that claim checkable: they drive
# real errors of each kind through the real expect_error(), and they must be run
# in a way that does not pollute the suite's tally -- hence the saved counters.
# =============================================================================
.ee_probe <- function(expr_fn) {
  p0 <- .TEST_STATE$pass; f0 <- .TEST_STATE$fail; m0 <- .TEST_STATE$msgs
  # Swallow the "  x " line the failing branch prints, so a control that is
  # SUPPOSED to fail does not look like a real failure scrolling past.
  tf <- tempfile(); sink(tf)
  res <- tryCatch(expr_fn(), error = function(e) NULL)
  sink(); unlink(tf)
  out <- list(passed = .TEST_STATE$pass - p0, failed = .TEST_STATE$fail - f0,
              msg = paste(setdiff(.TEST_STATE$msgs, m0), collapse = " "))
  .TEST_STATE$pass <- p0; .TEST_STATE$fail <- f0; .TEST_STATE$msgs <- m0
  out
}

.ee_real <- .ee_probe(function() expect_error(stop("the tool refuses: bad mode"), "a real refusal"))
expect_equal(.ee_real$passed, 1L, "expect_error still passes on a genuine refusal from the code under test")

.ee_typo <- .ee_probe(function() expect_error(no_such_object_xyz, "a refusal that never happened"))
expect_equal(.ee_typo$failed, 1L,
             "POSITIVE CONTROL: expect_error FAILS when the error is `object not found` -- a defect in the test, not a refusal")
expect(grepl("defect in this test", .ee_typo$msg, fixed = TRUE),
       "...and says so, rather than reporting the refusal it never reached")

.ee_fn <- .ee_probe(function() expect_error(no_such_function_xyz(1), "a refusal that never happened"))
expect_equal(.ee_fn$failed, 1L, "...likewise for `could not find function`")

.ee_arg <- .ee_probe(function() expect_error(sum(1, bad_arg_name = 2), "a refusal that never happened"))
expect_equal(.ee_arg$failed, 1L, "...and for `unused argument`, which is how a renamed parameter shows up")

.ee_none <- .ee_probe(function() expect_error(invisible(TRUE), "nothing was refused"))
expect_equal(.ee_none$failed, 1L, "NEGATIVE CONTROL: an expression that does NOT error still fails, as before")

## --- section 2 controls -------------------------------------------------------
.skipfx <- function(txt) {
  p <- tempfile(fileext = ".R")
  writeBin(charToRaw(paste0(paste(txt, collapse = "\n"), "\n")), p)
  on.exit(unlink(p), add = TRUE)
  lint_skip_scan(p)
}

.sk_bare <- .skipfx(c('for (x in 1:2) {', '  if (x == 3) next',
                      '  expect(TRUE, "swallowed by a next")', '}'))
expect(!is.null(.sk_bare) && identical(.sk_bare$ok, FALSE),
       "POSITIVE CONTROL: an unguarded `if (cond) next` in front of assertions is FLAGGED")
expect_equal(.sk_bare$n, 1L, "...and it reports how many assertions it stands in front of")

.sk_pre <- .skipfx(c('for (x in 1:2) {', '  expect(x != 3, "precondition")', '  if (x == 3) next',
                     '  expect(TRUE, "covered")', '}'))
expect(identical(.sk_pre$ok, TRUE),
       "a precondition asserting the NEGATION of the skip condition satisfies it -- the block runs when the condition is FALSE")

.sk_flip <- .skipfx(c('for (x in 1:2) {', '  expect(x == 2, "precondition, flipped operator")',
                      '  if (x != 2) next', '  expect(TRUE, "covered")', '}'))
expect(identical(.sk_flip$ok, TRUE),
       "...and `expect(a == b)` covers `if (a != b) next`, so satisfying the lint does not mean writing a double negative")

.sk_mark <- .skipfx(c('for (x in 1:2) {', '  # GUARD-OK: environmental',
                      '  if (x == 3) next', '  expect(TRUE, "declared")', '}'))
expect(identical(.sk_mark$ok, TRUE), "a GUARD-OK marker satisfies a skip guard too")

.sk_none <- .skipfx(c('for (x in 1:2) {', '  if (x == 3) next', '  y <- 1', '}'))
expect(is.null(.sk_none),
       "a skip guard standing in front of NO assertions is not reported -- the lint is about swallowed assertions, not about `next`")

.sk_break <- .skipfx(c('while (TRUE) {', '  if (done) break',
                       '  expect(TRUE, "swallowed by a break")', '}'))
expect(identical(.sk_break$ok, FALSE), "`break` swallows exactly as `next` does")

## --- section 2, the lint ------------------------------------------------------
# NO `nrow > n` PRECONDITION HERE, deliberately, and the reason is the opposite
# of the one in sections 1 and 3. Those scan real files that contain dozens of
# guards, so finding none would mean the scanner had broken; a count is the
# cheapest way to notice. This section legitimately finds ZERO rows in the whole
# suite -- the one offender it was written for was fixed the day it was found,
# and no other `if (cond) next` in the suite stands in front of assertions. A
# count assertion here would be a hand-maintained number that is correct only
# while the suite happens to contain an offender, which is exactly backwards.
#
# What stands in for it is the six fixtures above: they drive lint_skip_scan()
# through the same code path and prove it can still return a row, an `ok = FALSE`
# and a count. If the scanner breaks, they fail. Verified 2026-09-10 by stubbing
# lint_is_skip() to FALSE -- the fixtures fail, this assertion does not.
.srows <- do.call(rbind, lapply(
  sort(list.files("src/tests", pattern = "^test_.*[.]R$", full.names = TRUE)), lint_skip_scan))
.sbad <- if (is.null(.srows)) .srows[0, , drop = FALSE] else .srows[!.srows$ok, , drop = FALSE]
expect_equal(if (is.null(.srows)) 0L else nrow(.sbad), 0L,
             paste0("a skip guard (`if (cond) next`) stands in front of assertions and does not ",
                    "account for not running -- assert the negation of its condition first, ",
                    "announce the skip, or mark it `# GUARD-OK: <reason>`. Offenders: ",
                    if (is.null(.srows)) "" else
                      paste0(.sbad$file, ":", .sbad$line, " (", .sbad$n, " assertions, ",
                             .sbad$cond, ")", collapse = "; ")))

# =============================================================================
# SECTION 3 (T-33, 2026-09-10) — the ABSENCE claim needs a control.
#
# An assertion that something is ABSENT passes whenever its haystack is empty,
# unsearchable, or simply not the thing the test believes it is. Three ways that
# has actually happened in this suite:
#
#   * 2026-09-08 — `all_bytes()` concatenated a bundle into ONE STRING. A byte
#     above 0x7F made that string invalid in the session locale and `grepl()`
#     then returned FALSE for every needle with nothing but a warning. The I5
#     assertions -- "this withheld name appears NOWHERE in the bundle" -- had
#     been passing without comparing anything.
#   * a tool that DIED prints nothing, so every negative on its captured output
#     passes. Measured 2026-09-10: `quit(status = 1)` at the top of postrun.R
#     left four assertions in test_postrun.R still passing.
#   * a needle whose spelling drifted out of the production code, which no
#     amount of running the tool will reveal.
#
# THE RULE. An absence claim on haystack H must be accompanied, IN THE SAME
# FILE, by at least one control:
#   (a) a POSITIVE match on the same H -- the strongest, because it proves H is
#       searchable AND is the output the test means;
#   (b) H mentions V$out for a captured subprocess and some assertion checks
#       V$status -- proves the tool did not die;
#   (c) an assertion that H is non-empty (length/nchar > n, nzchar) -- the idiom
#       already used at the I5 site;
#   (d) H is pinned by an `expect_equal` on one of its sides;
#   or the site carries `# NEG-OK: <reason>`, for a claim that can do none.
#
# WHY NOT SIMPLY REQUIRE (a). Because it would be a lie in the cases where the
# haystack legitimately holds one thing: `expect_equal(rows$path, c(...))`
# followed by `expect(!(MF %in% rows$path))` is airtight, and forcing a
# `grepl()` next to it would add ceremony, not evidence.
# =============================================================================

LINT_SEARCH <- c("grepl", "grep", "grepRaw", "regexpr", "regexec", "startsWith", "endsWith")
# Which argument holds the HAYSTACK. grepl/grep/grepRaw/regexpr are (pattern, x);
# startsWith/endsWith are (x, prefix). Reading those two backwards made the
# PREFIX look like the haystack and reported three false positives in
# test_config.R on the first run of this lint.
LINT_HAYARG <- c(grepl = 3L, grep = 3L, grepRaw = 3L, regexpr = 3L, regexec = 3L,
                 startsWith = 2L, endsWith = 2L)

# A fixed list of search functions goes stale the moment anyone writes another
# has_str(); this file's own section-1 comment says a lint nobody extends stops
# covering what comes after it. So DISCOVER them: a function whose body calls a
# base search function on one of its own formals is itself a search function,
# and that formal's position is its haystack argument. `has_str(bytes, s)` in
# test_postrun.R and test_iris_scenario.R is found this way, which is what lets
# the I5 assertions be recognised as controlled rather than flagged.
lint_wrappers <- function(exprs) {
  out <- list()
  for (e in exprs) {
    if (!(is.call(e) && is.name(e[[1]]) && as.character(e[[1]]) %in% c("<-", "=") &&
          is.name(e[[2]]) && is.call(e[[3]]) &&
          identical(e[[3]][[1]], as.name("function")))) next
    nm <- as.character(e[[2]]); fm <- names(e[[3]][[2]]); pos <- NA_integer_
    # The formal must appear SOMEWHERE in the haystack argument, not BE it. The
    # first version required `is.name(h)`, which meant the one wrapper shape that
    # matters most was invisible: `has_str <- function(bytes, s)
    # length(grepRaw(s, rawToChar(bytes))) > 0L` -- the conversion pushed one
    # level down into the helper, which is the most natural place to put it and
    # is exactly the 2026-09-08 bug. Every call of such a wrapper produced no row
    # at all, not even a flagged one.
    .formal_in <- function(h) {
      found <- NA_integer_
      rec2 <- function(y) {
        if (is.name(y)) { k <- match(as.character(y), fm)
                          if (!is.na(k) && is.na(found)) found <<- k
                          return(invisible(NULL)) }
        if (!is.call(y)) return(invisible(NULL))
        for (i in seq_along(y)) {
          el <- tryCatch({ q <- y[[i]]; if (identical(q, quote(expr = ))) NULL else q },
                         error = function(...) NULL)
          if (!is.null(el)) rec2(el)
        }
      }
      rec2(h); found
    }
    lint_walk(e[[3]][[3]], function(x) {
      fn <- if (is.name(x[[1]])) as.character(x[[1]]) else ""
      if (fn %in% LINT_SEARCH && length(x) >= LINT_HAYARG[[fn]]) {
        k <- .formal_in(x[[LINT_HAYARG[[fn]]]])
        if (!is.na(k) && is.na(pos)) pos <<- k
      }
    })
    if (!is.na(pos)) out[[nm]] <- pos
  }
  out
}

# Negation parity. `[` and `[[` subscripts are NOT descended into: a
# `!startsWith(...)` used to DROP a line before comparing (test_config.R's
# FINGERPRINT filter) is a filter, not a claim of absence, and reading it as one
# produced three false positives.
lint_absence_hits <- function(cond, wrappers) {
  acc <- list()
  # `under_all` marks a hit that sits inside `all(...)`. R's empty-vector
  # semantics make `all(logical(0))` TRUE, so `expect(all(grepl(p, x)), ...)`
  # passes when x has NO ELEMENTS -- it is not evidence that anything was
  # matched, and it must not license an absence claim on the same haystack.
  # (`any(logical(0))` is FALSE, so `any()` is a sound positive control, and a
  # bare `grepl()` is too: expect() uses isTRUE(), and isTRUE(logical(0)) is
  # FALSE.) Two live sites in test_pack_transfer.R use the `all()` form.
  rec <- function(x, neg, under_all = FALSE) {
    if (!is.call(x)) return(invisible(NULL))
    hd <- if (is.name(x[[1]])) as.character(x[[1]]) else ""
    if (hd == "all" && length(x) == 2L) return(rec(x[[2]], neg, TRUE))
    if (hd == "(" && length(x) == 2L) return(rec(x[[2]], neg, under_all))
    if (hd == "!" && length(x) == 2L) return(rec(x[[2]], !neg, under_all))
    if (hd %in% c("[", "[[")) {
      if (length(x) >= 2L && is.call(x[[2]])) rec(x[[2]], neg)
      return(invisible(NULL))
    }
    # Comparison against a constant. The first version of this branch flipped
    # parity for `==` and `!=` alike, which is wrong in both directions and
    # wrong in the DANGEROUS direction once: `grepl(secret, out) != TRUE` is an
    # absence claim and was being recorded as a POSITIVE CONTROL, licensing
    # every other absence claim on the same haystack in the file. Written out
    # as a table so the four cases cannot be conflated again.
    #
    #   X == FALSE  -> not X   flip        X != FALSE -> X       keep
    #   X == TRUE   -> X       keep        X != TRUE  -> not X   flip
    #   X == 0      -> empty   flip        X != 0     -> present keep
    #   X == <zero-length literal>  -> empty  flip
    .isconst <- function(v, what) {
      if (what == "false") return(identical(v, FALSE))
      if (what == "true")  return(identical(v, TRUE))
      if (what == "zero")  return((is.numeric(v) && length(v) == 1L &&
                                     isTRUE(as.numeric(v) == 0)) ||
                                    (is.call(v) && lint_dp(v) %in%
                                       c("integer(0)", "character(0)", "numeric(0)")))
      FALSE
    }
    if (hd %in% c("==", "!=") && length(x) == 3L) {
      for (k in c(2L, 3L)) {
        other <- x[[if (k == 2L) 3L else 2L]]
        if (.isconst(x[[k]], "false")) return(rec(other, if (hd == "==") !neg else neg, under_all))
        if (.isconst(x[[k]], "true"))  return(rec(other, if (hd == "==") neg else !neg, under_all))
        if (.isconst(x[[k]], "zero"))  return(rec(other, if (hd == "==") !neg else neg, under_all))
      }
    }
    if (hd %in% c("identical", "all.equal", "setequal") && length(x) == 3L) {
      for (k in c(2L, 3L)) {
        other <- x[[if (k == 2L) 3L else 2L]]
        if (.isconst(x[[k]], "false")) return(rec(other, !neg, under_all))
        if (.isconst(x[[k]], "true"))  return(rec(other, neg, under_all))
        if (.isconst(x[[k]], "zero"))  return(rec(other, !neg, under_all))
      }
    }
    # isFALSE()/isTRUE() are the same claim in base-R clothing, and isFALSE()
    # slipped past entirely: `expect(isFALSE(grepl(secret, out)), ...)` was not
    # merely unreported, it was counted as a positive control.
    if (hd == "isFALSE" && length(x) == 2L) return(rec(x[[2]], !neg, under_all))
    if (hd == "isTRUE"  && length(x) == 2L) return(rec(x[[2]], neg, under_all))
    # `length(x[<search>]) == 0` and `nrow(x[<search>, ]) == 0` are the ordinary
    # R spelling of "nothing matched", and the `[` exclusion below -- correct for
    # a filter whose RESULT is then compared -- made them invisible. Here the
    # count IS the claim, so descend into the subscript with the parity the
    # zero-comparison has already flipped.
    if (hd %in% c("length", "nrow", "NROW", "sum") && length(x) == 2L &&
        is.call(x[[2]]) && is.name(x[[2]][[1]]) &&
        as.character(x[[2]][[1]]) %in% c("[", "[[")) {
      for (i in seq_along(x[[2]])[-(1:2)]) {
        el <- tryCatch({ q <- x[[2]][[i]]; if (identical(q, quote(expr = ))) NULL else q },
                       error = function(...) NULL)
        if (!is.null(el) && is.call(el)) rec(el, neg, under_all)
      }
      return(invisible(NULL))
    }
    # A short-circuit whose other side is never evaluated contributes nothing.
    # `expect(TRUE || grepl("x", out), ...)` is a positive match that cannot run,
    # and it was being counted as a control for every absence claim on `out`.
    if (hd %in% c("||", "&&") && length(x) == 3L) {
      dead <- if (hd == "||") TRUE else FALSE
      if (identical(x[[2]], dead)) return(invisible(NULL))
      if (identical(x[[3]], dead)) return(rec(x[[2]], neg, under_all))
    }
    # `.arg(k)` rather than `x[[k]]`: startsWith's haystack is argument 2, so
    # `length(x) >= LINT_HAYARG` is satisfied by a two-element call whose needle
    # slot does not exist, and reading it aborted the whole file with "subscript
    # out of bounds". A lint that crashes on a malformed call is not fail-closed,
    # it is just broken.
    .arg <- function(k) if (length(x) >= k) x[[k]] else NULL
    hay <- NULL; ndl <- NULL
    if (hd %in% LINT_SEARCH && length(x) >= LINT_HAYARG[[hd]]) {
      hay <- x[[LINT_HAYARG[[hd]]]]
      ndl <- .arg(if (hd %in% c("startsWith", "endsWith")) 3L else 2L)
    } else if (hd == "%in%" && length(x) == 3L) { hay <- x[[3]]; ndl <- x[[2]] }
    else if (!is.null(wrappers[[hd]]) && length(x) > wrappers[[hd]]) {
      hay <- x[[wrappers[[hd]] + 1L]]
      ndl <- .arg(if (wrappers[[hd]] == 1L) 3L else 2L)
    }
    if (!is.null(hay)) {
      # An EMPTY pattern matches everything, so `grepl("", out)` is a positive
      # that proves nothing about the haystack's content. Recorded as a hit so
      # the site is still visible, but never counted as a control.
      empty_ndl <- !is.null(ndl) && is.character(ndl) && length(ndl) == 1L && !nzchar(ndl)
      # The EXPRESSION is kept alongside its deparse: section 3b needs to walk
      # the haystack's symbols, and re-parsing a deparsed string to get them back
      # would be a third representation of the same thing.
      acc[[length(acc) + 1L]] <<- list(hay = lint_dp(hay), hay_expr = hay,
                                       neg = neg, fn = hd,
                                       vacuous_needle = empty_ndl,
                                       under_all = under_all)
      return(invisible(NULL))
    }
    for (i in seq_along(x)) {
      el <- tryCatch({ q <- x[[i]]; if (identical(q, quote(expr = ))) NULL else q },
                     error = function(...) NULL)
      if (!is.null(el) && is.call(el)) rec(el, neg, under_all)
    }
  }
  rec(cond, FALSE)
  acc
}

# Control (c): expressions this condition proves non-empty.
lint_nonempty <- function(cond) {
  out <- character(0)
  lint_walk(cond, function(x) {
    hd <- if (is.name(x[[1]])) as.character(x[[1]]) else ""
    if (hd %in% c(">", ">=") && length(x) == 3L && is.call(x[[2]]) && is.name(x[[2]][[1]]) &&
        as.character(x[[2]][[1]]) %in% c("length", "nchar") && is.numeric(x[[3]]))
      out <<- c(out, lint_dp(x[[2]][[2]]))
    # `length(x) == k` for k > 0 proves non-emptiness every bit as well as
    # `length(x) > 0`, and it is the stronger assertion -- it pins the count.
    # Not recognising it made the lint reject the exact fix it had just demanded
    # at test_pack_transfer.R, which is how a rule teaches people to write
    # `> 0L` beside a `== 2L` that already says more.
    if (hd == "==" && length(x) == 3L) {
      for (k in c(2L, 3L)) {
        side <- x[[k]]; oth <- x[[if (k == 2L) 3L else 2L]]
        if (is.call(side) && is.name(side[[1]]) &&
            as.character(side[[1]]) %in% c("length", "nchar") &&
            is.numeric(oth) && length(oth) == 1L && isTRUE(as.numeric(oth) > 0))
          out <<- c(out, lint_dp(side[[2]]))
      }
    }
    if (hd == "nzchar" && length(x) == 2L) out <<- c(out, lint_dp(x[[2]]))
  })
  unique(out)
}

# Every `V$<field>` mentioned in an expression.
lint_dollar <- function(e, field) {
  out <- character(0)
  lint_walk(e, function(x) {
    if (is.name(x[[1]]) && as.character(x[[1]]) == "$" && length(x) == 3L &&
        is.name(x[[2]]) && is.name(x[[3]]) && as.character(x[[3]]) == field)
      out <<- c(out, as.character(x[[2]]))
  })
  unique(out)
}

# Control (b), narrowed: only `V$status == 0` counts.
#
# `lint_dollar(cond, "status")` collects the VARIABLE and ignores the predicate,
# so `expect(V$status != 0L, "the tool refused")` was licensing absence claims on
# V$out -- which is verbatim the second failure this rule exists for. A non-zero
# status is exactly the state that cannot be told apart from a crash: both exit
# non-zero, and a crashed tool prints nothing, and then every negative on its
# output passes. Only a completed run is evidence.
#
# Nothing in the suite relied on the loose form: both live (b)-only sites assert
# `== 0L`. Measured before narrowing, so this costs no churn.
lint_status_ok <- function(cond) {
  out <- character(0)
  lint_walk(cond, function(x) {
    if (!(is.name(x[[1]]) && as.character(x[[1]]) == "==" && length(x) == 3L)) return(NULL)
    for (k in c(2L, 3L)) {
      lhs <- x[[k]]; rhs <- x[[if (k == 2L) 3L else 2L]]
      if (is.call(lhs) && is.name(lhs[[1]]) && as.character(lhs[[1]]) == "$" &&
          length(lhs) == 3L && is.name(lhs[[2]]) && is.name(lhs[[3]]) &&
          as.character(lhs[[3]]) == "status" &&
          is.numeric(rhs) && length(rhs) == 1L && isTRUE(as.numeric(rhs) == 0))
        out <<- c(out, as.character(lhs[[2]]))
    }
    NULL
  })
  unique(out)
}

lint_absence_scan <- function(path) {
  src  <- readLines(path, warn = FALSE)
  ex   <- parse(path, keep.source = TRUE)
  rows <- list()
  blines <- function(b) {
    sr <- attr(b, "srcref")
    if (!is.null(sr) && length(sr) >= 2L) vapply(sr[-1], function(s) as.integer(s)[1], integer(1))
    else rep(NA_integer_, max(0L, length(b) - 1L))
  }
  rec <- function(exprs, lines) {
    for (i in seq_along(exprs)) {
      e <- exprs[[i]]; ln <- if (i <= length(lines)) lines[i] else NA_integer_
      rows[[length(rows) + 1L]] <<- list(e = e, line = ln)
      if (!is.call(e)) next
      hd <- if (is.name(e[[1]])) as.character(e[[1]]) else ""
      if (hd == "{") { rec(as.list(e)[-1], blines(e)); next }
      # Descend into EVERY call's arguments, not a fixed list of heads. The
      # original list -- if/for/while/function/<- -- left `local({...})`,
      # `suppressWarnings({...})` and `lapply(x, function(y) {...})` invisible,
      # and both `local()` and a `quiet()` wrapper are already used in this
      # suite. An assertion the scanner cannot reach is not exempt from the rule;
      # it is simply unexamined, which is the same shape of hole one level up.
      for (k in seq_along(e)[-1]) {
        # The empty-argument idiom, needed here now that the descent is generic:
        # `rows[cond, ]` has a MISSING second argument, and touching it with
        # is.call() raises "argument is missing, with no default" -- which aborted
        # the whole file. Every other walker in this file already guards it.
        br <- tryCatch({ q <- e[[k]]; if (identical(q, quote(expr = ))) NULL else q },
                       error = function(...) NULL)
        if (!is.null(br) && is.call(br)) {
          if (identical(br[[1]], as.name("{"))) rec(as.list(br)[-1], blines(br))
          else rec(list(br), ln)
        }
      }
    }
  }
  refs <- utils::getSrcref(ex)
  rec(as.list(ex), vapply(seq_along(ex), function(i) as.integer(refs[[i]])[1], integer(1)))

  wrap <- lint_wrappers(lapply(rows, function(r) r$e))
  pos <- character(0); nonempty <- character(0); stat <- character(0); pinned <- character(0)
  claims <- list()
  for (r in rows) {
    e <- r$e
    if (!(is.call(e) && is.name(e[[1]]) && as.character(e[[1]]) %in% EXPECT_FNS)) next
    if (length(e) < 2L) next
    isEq <- as.character(e[[1]]) == "expect_equal" && length(e) >= 3L
    cond <- if (isEq) call("==", e[[2]], e[[3]]) else e[[2]]
    # A pin must compare two DIFFERENT expressions. `expect_equal(x, x)` is a
    # tautology and pins nothing, and accepting it made the cheapest possible
    # gesture -- comparing a value with itself -- a valid control.
    if (isEq && !identical(lint_dp(e[[2]]), lint_dp(e[[3]])))
      pinned <- c(pinned, lint_dp(e[[2]]), lint_dp(e[[3]]))
    # `expect(setequal(x, c(...)))` pins x every bit as exactly as expect_equal
    # does, and test_postrun.R:125 uses it to pin the whole travelling set before
    # asserting four absences against it. Not recognising it made the lint
    # demand churn on the one site in the suite that was already airtight.
    lint_walk(cond, function(x) {
      if (is.name(x[[1]]) && as.character(x[[1]]) == "setequal" && length(x) == 3L)
        pinned <<- c(pinned, lint_dp(x[[2]]), lint_dp(x[[3]]))
    })
    stat <- c(stat, lint_status_ok(cond))
    nonempty <- c(nonempty, lint_nonempty(cond))
    hs <- lint_absence_hits(cond, wrap)
    for (h in hs) if (!h$neg && !isTRUE(h$vacuous_needle) && !isTRUE(h$under_all))
      pos <- c(pos, h$hay)
    for (h in hs) if (h$neg)
      claims[[length(claims) + 1L]] <- list(line = r$line, hay = h$hay, fn = h$fn,
                                            outv = lint_dollar(cond, "out"))
  }
  pos <- unique(pos); nonempty <- unique(nonempty); stat <- unique(stat); pinned <- unique(pinned)
  if (!length(claims)) return(NULL)
  do.call(rbind, lapply(claims, function(cl) {
    ok <- (cl$hay %in% pos) || (cl$hay %in% nonempty) || (cl$hay %in% pinned) ||
          (length(cl$outv) > 0L && all(cl$outv %in% stat)) ||
          lint_marked(src, cl$line, "NEG-OK")
    data.frame(file = basename(path), line = cl$line, fn = cl$fn,
               hay = substr(cl$hay, 1L, 46L), ok = ok, stringsAsFactors = FALSE)
  }))
}

## --- section 3 controls -------------------------------------------------------
.absfx <- function(txt) {
  p <- tempfile(fileext = ".R")
  writeBin(charToRaw(paste0(paste(txt, collapse = "\n"), "\n")), p)
  on.exit(unlink(p), add = TRUE)
  lint_absence_scan(p)
}

.ab_bare <- .absfx(c('expect(!grepl("x", out), "uncontrolled absence claim")'))
expect(!is.null(.ab_bare) && identical(.ab_bare$ok, FALSE),
       "POSITIVE CONTROL: an absence claim with no control at all is FLAGGED -- without this the lint below could pass vacuously, which is the very defect it exists for")

.ab_pos <- .absfx(c('expect(grepl("y", out), "positive on the same haystack")',
                    'expect(!grepl("x", out), "controlled")'))
expect(identical(.ab_pos$ok, TRUE), "(a) a positive match on the same haystack is a control")

.ab_other <- .absfx(c('expect(grepl("y", other), "positive on a DIFFERENT haystack")',
                      'expect(!grepl("x", out), "still uncontrolled")'))
expect(identical(.ab_other$ok, FALSE),
       "...and it must be the SAME haystack: proximity is not evidence")

.ab_st <- .absfx(c('expect(r$status == 0L, "the tool did not die")',
                   'expect(!grepl("x", r$out), "controlled by the status check")'))
expect(identical(.ab_st$ok, TRUE), "(b) a status assertion on the same captured run is a control")

.ab_ne <- .absfx(c('expect(length(bytes) > 500L, "the bundle was actually read")',
                   'expect(!has_str(bytes, "x"), "controlled by the non-emptiness guard")',
                   'has_str <- function(bytes, s) length(grepRaw(s, bytes, fixed = TRUE)) > 0L'))
expect(identical(.ab_ne$ok, TRUE),
       "(c) a non-emptiness assertion is a control, and (wrapper discovery) has_str() is recognised as a search")

.ab_pin <- .absfx(c('expect_equal(rows$path, c("a", "b"), "the haystack is pinned exactly")',
                    'expect(!("m" %in% rows$path), "controlled by the pin")'))
expect(identical(.ab_pin$ok, TRUE), "(d) an expect_equal pinning the haystack is a control")

.ab_seteq <- .absfx(c('expect(setequal(idx$src_path, c("a", "b")), "pinned by setequal")',
                      'expect(!("m" %in% idx$src_path), "controlled by the setequal pin")'))
expect(identical(.ab_seteq$ok, TRUE),
       "...and so is setequal(), which is how test_postrun.R pins the travelling set")

.ab_mark <- .absfx(c('# NEG-OK: the haystack cannot be empty here, see above',
                     'expect(!grepl("x", out), "declared")'))
expect(identical(.ab_mark$ok, TRUE), "a NEG-OK marker satisfies the rule")

.ab_filter <- .absfx(c('expect_equal(sort(b$out[!startsWith(b$out, "F=")]), sort(r), "a FILTER, not a claim")'))
expect(is.null(.ab_filter),
       "a negation inside a `[` subscript is a FILTER and is not an absence claim -- reading it as one produced three false positives in test_config.R")

.ab_swap <- .absfx(c('expect(!startsWith(w, "PREFIX"), "startsWith is (x, prefix), not (pattern, x)")'))
expect(!is.null(.ab_swap) && identical(.ab_swap$hay, "w"),
       "startsWith()'s haystack is its FIRST argument -- reading it as the third made every startsWith site look uncontrolled")

## --- section 3b. no absence claim searches a rawToChar() result --------------
# The 2026-09-08 bug in its original form, made unrepeatable. `rawToChar()` on
# file bytes produces a string whose validity depends on the session locale: one
# byte above 0x7F and `grepl()` returns FALSE for every needle with only a
# warning. For a POSITIVE assertion that is loud -- the test fails. For an
# ABSENCE claim it is silent, and it is silent in the direction that says "the
# secret is not in the bundle".
#
# The controls in section 3 do not close this: a non-emptiness guard passes
# happily on a string that cannot be searched. So this is a flat prohibition,
# and the remedy is the one already in the suite -- keep the bytes raw and use
# grepRaw(), which is what all_bytes()/has_str() do.
lint_raw_absence <- function(path) {
  out <- list()
  ex <- parse(path, keep.source = TRUE)
  # Wrappers matter here too: `has_str(rawToChar(x), s)` is the same hazard
  # wearing a helper's name, and passing an empty wrapper list would have missed
  # it. Discovered from the file's own top-level definitions, as in section 3.
  wrap <- lint_wrappers(as.list(ex))

  # TAINT, not a literal match. Looking for the text `rawToChar(` in the haystack
  # was defeated by a single variable binding, and the suite already contained
  # the defeated form: `all_text <- function(p) rawToChar(all_bytes(p))`, then
  # `rev2 <- all_text(...)`, then an absence claim on `rev2`. Zero rows reported,
  # and the prohibition was stated as absolute.
  #
  # So propagate: a FUNCTION whose body converts raw to character is tainted, and
  # a VARIABLE assigned from a tainted expression is tainted. One pass is enough
  # for the shapes this suite uses; deeper chains would need a fixed point, and
  # the controls below say which is covered.
  # EVERY assignment, at any depth -- not just the top-level ones. The live site
  # this rule exists for binds `rev2 <- all_text(...)` INSIDE an
  # `if (length(OB2) == 1L) { ... }` block, so a top-level-only pass reported
  # nothing and the prohibition stayed vacuous while the shape it forbids sat in
  # the suite.
  .assigns <- list()
  .collect <- function(y) {
    if (!is.call(y)) return(invisible(NULL))
    if (is.name(y[[1]]) && as.character(y[[1]]) %in% c("<-", "=") && length(y) == 3L)
      .assigns[[length(.assigns) + 1L]] <<- y
    for (i in seq_along(y)) {
      el <- tryCatch({ q <- y[[i]]; if (identical(q, quote(expr = ))) NULL else q },
                     error = function(...) NULL)
      if (!is.null(el) && is.call(el)) .collect(el)
    }
  }
  for (e in as.list(ex)) .collect(e)

  tainted <- c("rawToChar", "readChar")
  for (pass in 1:3) {
    for (e in .assigns) {
      if (!is.name(e[[2]])) next
      body_expr <- if (is.call(e[[3]]) && identical(e[[3]][[1]], as.name("function")))
        e[[3]][[3]] else e[[3]]
      hit <- FALSE
      rec2 <- function(y) {
        if (is.name(y)) { if (as.character(y) %in% tainted) hit <<- TRUE; return(invisible(NULL)) }
        if (!is.call(y)) return(invisible(NULL))
        for (i in seq_along(y)) {
          el <- tryCatch({ q <- y[[i]]; if (identical(q, quote(expr = ))) NULL else q },
                         error = function(...) NULL)
          if (!is.null(el)) rec2(el)
        }
      }
      rec2(body_expr)
      if (hit) tainted <- unique(c(tainted, as.character(e[[2]])))
    }
  }
  is_tainted <- function(hay_expr) {
    hit <- FALSE
    rec2 <- function(y) {
      if (is.name(y)) { if (as.character(y) %in% tainted) hit <<- TRUE; return(invisible(NULL)) }
      if (!is.call(y)) return(invisible(NULL))
      for (i in seq_along(y)) {
        el <- tryCatch({ q <- y[[i]]; if (identical(q, quote(expr = ))) NULL else q },
                       error = function(...) NULL)
        if (!is.null(el)) rec2(el)
      }
    }
    rec2(hay_expr); hit
  }

  # WHY THIS IS NOT A FLAT PROHIBITION, though it was written as one first.
  # The failure mode here is not an empty haystack, it is an UNSEARCHABLE one:
  # a byte above 0x7F makes the string invalid in the session locale and grepl()
  # returns FALSE for every needle. A POSITIVE match on the same haystack is
  # exactly the detector for that -- it returns FALSE too, and fails loudly. So
  # a positive control, and ONLY a positive control, redeems a raw-derived
  # absence claim. Non-emptiness does not (the string is there, it just cannot
  # be searched), a $status check does not, and an equality pin does not.
  #
  # Written flat, this rule flagged two sites in test_postrun.R that each already
  # carry a positive match on the same haystack and are demonstrably safe. A rule
  # that demands churn where there is no defect is a rule that gets switched off.
  pos_hay <- character(0)
  claims <- list()
  scan1 <- function(e, line) {
    if (!(is.call(e) && is.name(e[[1]]) && as.character(e[[1]]) %in% EXPECT_FNS)) return(NULL)
    if (length(e) < 2L) return(NULL)
    cond <- if (as.character(e[[1]]) == "expect_equal" && length(e) >= 3L)
      call("==", e[[2]], e[[3]]) else e[[2]]
    hs <- lint_absence_hits(cond, wrap)
    for (h in hs) {
      if (!h$neg && !isTRUE(h$vacuous_needle) && !isTRUE(h$under_all))
        pos_hay <<- c(pos_hay, h$hay)
      if (h$neg && is_tainted(h$hay_expr))
        claims[[length(claims) + 1L]] <<- list(line = line, hay = h$hay)
    }
    NULL
  }
  walk_all <- function(e, line) {
    if (!is.call(e)) return(invisible(NULL))
    scan1(e, line)
    for (i in seq_along(e)) {
      el <- tryCatch({ q <- e[[i]]; if (identical(q, quote(expr = ))) NULL else q },
                     error = function(...) NULL)
      if (!is.null(el) && is.call(el)) walk_all(el, line)
    }
  }
  refs <- utils::getSrcref(ex)
  for (i in seq_along(ex)) walk_all(ex[[i]], as.integer(refs[[i]])[1])
  pos_hay <- unique(pos_hay)
  for (cl in claims) if (!(cl$hay %in% pos_hay))
    out[[length(out) + 1L]] <- data.frame(file = basename(path), line = cl$line,
                                          hay = substr(cl$hay, 1L, 60L),
                                          stringsAsFactors = FALSE)
  if (!length(out)) return(NULL)
  do.call(rbind, out)
}

.rawfx <- function(txt) {
  p <- tempfile(fileext = ".R")
  writeBin(charToRaw(paste0(paste(txt, collapse = "\n"), "\n")), p)
  on.exit(unlink(p), add = TRUE)
  lint_raw_absence(p)
}
.raw_bad <- .rawfx(c('expect(!grepl("SECRET", rawToChar(readBin(f, "raw", n)), fixed = TRUE), "x")'))
expect(!is.null(.raw_bad) && nrow(.raw_bad) == 1L,
       "POSITIVE CONTROL: an absence claim over a rawToChar() result is FLAGGED -- this is the 2026-09-08 bug in its original spelling")
.raw_ok <- .rawfx(c('expect(grepl("BANNER", rawToChar(readBin(f, "raw", n)), fixed = TRUE), "x")'))
expect(is.null(.raw_ok),
       "...but a POSITIVE match on the same value is not flagged: a locale failure there fails the test loudly, which is the safe direction")
.raw_grepraw <- .rawfx(c('expect(length(grepRaw("SECRET", bytes, fixed = TRUE)) == 0L, "x")'))
expect(is.null(.raw_grepraw), "...and the raw-bytes remedy is not flagged")

.rawrows <- do.call(rbind, lapply(
  sort(list.files("src/tests", pattern = "^test_.*[.]R$", full.names = TRUE)), lint_raw_absence))
expect_equal(if (is.null(.rawrows)) 0L else nrow(.rawrows), 0L,
             paste0("an absence claim searches a rawToChar() result, whose searchability ",
                    "depends on the session locale -- keep the bytes raw and use grepRaw(). ",
                    "Offenders: ",
                    if (is.null(.rawrows)) "" else
                      paste0(.rawrows$file, ":", .rawrows$line, " (", .rawrows$hay, ")",
                             collapse = "; ")))


## --- section 3 controls, round 2 ---------------------------------------------
# Every one of these corresponds to an escape demonstrated against the FIRST
# version of this lint on 2026-09-10, by an adversarial reading that was given
# the lint and told to break it. Each fixture is the escape; each assertion is
# the fix. Without them the fixes are unfalsifiable, which is the defect the
# whole file is about.

# `X != TRUE` is an absence claim. The first version flipped parity for `==` and
# `!=` alike, so this was recorded as a POSITIVE CONTROL -- and a false positive
# control is worse than none, because it licenses every other absence claim on
# the same haystack in the file.
.ab_neqtrue <- .absfx(c('expect(grepl("SECRET", out) != TRUE, "claim 1")',
                   'expect(!grepl("OTHER", out), "claim 2, uncontrolled")'))
expect_equal(nrow(.ab_neqtrue), 2L, "`X != TRUE` is a claim, not a control -- both sites are reported")
expect(all(!.ab_neqtrue$ok), "...and neither is licensed by the other")

.ab_netrue <- .absfx(c('expect(grepl("BANNER", out) != FALSE, "a POSITIVE in != clothing")',
                       'expect(!grepl("SECRET", out), "controlled by it")'))
expect(identical(.ab_netrue$ok, TRUE), "...while `X != FALSE` really is a positive match")

.ab_isfalse <- .absfx(c('expect(isFALSE(grepl("SECRET", out)), "claim 1")',
                        'expect(!grepl("OTHER", out), "claim 2, uncontrolled")'))
expect_equal(nrow(.ab_isfalse), 2L, "isFALSE() is an absence claim")
expect(all(!.ab_isfalse$ok), "...and does not license a second claim on the same haystack")

.ab_zerolen <- .absfx(c('expect_equal(grep("SECRET", out), integer(0), "no matches")',
                        'expect(!grepl("OTHER", out), "uncontrolled")'))
expect(all(!.ab_zerolen$ok),
       "comparison with a zero-length literal is absence, not a positive match")

# The filter whose COUNT is the claim. The `[` exclusion is right for a filter
# whose result is compared; it made this spelling -- the ordinary R way to say
# "nothing matched" -- invisible entirely.
.ab_filtcount <- .absfx(c('expect(length(hay[grepl("SECRET", hay)]) == 0L, "absent")'))
expect(!is.null(.ab_filtcount) && identical(.ab_filtcount$ok, FALSE),
       "`length(x[grepl(...)]) == 0L` is an absence claim and needs a control")

# The wrapper that CONVERTS before searching -- the 2026-09-08 bug pushed one
# level down into the helper, which is the most natural place to put it.
.ab_wrapconv <- .absfx(c(
  'has_str <- function(bytes, s) length(grepRaw(s, rawToChar(bytes), fixed = TRUE)) > 0L',
  'expect(!has_str(bytes, "SECRET"), "absent")'))
expect(!is.null(.ab_wrapconv) && identical(.ab_wrapconv$ok, FALSE),
       "a search wrapper that transforms its argument is still discovered -- requiring the formal to BE the haystack missed exactly the dangerous shape")

# Controls that cannot run, or cannot fail, are not controls.
.ab_shortcircuit <- .absfx(c('expect(TRUE || grepl("BANNER", out), "unreachable control")',
                             'expect(!grepl("SECRET", out), "uncontrolled")'))
expect(all(!.ab_shortcircuit$ok),
       "a positive behind a short-circuit that skips it is not a control")

# R's empty-vector semantics: `all(logical(0))` is TRUE, so a positive control
# written with all() passes over a haystack with NO ELEMENTS and proves nothing.
# `any()` is sound (FALSE on empty) and so is a bare grepl (expect() uses
# isTRUE(), and isTRUE(logical(0)) is FALSE). Raised by the 2026-09-10
# cross-model review; two live sites in test_pack_transfer.R use the all() form.
.ab_allpos <- .absfx(c('expect(all(grepl("STEM", fl)), "positive, but vacuous on an empty vector")',
                       'expect(!any(grepl(":", fl, fixed = TRUE)), "uncontrolled")'))
expect(!any(.ab_allpos$ok),
       "a positive control written with all() is NOT a control -- all(logical(0)) is TRUE, so it passes over an empty haystack")

.ab_anypos <- .absfx(c('expect(any(grepl("STEM", fl)), "positive, and sound on an empty vector")',
                       'expect(!any(grepl(":", fl, fixed = TRUE)), "controlled")'))
expect(identical(.ab_anypos$ok, TRUE),
       "...while any() is, because any(logical(0)) is FALSE and the control would fail")

.ab_lencount <- .absfx(c('expect_equal(length(fl), 2L, "the count is pinned")',
                         'expect(!any(grepl(":", fl, fixed = TRUE)), "controlled by the count")'))
expect(identical(.ab_lencount$ok, TRUE),
       "`length(x) == k` for k > 0 proves non-emptiness -- and pins more than `length(x) > 0` does")

.ab_lenzero <- .absfx(c('expect_equal(length(fl), 0L, "the vector is empty")',
                        'expect(!any(grepl(":", fl, fixed = TRUE)), "NOT controlled")'))
expect(!any(.ab_lenzero$ok),
       "...but `length(x) == 0` proves the opposite and is not a control")

.ab_emptypat <- .absfx(c('expect(all(grepl("", out)), "matches everything")',
                         'expect(!grepl("SECRET", out), "uncontrolled")'))
expect(!any(.ab_emptypat$ok),
       "an empty pattern matches everything and proves nothing about the haystack")

.ab_selfpin <- .absfx(c('expect_equal(out, out, "pins nothing")',
                        'expect(!grepl("SECRET", out), "uncontrolled")'))
expect(!any(.ab_selfpin$ok), "expect_equal(x, x) is a tautology and pins nothing")

# Control (b), narrowed: a tool that exited NON-zero cannot be told apart from
# one that crashed, and a crashed tool prints nothing.
.ab_statusbad <- .absfx(c('expect(r$status != 0L, "the tool refused")',
                          'expect(!grepl("SECRET", r$out), "uncontrolled")'))
expect(!any(.ab_statusbad$ok),
       "a NON-zero status assertion is not a control -- that is the crash case itself")

.ab_statusgood <- .absfx(c('expect(r$status == 0L, "the tool completed")',
                           'expect(!grepl("SECRET", r$out), "controlled")'))
expect(identical(.ab_statusgood$ok, TRUE), "...while a completed run is")

# Reachability of the scanner itself.
.ab_local <- .absfx(c('local({ expect(!grepl("SECRET", out), "inside local()") })'))
expect(!is.null(.ab_local),
       "an assertion inside local() is scanned -- an unreachable assertion is unexamined, not exempt")

## --- section 3b controls, round 2 --------------------------------------------
# The prohibition is on the VALUE being a raw-to-character conversion, not on the
# text `rawToChar(` appearing in the haystack. A single variable binding defeated
# the literal match, and the suite already contained the defeated shape.
.raw_bound <- .rawfx(c('txt <- rawToChar(readBin(f, "raw", n))',
                       'expect(!grepl("SECRET", txt, fixed = TRUE), "x")'))
expect(!is.null(.raw_bound) && nrow(.raw_bound) == 1L,
       "a rawToChar() result bound to a variable is still barred -- the literal-text match was defeated by one assignment")

.raw_helper <- .rawfx(c('all_text <- function(p) rawToChar(all_bytes(p))',
                        'rev2 <- all_text("REVIEW.md")',
                        'expect(!grepl("SECRET", rev2, fixed = TRUE), "x")'))
expect(!is.null(.raw_helper) && nrow(.raw_helper) == 1L,
       "...and so is one reached through a converter function and then a variable, which is the shape this suite actually uses")

.raw_nested <- .rawfx(c('all_text <- function(p) rawToChar(all_bytes(p))',
                        'if (TRUE) {', '  rev3 <- all_text("REVIEW.md")',
                        '  expect(!grepl("SECRET", rev3, fixed = TRUE), "x")', '}'))
expect(!is.null(.raw_nested) && nrow(.raw_nested) == 1L,
       "...including a binding made inside a block, which is where the suite's live one is -- a top-level-only taint pass reported nothing while the forbidden shape sat in the file")

.raw_redeemed <- .rawfx(c('all_text <- function(p) rawToChar(all_bytes(p))',
                          'rev4 <- all_text("REVIEW.md")',
                          'expect(!grepl("SECRET", rev4, fixed = TRUE), "absent")',
                          'expect(grepl("BANNER", rev4, fixed = TRUE), "positive control")'))
expect(is.null(.raw_redeemed),
       "a POSITIVE match on the same haystack redeems it -- an unsearchable string makes the positive return FALSE too, and that fails loudly, which is the whole difference")

.raw_notredeemed <- .rawfx(c('all_text <- function(p) rawToChar(all_bytes(p))',
                             'rev5 <- all_text("REVIEW.md")',
                             'expect(nzchar(rev5), "non-empty")',
                             'expect(!grepl("SECRET", rev5, fixed = TRUE), "absent")'))
expect(!is.null(.raw_notredeemed) && nrow(.raw_notredeemed) == 1L,
       "...but non-emptiness does NOT redeem it: the string is there, it simply cannot be searched, and only a positive match can tell")

## --- section 3, the lint ------------------------------------------------------
.arows <- do.call(rbind, lapply(
  sort(list.files("src/tests", pattern = "^test_.*[.]R$", full.names = TRUE)), lint_absence_scan))
expect(!is.null(.arows) && nrow(.arows) > 20L,
       paste("PRECONDITION: the absence lint actually found the suite's absence claims (found",
             if (is.null(.arows)) 0L else nrow(.arows), ", expected > 20 )"))
.abad <- .arows[!.arows$ok, , drop = FALSE]
expect_equal(nrow(.abad), 0L,
             paste0("an absence claim has no control -- add a positive match on the same ",
                    "haystack, a $status assertion, a non-emptiness assertion, an ",
                    "expect_equal pinning it, or mark it `# NEG-OK: <reason>`. Offenders: ",
                    paste0(.abad$file, ":", .abad$line, " (", .abad$fn, " on ", .abad$hay, ")",
                           collapse = "; ")))

## --- section 4. a fresh clone can run this suite ------------------------------
# run_tests.R refuses to start unless analysis/, src/ and doc/ exist. git keeps no
# empty directory, so while the template's analysis/ was empty a fresh clone
# arrived without it and the suite halted before its first test -- found
# 2026-11-27, when llm-relay's clone of this repo could not run it. Each of the
# three must hold at least one TRACKED file. analysis/.gitkeep is hidden, so
# list.files() -- and with it every manifest and bundle -- never sees it.
.git_ok <- tryCatch(identical(suppressWarnings(system2("git", c("rev-parse", "--is-inside-work-tree"),
                                                       stdout = TRUE, stderr = FALSE)), "true"),
                    error = function(e) FALSE)
# GUARD-OK: environmental -- a plain copy of the tree has no .git; the skip is announced
if (!.git_ok) {
  cat("\n  !! SKIPPED -- not a git checkout, so whether a fresh clone holds analysis/,\n",
      "     src/ and doc/ was NOT tested.\n", sep = "")
} else {
  for (.d in c("analysis", "src", "doc")) {
    .tf <- suppressWarnings(system2("git", c("ls-files", "--", .d), stdout = TRUE, stderr = FALSE))
    expect(length(.tf) > 0L,
           paste0("a fresh clone has ", .d, "/ -- git tracks at least one file in it, ",
                  "or run_tests.R halts on its run-from-root check"))
  }
}
