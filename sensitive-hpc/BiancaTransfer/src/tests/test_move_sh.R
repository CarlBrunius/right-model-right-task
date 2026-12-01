# =============================================================================
# src/tests/test_move_sh.R — the inbound placer (spec sec 8/9, I9/I10/I13).
#
# move.sh is the ONLY component in the protocol that writes into the tracked
# tree, and it is written in a language I cannot exercise from R directly, on a
# host I cannot run.  So these tests drive the real script, under bash, over a
# real two-host round trip: a fake Bianca that authored a baseline, a fake local
# that packed a bundle against it, and the bundle carried across by hand.
#
# The failures that matter here are not "it did not work" — those announce
# themselves.  They are:
#   * placing over a receiver-side edit (work destroyed, silently)
#   * deleting a tombstone target whose content the sender never saw
#   * installing the new baseline after an INCOMPLETE placement, which makes the
#     two hosts permanently disagree about what they agreed on
#   * a resumed run mistaking its own earlier work for drift
#   * bash and R disagreeing about what a hash is (I7/I8) — the whole protocol
#     rests on those two implementations being byte-identical, and nothing else
#     in the suite compares them
# =============================================================================

PROJ    <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
RSCRIPT <- file.path(R.home("bin"),
                     if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
TOOLS   <- c("config.R", "config.sh", "hash_util.R", "manifest_io.R", "sync_check.R",
             "name_gate.R", "bundle_util.R", "overrides.R", "pack_transfer.R", "move.sh")

# hash_util/manifest_io in their own env: this file runs third, so nothing may be
# assumed about what an earlier test file left in globalenv.
U <- new.env(parent = globalenv())
sys.source(file.path(PROJ, "src", "hash_util.R"),  envir = U)
sys.source(file.path(PROJ, "src", "manifest_io.R"), envir = U)

BASH <- find_bash()     # newest bash 4+ found; see helpers.R for why not the first

# =============================================================================
if (is.null(BASH)) {
  # Not a pass.  test_build_manifest.R was silently green for weeks because a
  # file.exists() guard skipped its real-data check while the run still printed
  # ALL ASSERTIONS PASSED; the rule since then is that a skipped check says so.
  bash_skip_note("move.sh")
} else {

# --- driving the two hosts ----------------------------------------------------
# Paths with spaces would need per-platform quoting on the way into bash; the
# fixtures live in tempdir() and never contain one, so assert it instead of
# writing quoting code that only one of the two platforms would ever exercise.
stopifnot(!grepl(" ", tempdir(), fixed = TRUE), !grepl(" ", PROJ, fixed = TRUE))

# stderr must be captured, because every HALT message goes there and the HALT
# TEXT is what these tests assert on — a test that only reads stdout can see that
# something halted but not whether it halted for the right reason.
#
# system2(stdout = TRUE, stderr = TRUE) rather than a "2>&1" suffix: on Windows
# R's system() does NOT invoke a shell, so a redirection operator is passed
# through as a literal argument to the program instead (which is how the first
# run of this file fed `2>&1` to pack_transfer.R's argument validator).
sh_run <- function(...) {
  args <- c(...)
  out  <- suppressWarnings(system2(args[1], shQuote(args[-1]), stdout = TRUE, stderr = TRUE))
  st   <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}
r_run    <- function(root, ...) { owd <- getwd(); on.exit(setwd(owd)); setwd(root); sh_run(RSCRIPT, ...) }
run_move <- function(root, bid, ...) sh_run(BASH, file.path(root, "wharf/to_bianca", bid, "move.sh"),
                                            paste0("--root=", root), ...)
# The INSTALLED placer, under src/, as opposed to the one inside a bundle.
# Defined here rather than beside the discovery scenarios because scenario 19
# needs it: after a bundle is retired, the copy inside it is gone, and a
# "re-run" that invokes that path is testing bash, not move.sh (T-33).
run_installed <- function(root, ...) sh_run(BASH, file.path(root, "src", "move.sh"),
                                            paste0("--root=", root), ...)
# Did the process die OF a signal, rather than exit through one of move.sh's
# own statuses? Both encodings are accepted because R reports a signal death
# as 128+sig on some platforms and sig<<8 on others. Hoisted here from beside
# scenario 21 because scenario 19 needs it too: asserting only "non-zero"
# cannot tell an injected kill from a halt the placer would have issued
# anyway (T-33).
killed_by <- function(status, sig) status %in% c(128L + sig, bitwShiftL(sig, 8L))
# The verdict lines of a full-tree check, for bash/R agreement (T-16b/T-16c):
# the count line, the INFO lines, the item lines and the OK line -- everything
# R's .report() in src/sync_check.R prints, nothing else. move.sh's own heading
# and closing lines must not match this, or the comparison would compare the
# wrapper, not the verdict.
report_lines <- function(s) grep("^(DIFFER: |INFO: |      \\(a file withheld|  [~!+-] |OK: )",
                                 strsplit(s, "\n", fixed = TRUE)[[1]], value = TRUE)



wr <- function(p, v) {
  dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
  writeBin(if (is.raw(v)) v else charToRaw(v), p)
}
rd   <- function(p) if (file.exists(p)) readBin(p, "raw", file.info(p)$size) else NULL
lf   <- function(lines) paste0(paste(lines, collapse = "\n"), "\n")
new_host <- function(nm, files) {
  root <- make_fake_tree(file.path(tempdir(), nm), files)
  for (f in TOOLS) file.copy(file.path(PROJ, "src", f), file.path(root, "src", f), overwrite = TRUE)
  # doc/identifiers.tsv is what configures M1. A host without it has an
  # unconfigured gate, which postrun refuses to run with -- so a fake host needs
  # it for the same reason a real one does.
  #
  # It comes from the FIXTURE, not from this project's own doc/. A real
  # identifiers.tsv is a fact about one study, it is legitimately empty in a fresh
  # project, and its contents are themselves disclosive -- see the fixture header.
  file.copy(file.path(PROJ, "src", "tests", "fixtures", "identifiers.tsv"),
            file.path(root, "doc", "identifiers.tsv"), overwrite = TRUE)
  # ...and the allowlist, for the same reason. A fake host with no allowlist runs
  # default-deny and admits nothing, which would make every INCLUDE assertion below
  # fail for a reason that has nothing to do with what is being tested.
  file.copy(file.path(PROJ, "src", "tests", "fixtures", "allowlist.tsv"),
            file.path(root, "doc", "allowlist.tsv"), overwrite = TRUE)
  root
}
copy_tree <- function(from, to) {
  unlink(to, recursive = TRUE, force = TRUE)
  dir.create(to, recursive = TRUE, showWarnings = FALSE)
  file.copy(list.files(from, full.names = TRUE, all.files = TRUE, no.. = TRUE),
            to, recursive = TRUE, copy.date = TRUE)
  normalizePath(to, winslash = "/", mustWork = TRUE)
}

# --- the shared fixture, built once -------------------------------------------
# One real round trip is expensive (three R subprocesses), and every scenario
# below wants the same starting point, so it is built once and cloned.
NEWA <- "new body\nline two\n"          # LF form; test 4 ships the CRLF form of THIS
PNG <- as.raw(c(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x0d, 0x0d, 0xff))
SEED <- list("analysis/a.R"     = "old body",
             "analysis/keep.R"  = "untouched",
             "doc/notes.md"     = "to be deleted",
             "doc/crlf.txt"     = "one\r\ntwo\r\n",
             "doc/img.png"      = PNG,
             "results/out.txt"  = "bianca owns this")

B0 <- new_host("mv_bianca0", SEED)
r0 <- r_run(B0, "src/sync_check.R", "write")
expect(r0$status == 0L, paste("fixture: Bianca writes an epoch-1 baseline —", r0$out))

L0 <- new_host("mv_local0", SEED)
demote_to_consumer(L0)                                          # local is NOT the author
unlink(file.path(L0, "results"), recursive = TRUE)             # results/ is Bianca-owned
file.copy(file.path(B0, "doc/FILE_MANIFEST.tsv"), file.path(L0, "doc/FILE_MANIFEST.tsv"))

wr(file.path(L0, "analysis/a.R"),      NEWA)                    # CHANGED, text
wr(file.path(L0, "analysis/new/sub.R"), "in a new subdir")      # NEW, needs mkdir -p
wr(file.path(L0, "doc/img.png"), as.raw(c(0x89, 0x50, 0x0d, 0x0d, 0x0a, 0x42)))  # CHANGED, binary w/ CR
unlink(file.path(L0, "doc/notes.md"))                          # DELETED -> tombstone

p0 <- r_run(L0, "src/pack_transfer.R", "--pack")
expect(p0$status == 0L, paste("fixture: local packs a bundle —", p0$out))
BID <- list.dirs(file.path(L0, "wharf/to_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(BID) == 1L, "fixture: exactly one bundle was produced")
BUNDLE0 <- file.path(L0, "wharf/to_bianca", BID[1])
BID <- BID[1]

expect(file.exists(file.path(BUNDLE0, "move.sh")),
       "the packer ships move.sh inside the bundle (a bundle must be self-placing)")

# A scenario = a pristine clone of Bianca with the bundle already in its wharf.
scen <- function(nm) {
  root <- copy_tree(B0, file.path(tempdir(), paste0("mv_", nm)))
  dir.create(file.path(root, "wharf/to_bianca"), recursive = TRUE, showWarnings = FALSE)
  copy_tree(BUNDLE0, file.path(root, "wharf/to_bianca", BID))
  root
}
epoch_of <- function(root) U$read_manifest_header(file.path(root, "doc/FILE_MANIFEST.tsv"))$epoch

# PLACEMENT.tsv is the bundle's identity, so any test that edits it must re-derive
# the bundle_id and rename the dir — otherwise the id check fires first and the
# test proves only that the id check works, which is a different test.
retarget <- function(root, bid, from, to) {
  bdir <- file.path(root, "wharf/to_bianca", bid)
  pl   <- readLines(file.path(bdir, "PLACEMENT.tsv"), warn = FALSE)
  pl   <- sub(paste0("\t", from, "\t"), paste0("\t", to, "\t"), pl, fixed = TRUE)
  writeBin(charToRaw(lf(pl)), file.path(bdir, "PLACEMENT.tsv"))
  nid  <- substr(U$hash_hex(U$content_hash(file.path(bdir, "PLACEMENT.tsv"), "text")), 1L, 12L)
  mt   <- readLines(file.path(bdir, "BUNDLE_META.tsv"), warn = FALSE)
  mt   <- sub(paste0("^bundle_id\t.*$"), paste0("bundle_id\t", nid), mt)
  writeBin(charToRaw(lf(mt)), file.path(bdir, "BUNDLE_META.tsv"))
  file.rename(bdir, file.path(root, "wharf/to_bianca", nid))
  nid
}

## --- 1. dry run is genuinely dry ---------------------------------------------
R1 <- scen("dry")
d <- run_move(R1, BID)
expect(d$status == 0L, paste("dry run exits 0 on a clean bundle —", d$out))
expect(grepl("DRY RUN", d$out), "dry run says so")
expect(grepl("UPDATE +analysis/a.R", d$out), "dry run classifies the edited file as UPDATE")
expect(grepl("NEW +analysis/new/sub.R", d$out), "dry run classifies the added file as NEW")
expect(grepl("DELETE +doc/notes.md", d$out), "dry run plans the tombstone")
expect(epoch_of(R1) == 1L, "dry run leaves the baseline at epoch 1")
expect(file.exists(file.path(R1, "wharf/to_bianca", BID, "PLACEMENT.tsv")),
       "dry run leaves the bundle in the wharf")
expect(identical(rd(file.path(R1, "analysis/a.R")), charToRaw("old body")),
       "dry run does not touch a single destination byte")
expect(file.exists(file.path(R1, "doc/notes.md")), "dry run does not delete the tombstone target")
expect(!dir.exists(file.path(R1, "archive")), "dry run creates no journal")

## --- 1b. a bug names itself instead of exiting in silence --------------------
# move.sh runs under `set -e`, which kills it the instant any unguarded command
# returns non-zero -- and bash prints NOTHING when it does. On Bianca's first real
# placement (2026-09-02) that produced a banner, a prompt, and no way to tell a
# refusal from a crash from a success. Every deliberate refusal goes through
# halt() and says HALT; only a BUG can leave silently, which is precisely the case
# that most needs a line number. The ERR trap is therefore load-bearing for
# diagnosability, and a trap nobody exercises is a trap that has rotted.
#
# `false` is injected immediately after the traps are installed -- before argument
# parsing, before the placer-identity check -- so this measures the reporter and
# nothing else.
RE <- scen("errtrap")
bsh <- file.path(RE, "wharf/to_bianca", BID, "move.sh")
bl  <- readLines(bsh, warn = FALSE)
anch <- grep("^trap cleanup EXIT$", bl)
expect_equal(length(anch), 1L, "fixture: exactly one 'trap cleanup EXIT' to inject after")
if (length(anch) == 1L) {
  inj <- anch + 1L                      # 1-based line number of the injected `false`
  writeBin(charToRaw(lf(append(bl, "false", after = anch))), bsh)
  e <- run_move(RE, BID)
  expect_equal(e$status, 4L,
               paste("an unguarded failure exits 4 -- a status of its own, so a BUG is never",
                     "read as a validation HALT (1) or a partial placement (3). Got:", e$out))
  expect(grepl("INTERNAL ERROR", e$out, fixed = TRUE),
         paste("...and says so on stderr rather than dying mute -", e$out))
  expect(grepl(paste0("line ", inj, " "), e$out, fixed = TRUE),
         paste("...naming the exact line, which is the whole point (expected line", inj, ") -", e$out))
  expect(grepl("the command that failed: false", e$out, fixed = TRUE),
         "...and the command, because a line number alone moves with the next edit")
  expect(grepl("nothing was changed", e$out, ignore.case = TRUE),
         "...and whether the tree was touched, the first thing an operator needs to know")
  expect(!dir.exists(file.path(RE, "archive")) &&
           identical(rd(file.path(RE, "analysis/a.R")), charToRaw("old body")),
         "and a crash during validation really does leave the tree alone")
}

## --- 1c. the trap does not fire on a deliberate refusal ----------------------
# The danger of `set -E` is a trap that fires on guarded failures -- every
# `... || halt` in this file is a command returning non-zero on purpose. If the
# ERR trap caught those, every HALT would be reported as an internal error and the
# distinction between "refused" and "broken" would be gone.
RF <- scen("errtrap_halt")
wr(file.path(RF, "analysis/a.R"), "drifted on this host")     # provokes a real refusal
writeBin(charToRaw("# epoch=99\n# content_hash=sha256:0\n"),
         file.path(RF, "doc/FILE_MANIFEST.tsv"))              # ...an A0 stale-baseline HALT
h <- run_move(RF, BID)
expect_equal(h$status, 1L, paste("a deliberate refusal still exits 1, not 4 -", h$out))
expect(grepl("HALT", h$out, fixed = TRUE) && !grepl("INTERNAL ERROR", h$out, fixed = TRUE),
       paste("and reports HALT, not INTERNAL ERROR: set -E must not catch a guarded",
             "`|| halt`, or every refusal would look like a bug -", h$out))

## --- 1d. a manifest bigger than the pipe buffer (SIGPIPE) --------------------
# Bianca, first real placement: exit 141 = 128+13 = SIGPIPE. manifest_header_field
# was `tr -d '\r' < f | awk '...exit}'`. awk finds the field on the header line and
# exits; tr is still writing; tr dies of SIGPIPE; pipefail promotes 141 to the
# pipeline's status; set -e kills the script. The captured VALUE was correct --
# only the status was fatal, and nothing printed.
#
# It survived every test here because it is a race that needs the file to exceed
# the pipe buffer (64 KiB). 70 rows on MSYS are buffered before awk can exit.
# So the fixture forces the losing side of the race rather than hoping for it.
RG <- scen("sigpipe")
mfp <- file.path(RG, "doc/FILE_MANIFEST.tsv")
writeBin(charToRaw(lf(c(readLines(mfp, warn = FALSE),
                        sprintf("pad/f%05d.txt\ttext\t%s\t1", 1:5000, fake_hash("a"))))),
         mfp)
expect(file.info(mfp)$size > 65536,
       "fixture: the padded manifest exceeds the 64 KiB pipe buffer, so the writer
       still has data when an early-exiting reader quits")
sp <- run_move(RG, BID)
expect(sp$status != 141L,
       paste("a manifest larger than the pipe buffer does not kill move.sh with SIGPIPE.",
             "141 here means an early-exiting reader is back in front of a pipe. Got:",
             sp$status, "-", sp$out))
expect(sp$status == 1L && grepl("HALT", sp$out, fixed = TRUE),
       paste("...it reaches the corrupt-baseline HALT instead, which is the correct verdict",
             "on a manifest whose body no longer matches its header -", sp$out))

## --- 1e. no pipeline in the shell tooling feeds an early-exiting reader ------
# The behavioural test above only covers the call site that happened to fire. This
# is the invariant: a reader that stops before its input does sends SIGPIPE
# upstream, and under `pipefail` + `set -e` that is a silent death which shows up
# only on a slow filesystem, or only for a big input, or only on someone else's
# machine. A lint is the right shape for it -- the race is not reliably testable,
# but its syntactic cause is.
#
# T-33, 2026-09-10: THIS LINT HAD NO POSITIVE CONTROL, and that cost it most of
# its reach. `expect_equal(length(hazard), 0L)` over three files that contain no
# hazard is satisfied just as well by a pattern that matches NOTHING, so nobody
# was ever going to notice how narrow it had become. Measured against fifteen
# spellings of the same hazard, the pattern saw seven. Every GNU long option was
# invisible -- `grep\s+-[A-Za-z]*[qm]` requires a SHORT option, because after the
# `-` it wants `[A-Za-z]`, and `--quiet` offers a second `-`. So were `read`,
# `mapfile` and `readarray`, one of which (`| while read ... break`) is the exact
# shape of the 2026-09-02 bug this lint was written for.
#
# The scan is now a FUNCTION, driven below by fixtures whose verdict is known,
# through the same code path as the real files. That is the only thing that makes
# "0 hazards" mean "none present" rather than "none matchable".
sigpipe_hazards <- function(code) {
  code <- code[!grepl("^\\s*#", code)]
  # bash continues a line that ends in `|` or `\`; so must this, or a pipeline
  # split across two lines is scanned as two safe halves.
  while (any(j <- grepl("(\\||\\\\)\\s*$", code) & seq_along(code) < length(code))) {
    k <- which(j)[1]
    code[k] <- paste(sub("\\\\\\s*$", "", code[k]), trimws(code[k + 1L]))
    code <- code[-(k + 1L)]
  }
  # A pipe, then optional `VAR=value ` prefixes, then a reader that can stop early.
  # -Eq, -Fxq and a `LC_ALL=C ` prefix all slipped past the first version of this
  # pattern; the long options slipped past the second. Both are recorded because
  # they are the same lesson twice: this pattern is worth exactly what its
  # controls prove it is worth.
  PIPE <- "(^|[^|])\\|\\s*(\\{\\s*)?([A-Za-z_][A-Za-z0-9_]*=\\S*\\s+)*"
  # `(-\\S+\\s+)*` before the option that matters: the early-exiting flag is not
  # always the FIRST one. `grep --invert-match --max-count=4` slipped through the
  # first draft of this widening for exactly that reason, which is the third time
  # this pattern has been too narrow and the second time the controls caught it.
  EARLY <- paste0(
    "(head\\b",                                        # any head, long or short
    "|grep\\s+(-\\S+\\s+)*(-[A-Za-z]*[qml]|--(quiet|silent|max-count|files-with-matches))",
    "|sed\\s+-n\\s*.[0-9]*[pq];q.|sed\\s+[0-9]*q\\b",  # sed with an explicit quit
    "|mapfile\\b|readarray\\b)")
  hazard <- grep(paste0(PIPE, EARLY), code, value = TRUE)
  # `| awk` is only a hazard when the awk program can exit early; awk that reads
  # to EOF is fine and is used deliberately (manifest_body_hash pipes into sort).
  awkpipe <- grep(paste0(PIPE, "awk"), code, value = TRUE)
  hazard <- c(hazard, awkpipe[grepl("\\bexit\\b", awkpipe)])
  # `read` behind a pipe is the same hazard wearing bash's own clothes, but
  # `| while read ...; do ...; done` that runs to EOF is a normal, SAFE idiom.
  # So: a bare `read` is a hazard, and a read LOOP is a hazard only if it can
  # leave early.
  # `(while|until)\\s+` between the pipe and the read: `| while IFS= read -r ln;
  # do break; done` is the literal shape of the 2026-09-02 bug, and it does not
  # put `read` immediately behind the pipe.
  readpipe <- grep(paste0(PIPE, "((while|until)\\s+)?([A-Za-z_][A-Za-z0-9_]*=\\S*\\s+)*",
                          "(read|mapfile|readarray)\\b"), code, value = TRUE)
  hazard <- c(hazard, readpipe[!grepl("\\|\\s*(while|until)\\b", readpipe) |
                                 grepl("\\b(break|return|exit)\\b", readpipe)])
  unique(hazard)
}

## --- 1e(i). the lint's own controls, before its verdict is trusted -----------
# Each line below IS the hazard, in a spelling someone could plausibly write. A
# lint that cannot return a hit passes everything, which is the exact class of
# defect T-33 exists to find.
.sp_must_catch <- c(
  "cat f | head -1",
  "cat f | head --lines=1",
  "cat f | grep -q '^x'",
  "cat f | grep -m1 '^x'",
  "cat f | grep -l '^x'",
  "cat f | LC_ALL=C grep -Fxq 'x'",
  "cat f | grep --quiet '^x'",
  "cat f | grep --max-count=1 '^x'",
  "cat f | grep --invert-match --max-count=4 '^move.sh$'",
  "cat f | sed -n '1p;q'",
  "cat f | sed 1q",
  "cat f | awk '/x/{print; exit}'",
  "cat f | { IFS= read -r ln; }",
  "cat f | read -r first",
  "cat f | while IFS= read -r ln; do break; done",
  "cat f | mapfile -n 1 arr")
.sp_missed <- .sp_must_catch[!(.sp_must_catch %in% sigpipe_hazards(.sp_must_catch))]
expect_equal(length(.sp_missed), 0L,
             paste0("POSITIVE CONTROL: every spelling of an early-exiting reader is seen. ",
                    "Unseen: ", paste(.sp_missed, collapse = " || ")))

# ...and the safe forms, so the lint cannot buy its reach by flagging everything.
# A lint that fires on `| sort` would be turned off within a week, and then the
# hazard is uncovered again with nobody the wiser.
.sp_must_pass <- c(
  "cat f | sort | uniq",
  "cat f | awk '{ print $2 }'",
  "cat f | while IFS= read -r ln; do echo \"$ln\"; done",
  "grep -q '^x' f",                    # no pipe: the reader opens the file itself
  "LC_ALL=C grep -q '^[ -~]*$' <<< \"$p\"",   # a here-string is not a pipe
  "printf '%s\\n' \"$x\" | cat")
.sp_false <- sigpipe_hazards(.sp_must_pass)
expect_equal(length(.sp_false), 0L,
             paste0("NEGATIVE CONTROL: a reader that runs to EOF, and a non-pipe, are not ",
                    "flagged. Wrongly flagged: ", paste(.sp_false, collapse = " || ")))

# The continuation join is load-bearing and is itself a place a hazard can hide.
expect_equal(length(sigpipe_hazards(c("cat f |", "  head -1"))), 1L,
             "a pipeline split across two lines is joined before scanning, not read as two safe halves")

## --- 1e(ii). the lint ---------------------------------------------------------
# Paths, not bare names, since .githooks/pre-commit is not under src/. It is in
# this list because it is shell tooling in this repository and the race does not
# care which directory a script lives in -- and because a lint nobody extends
# stops covering the code that gets written after it.
for (shf in c("src/move.sh", "src/config.sh", ".githooks/pre-commit")) {
  hazard <- sigpipe_hazards(readLines(file.path(PROJ, shf), warn = FALSE))
  expect_equal(length(hazard), 0L,
               paste0(shf, ": a pipeline feeds a reader that can exit early -- ",
                      "SIGPIPE upstream, promoted to fatal by pipefail. Have the reader ",
                      "open the file itself. Offending: ",
                      paste(trimws(hazard), collapse = " || ")))
}

## --- 2. the happy path, end to end -------------------------------------------
R2 <- scen("apply")
a <- run_move(R2, BID, "--apply")
expect(a$status == 0L, paste("apply exits 0 —", a$out))
expect(identical(rd(file.path(R2, "analysis/a.R")), charToRaw(NEWA)), "the edited file is placed")
expect(identical(rd(file.path(R2, "analysis/new/sub.R")), charToRaw("in a new subdir")),
       "a new file in a new subdirectory is placed (mkdir -p)")
expect(!file.exists(file.path(R2, "doc/notes.md")), "the tombstone target is deleted")
expect(identical(rd(file.path(R2, "results/out.txt")), charToRaw("bianca owns this")),
       "a Bianca-owned results/ file is untouched by an inbound push")
expect(identical(rd(file.path(R2, "analysis/keep.R")), charToRaw("untouched")),
       "a file the bundle does not mention is untouched")
expect(epoch_of(R2) == 2L, "the baseline advances to epoch 2")
expect(!dir.exists(file.path(R2, "wharf/to_bianca", BID)), "the wharf bundle dir is removed")
# ...and so is to_bianca/ itself, when that bundle was the last thing in it (6a).
# rmdir, not rm -r: the OS refuses a non-empty directory, so a second bundle that
# has NOT been placed can never be taken out by this. The next pack recreates the
# directory -- both senders build it with dir.create(recursive = TRUE) -- but
# across hosts that falls to the SFTP client's mkdir, which is why the placer says
# out loud that it removed it.
expect(!dir.exists(file.path(R2, "wharf/to_bianca")),
       "and to_bianca/ goes with it -- the whole inbound dir is retired, not just the bundle")
# D27: the closing advice. The new baseline now goes home inside a review bundle,
# and when nothing else is going home postrun --pack builds one that carries only
# the baseline. The old line sent the operator to copy the manifest by hand: the
# unchecked copy D27 replaces.
expect(grepl("postrun.R --pack", a$out, fixed = TRUE),
       paste("the closing advice names postrun --pack as the way the baseline goes home (D27) -", a$out))
expect(!grepl("back to local", a$out, fixed = TRUE),
       "...and no longer says to carry the manifest home by hand")
expect(file.exists(file.path(R2, "doc/manifest_archive/FILE_MANIFEST_epoch1.tsv")),
       "the outgoing baseline is archived before being replaced")
JD <- file.path(R2, "archive/transfer_log", BID)
expect(file.exists(file.path(JD, "journal.tsv")), "a journal is written")
expect(file.exists(file.path(JD, "PLACEMENT.tsv")) && file.exists(file.path(JD, "move.sh")),
       "the control files are relocated into the transfer log")
jl <- readLines(file.path(JD, "journal.tsv"), warn = FALSE)
expect(sum(startsWith(jl, "COMMITTED")) == 4L,
       paste("every payload file and the tombstone are journaled COMMITTED (got",
             sum(startsWith(jl, "COMMITTED")), ")"))
expect(any(startsWith(jl, "BASELINE_INSTALLED")), "the baseline install is journaled")
# T-16: the full-tree check now runs inside every --apply that ends with the
# baseline installed, so the separate verify step an operator can forget is gone.
expect(grepl("TREE CHECK -- every tracked file against baseline epoch 2", a$out, fixed = TRUE),
       paste("the placed run announces the full-tree check against the epoch it just installed -",
             a$out))
expect(grepl("hashing [0-9]+ tracked file\\(s\\) under:", a$out),
       "...and says how many files it will hash, before the hashing starts")
expect(grepl("OK: every tracked file matches the manifest.", a$out, fixed = TRUE),
       "...and finds the tree matching the baseline")
expect(!grepl("Next: Rscript src/sync_check.R verify", a$out, fixed = TRUE),
       "the closing advice no longer sends the operator to the separate verify step")
expect(sum(startsWith(jl, "TREE_VERIFY\tOK")) == 1L,
       "and the journal records the check as TREE_VERIFY OK, with its counts")
expect(identical(rd(file.path(JD, "backup/doc__notes.md")), charToRaw("to be deleted")),
       "a deleted file's bytes survive in the backup dir")
expect(identical(rd(file.path(JD, "backup/analysis__a.R")), charToRaw("old body")),
       "an overwritten file's PREVIOUS bytes survive in the backup dir")

## --- 3. bash and R agree about content identity (I7/I8) ----------------------
# The two implementations of "same content" live in different languages and are
# never compared anywhere else in the suite.  If they drift, every exchange
# either false-HALTs or — far worse — false-passes.
v <- r_run(R2, "src/sync_check.R", "verify")
expect(v$status == 0L,
       paste("after placement, R's own verify agrees with what bash placed —", v$out))
expect(length(report_lines(v$out)) >= 2L,
       "fixture: R's verify printed a verdict block (count line and OK line) to compare against")
expect_equal(report_lines(a$out), report_lines(v$out),
             "bash's tree check prints what R's verify prints on the same tree")
man2 <- U$read_manifest(file.path(R2, "doc/FILE_MANIFEST.tsv"))
expect(man2$content_hash == U$manifest_body_hash(man2$rows),
       "the baseline bash installed is self-consistent under R's manifest_body_hash")
expect(identical(rd(file.path(R2, "doc/img.png")), as.raw(c(0x89, 0x50, 0x0d, 0x0d, 0x0a, 0x42))),
       "a binary payload holding 0x0D is placed byte-identically (never CR-stripped)")

## --- 4. CRLF in flight is now a REFUSAL, not a tolerated no-op --------------
# Until 2026-09-02 this test asserted the opposite: a text payload converted to
# CRLF in flight placed successfully, because identity was md5 of the CR-stripped
# bytes. With raw-byte identity the converted file is genuinely different content,
# and the receiver refuses it in phase A with nothing touched.
#
# That is the better outcome. The old behaviour placed bytes that differed from the
# ones the sender hashed, so the two hosts held different files while both verified
# clean. Now a converting transport is caught, loudly, before anything is written --
# and pack_transfer refuses to ship a CR in the first place, so the sender is told
# where it can still be fixed.
R4 <- scen("crlf")
bd <- file.path(R4, "wharf/to_bianca", BID)
fn <- file.path(bd, "analysis__a.R")
wr(fn, gsub("\n", "\r\n", NEWA, fixed = TRUE))            # as a CRLF-converting transfer would
c4 <- run_move(R4, BID, "--apply")
expect(c4$status == 1L,
       paste("a text payload converted to CRLF in flight is refused in phase A -", c4$out))
expect(grepl("CORRUPT PAYLOAD", c4$out, fixed = TRUE),
       "as a corrupt payload, which is what a converted file now is")
expect(identical(rd(file.path(R4, "analysis/a.R")), charToRaw("old body")),
       "with the destination untouched -- the old behaviour placed the converted bytes")
expect(grepl("Nothing was placed", c4$out, fixed = TRUE),
       "and says the transfer should be repeated rather than forced")

## --- 5. a corrupt payload halts before anything is touched -------------------
R5 <- scen("corrupt")
wr(file.path(R5, "wharf/to_bianca", BID, "analysis__a.R"), "tampered")
c5 <- run_move(R5, BID, "--apply")
expect(c5$status == 1L, paste("a corrupt payload is a phase-A HALT (exit 1) —", c5$out))
expect(grepl("CORRUPT PAYLOAD", c5$out), "and says so")
expect(identical(rd(file.path(R5, "analysis/a.R")), charToRaw("old body")),
       "nothing is placed when ANY payload file fails its hash")
expect(file.exists(file.path(R5, "doc/notes.md")), "and no tombstone is processed either")
expect(epoch_of(R5) == 1L, "and the baseline does not move")

## --- 6. a stray in the bundle halts, and is not read ------------------------
R6 <- scen("stray")
wr(file.path(R6, "wharf/to_bianca", BID, "SUBJ0301_stray.txt"), "should never have travelled")
c6 <- run_move(R6, BID, "--apply")
expect(c6$status == 1L, "a file in the bundle that PLACEMENT does not list is a HALT")
expect(grepl("stray file", c6$out), "and is reported as a stray")
expect(file.exists(file.path(R6, "wharf/to_bianca", BID, "SUBJ0301_stray.txt")),
       "the stray is left where it is — it may be sensitive, so it is named, not handled")
expect(identical(rd(file.path(R6, "analysis/a.R")), charToRaw("old body")), "and nothing is placed")

## --- 7. A0: a bundle packed against a different baseline halts ---------------
R7 <- scen("stale")
wr(file.path(R7, "results/out.txt"), "bianca moved on")
r7 <- r_run(R7, "src/sync_check.R", "write")             # Bianca is now at epoch 2
expect(r7$status == 0L, "fixture: Bianca advances its own baseline")
c7 <- run_move(R7, BID, "--apply")
expect(c7$status == 1L, "a bundle packed against a superseded baseline is a HALT")
expect(grepl("STALE BASELINE", c7$out), "and names A0 as the reason")
expect(identical(rd(file.path(R7, "analysis/a.R")), charToRaw("old body")), "with nothing placed")

## --- 8. receiver-side drift: skip and report, never clobber ------------------
R8 <- scen("drift")
wr(file.path(R8, "analysis/a.R"), "BIANCA EDITED THIS")
c8 <- run_move(R8, BID, "--apply")
expect(c8$status == 2L, paste("drift makes the run INCOMPLETE (exit 2), not failed —", c8$out))
expect(identical(rd(file.path(R8, "analysis/a.R")), charToRaw("BIANCA EDITED THIS")),
       "the drifted file is NOT overwritten")
expect(grepl("--force=analysis/a.R", c8$out), "and the report names the exact opt-in to discard it")
expect(identical(rd(file.path(R8, "analysis/new/sub.R")), charToRaw("in a new subdir")),
       "the files that are NOT drifted are still placed")
expect(epoch_of(R8) == 1L,
       "the baseline is NOT installed after an incomplete placement (it would publish a lie)")
expect(dir.exists(file.path(R8, "wharf/to_bianca", BID)),
       "and the bundle stays in the wharf so the run can be finished")

# ...and the second run, with the operator's explicit per-file decision.
c8b <- run_move(R8, BID, "--apply", "--force=analysis/a.R")
expect(c8b$status == 0L, paste("--force on that one path completes the run —", c8b$out))
expect(identical(rd(file.path(R8, "analysis/a.R")), charToRaw(NEWA)), "the sender's version wins")
expect(identical(rd(file.path(R8, "archive/transfer_log", BID, "backup/analysis__a.R")),
                 charToRaw("BIANCA EDITED THIS")),
       "and the discarded receiver version is recoverable from the backup")
expect(epoch_of(R8) == 2L, "now the baseline advances")

## --- 9. a tombstone whose target was edited is a conflict, with no force -----
R9 <- scen("tombconflict")
wr(file.path(R9, "doc/notes.md"), "unreviewed Bianca work")
c9 <- run_move(R9, BID, "--apply")
expect(c9$status == 2L, "a tombstone target that differs from old_hash makes the run incomplete")
expect(file.exists(file.path(R9, "doc/notes.md")), "the file is NOT deleted")
expect(grepl("CONFLICT", c9$out), "and it is reported as a conflict")
expect(!grepl("--force=doc/notes.md", c9$out),
       "no --force is offered: those bytes exist in no bundle and no backup, so a flag could not undo it")
c9b <- run_move(R9, BID, "--apply", "--force=doc/notes.md")
expect(c9b$status == 2L && file.exists(file.path(R9, "doc/notes.md")),
       "and --force does not delete it either — the conflict class has no force path at all")

## --- 10. resume: an interrupted run converges, and never calls its own work drift
R10 <- scen("resume")
# died AFTER the atomic rename, BEFORE the wharf source was unlinked
wr(file.path(R10, "analysis/a.R"), NEWA)
# died AFTER the unlink too, for a second file (A1 must not call this a partial transfer)
wr(file.path(R10, "analysis/new/sub.R"), "in a new subdir")
unlink(file.path(R10, "wharf/to_bianca", BID, "analysis__new__sub.R"))
d10 <- run_move(R10, BID)
expect(d10$status == 0L, paste("a half-placed bundle validates cleanly —", d10$out))
expect(grepl("ALREADY +analysis/a.R", d10$out),
       "a file already correctly in place is ALREADY-PLACED, never DRIFT (A4 hashes dest FIRST)")
expect(grepl("ALREADY +analysis/new/sub.R", d10$out),
       "and a missing payload file whose destination already matches is not a partial transfer (A1)")
c10 <- run_move(R10, BID, "--apply")
expect(c10$status == 0L, paste("and the resumed run completes —", c10$out))
expect(epoch_of(R10) == 2L, "reaching the same epoch as an uninterrupted run")
expect(!dir.exists(file.path(R10, "wharf/to_bianca", BID)), "and clearing the wharf")

## --- 11. containment (I13): where a bundle may NOT write ---------------------
R11 <- scen("results_dest")
n11 <- retarget(R11, BID, "analysis/a.R", "results/out.txt")
c11 <- run_move(R11, n11, "--apply")
expect(c11$status == 1L, "a bundle that tries to place into Bianca-owned results/ halts")
expect(grepl("outside the push scope", c11$out), "naming the push scope as the reason")
expect(identical(rd(file.path(R11, "results/out.txt")), charToRaw("bianca owns this")),
       "and results/ is untouched")

R11b <- scen("escape")
n11b <- retarget(R11b, BID, "analysis/a.R", "analysis/../../escape.R")
c11b <- run_move(R11b, n11b, "--apply")
expect(c11b$status == 1L, "a '..' component in a destination path halts")
# THE REASON, not merely the refusal. T-33, 2026-09-10: deleting move.sh's `..`
# case outright left the WHOLE of this file green -- 202 passed, 0 failed. The
# retargeted path is absent from MANIFEST_CANDIDATE.tsv, so the corroboration
# check further down halts on the same fixture in the same loop iteration, and a
# scenario that asserts only `status == 1L` cannot tell the two apart. A
# containment gate that can be removed without a single test noticing is not
# covered by 200 assertions; it is covered by none of them.
expect(grepl("'..' component in destination path", c11b$out, fixed = TRUE),
       paste("...and halts for THAT reason, not because the candidate manifest happens",
             "to disagree first -", c11b$out))
expect(!file.exists(file.path(dirname(R11b), "escape.R")), "and nothing is written outside the root")

R11c <- scen("denylist")
n11c <- retarget(R11c, BID, "analysis/a.R", "analysis/fit.rds")
c11c <- run_move(R11c, n11c, "--apply")
expect(c11c$status == 1L, "a denylisted extension in a bundle halts (spec sec 3)")
expect(grepl("denylisted", c11c$out), "and says which rule it broke")

R11d <- scen("manifest_as_payload")
n11d <- retarget(R11d, BID, "analysis/a.R", "doc/FILE_MANIFEST.tsv")
c11d <- run_move(R11d, n11d, "--apply")
expect(c11d$status == 1L, "the baseline may not travel as ordinary payload")
# Same over-determination as 11b: the manifest excludes itself, so it is absent
# from the candidate too and the corroboration check would halt anyway. 11 and
# 11c both pin their reason; this one was the variant that did not.
expect(grepl("the baseline may not travel as payload", c11d$out, fixed = TRUE),
       paste("...and says so, rather than halting on the candidate manifest -", c11d$out))

## --- 12. the bundle must be internally consistent ----------------------------
R12 <- scen("renamed")
file.rename(file.path(R12, "wharf/to_bianca", BID),
            file.path(R12, "wharf/to_bianca", "0123456789ab"))
c12 <- run_move(R12, "0123456789ab", "--apply")
expect(c12$status == 1L, "a renamed bundle dir halts (bundle_id is derived from PLACEMENT.tsv)")
expect(grepl("does not match its PLACEMENT", c12$out), "and says the id and the content disagree")

R12b <- scen("disagree")
bd12 <- file.path(R12b, "wharf/to_bianca", BID)
pl12 <- readLines(file.path(bd12, "PLACEMENT.tsv"), warn = FALSE)
pl12 <- sub("\tsha256:[0-9a-f]{64}\ttext", paste0("\t", fake_hash("0"), "\ttext"), pl12)
writeBin(charToRaw(lf(pl12)), file.path(bd12, "PLACEMENT.tsv"))
nid12 <- substr(U$hash_hex(U$content_hash(file.path(bd12, "PLACEMENT.tsv"), "text")), 1L, 12L)
mt12 <- sub("^bundle_id\t.*$", paste0("bundle_id\t", nid12),
            readLines(file.path(bd12, "BUNDLE_META.tsv"), warn = FALSE))
writeBin(charToRaw(lf(mt12)), file.path(bd12, "BUNDLE_META.tsv"))
file.rename(bd12, file.path(R12b, "wharf/to_bianca", nid12))
c12b <- run_move(R12b, nid12, "--apply")
expect(c12b$status == 1L,
       "a PLACEMENT hash the candidate manifest does not corroborate halts")
expect(grepl("MANIFEST_CANDIDATE disagree", c12b$out),
       "because the baseline installed at the end must describe the tree that was actually built")

## --- 13. one bundle in flight at a time (spec sec 4) -------------------------
R13 <- scen("twobundles")
copy_tree(file.path(R13, "wharf/to_bianca", BID),
          file.path(R13, "wharf/to_bianca", "ffffffffffff"))
c13 <- run_move(R13, BID, "--apply")
expect(c13$status == 1L, "two unprocessed bundles in the wharf is a HALT")
expect(grepl("oldest first|other unprocessed bundle", c13$out), "telling the operator to clear the oldest")

R13b <- scen("looseroot")
wr(file.path(R13b, "wharf/somefile.txt"), "loose")
c13b <- run_move(R13b, BID, "--apply")
expect(c13b$status == 1L, "a loose file at the wharf root is always a stray")

## --- 14. the placer refuses to run outside its own project -------------------
R14  <- scen("elsewhere")
R14b <- scen("otherproject")
c14 <- sh_run(BASH, file.path(R14, "wharf/to_bianca", BID, "move.sh"),
              paste0("--root=", R14b), "--apply")
expect(c14$status == 1L, "a bundle from one project root may not be placed into another (I13)")
expect(grepl("not a bundle in this project's configured wharf", c14$out, fixed = TRUE),
       "and the containment check says so")
expect(identical(rd(file.path(R14b, "analysis/a.R")), charToRaw("old body")),
       "with the other project untouched")

## --- 15. a missing control file is a HALT, not a partial placement -----------
R15 <- scen("nometa")
unlink(file.path(R15, "wharf/to_bianca", BID, "BUNDLE_META.tsv"))
c15 <- run_move(R15, BID, "--apply")
expect(c15$status == 1L, "a bundle missing a control file halts")
expect(grepl("missing its control file", c15$out), "naming the file")

## --- 16. the candidate must be the successor of what this host holds --------
# Found by mutation: removing this check passed the whole suite. A0 makes it look
# redundant -- it already pins (epoch, content_hash) -- but the epoch is header
# text that NO hash covers (manifest_io.R says so explicitly), so a corrupted or
# hand-edited one survives every other check and is then INSTALLED as the baseline.
# A baseline whose epoch did not advance breaks monotonicity permanently: every
# later A0 on both hosts compares against a counter that went backwards.
R16 <- scen("epochjump")
bd16 <- file.path(R16, "wharf/to_bianca", BID)
mc16 <- readLines(file.path(bd16, "MANIFEST_CANDIDATE.tsv"), warn = FALSE)
mc16[1] <- sub("^# epoch=[0-9]+", "# epoch=7", mc16[1])   # body hash still covers the body
writeBin(charToRaw(lf(mc16)), file.path(bd16, "MANIFEST_CANDIDATE.tsv"))
mt16 <- sub("^candidate_epoch\t.*$", "candidate_epoch\t7",
            readLines(file.path(bd16, "BUNDLE_META.tsv"), warn = FALSE))
writeBin(charToRaw(lf(mt16)), file.path(bd16, "BUNDLE_META.tsv"))
c16 <- run_move(R16, BID, "--apply")
expect(c16$status == 1L, "a candidate manifest that is not base+1 halts")
expect(grepl("candidate epoch", c16$out), "naming the epoch as the reason")
expect(epoch_of(R16) == 1L, "and no baseline with a jumped epoch is installed")

## --- 17. A1: a partial transfer changes NOTHING ------------------------------
# Found by mutation. Without A1 a missing payload file is not noticed until phase B
# reaches it -- by which time earlier files are already placed. A partial transfer
# must be a phase-A HALT with the tree untouched, not a placement that happens to
# stop somewhere.
R17 <- scen("partial")
unlink(file.path(R17, "wharf/to_bianca", BID, "analysis__a.R"))   # and dest does NOT match
c17 <- run_move(R17, BID, "--apply")
expect(c17$status == 1L, "a payload file missing from the bundle is a phase-A HALT")
expect(grepl("partial transfer", c17$out), "reported as a partial transfer")
expect(!file.exists(file.path(R17, "analysis/new/sub.R")),
       "and NOTHING is placed -- not even the files that did arrive intact")
expect(file.exists(file.path(R17, "doc/notes.md")), "and no tombstone is processed")
expect(epoch_of(R17) == 1L, "and the baseline does not move")

## --- 18. the receiver's own baseline must describe its own body --------------
# Found by mutation. Every classification below A0 is made against these rows; if
# the header does not cover them, the comparison is against a fiction and a truncated
# baseline would silently re-classify the rows it lost.
R18 <- scen("corruptbaseline")
mn18 <- readLines(file.path(R18, "doc/FILE_MANIFEST.tsv"), warn = FALSE)
writeBin(charToRaw(lf(mn18[-length(mn18)])),         # drop a row, leave the header
         file.path(R18, "doc/FILE_MANIFEST.tsv"))
c18 <- run_move(R18, BID, "--apply")
expect(c18$status == 1L, "a local baseline whose header does not cover its body halts")
expect(grepl("LOCAL baseline is corrupt", c18$out), "before any classification is attempted")
expect(identical(rd(file.path(R18, "analysis/a.R")), charToRaw("old body")), "with nothing placed")

## --- 19. a kill AFTER the baseline install still converges --------------------
# Found by the adversarial audit 2026-09-02 and reproduced there under SIGKILL.
# The baseline is installed before the bundle is retired, so a kill in that window
# leaves the tree correct, the baseline advanced, and the bundle still in the
# wharf. Re-running -- which this script's own header calls the intended recovery
# -- then hit A0, because the bundle was packed against the PREVIOUS epoch. A0 has
# no override by design, so the operator was told "Nothing was changed" (false in
# substance: the placement had completed) and "re-pack" (wrong), while the
# leftover wharf dir blocked every later bundle at the one-in-flight check.
#
# The kill is injected into the BUNDLE'S OWN COPY of move.sh, which is how a real
# interruption looks: the source tree is untouched and the pristine placer is used
# for the recovery run.
R19 <- scen("postinstall_kill")
b19 <- file.path(R19, "wharf/to_bianca", BID)
mv19 <- file.path(b19, "move.sh")
src19 <- strsplit(rawToChar(rd(mv19)), "\n", fixed = TRUE)[[1]]
k <- grep('^journal "BASELINE_INSTALLED"', src19)
expect(length(k) == 1L, "fixture: found the BASELINE_INSTALLED journal line to cut after")
if (length(k) == 1L) {
  wr(mv19, paste0(paste(append(src19, "kill -9 $$", after = k), collapse = "\n"), "\n"))
  # --accept-new-placer: injecting into the bundle's copy makes it differ from the
  # installed placer, which move.sh halts on unless the difference is declared.
  d19 <- run_move(R19, BID, "--apply", "--accept-new-placer")
  # "Non-zero" is not "the kill fired". T-33, 2026-09-10: disabling
  # --accept-new-placer (the flag this run needs, because injecting into the
  # bundle's copy makes it differ from the installed placer) makes move.sh halt
  # with exit 1 BEFORE reaching the injected line -- and this precondition still
  # passed, so the recovery scenario below would have been testing recovery from
  # a placer-identity refusal while reporting it as recovery from a mid-run kill.
  # Scenario 21 already had the right idiom; this is it.
  expect(killed_by(d19$status, 9L),
         paste("fixture: the run DIED OF the injected SIGKILL, rather than exiting",
               "through one of move.sh's own statuses before reaching it -",
               d19$status, d19$out))
  expect(epoch_of(R19) == 2L, "fixture: the baseline WAS installed before the kill")
  expect(dir.exists(b19), "fixture: and the bundle is still in the wharf")

  # Recovery: put the real placer back and do exactly what the docs say -- re-run.
  file.copy(file.path(PROJ, "src", "move.sh"), mv19, overwrite = TRUE)
  r19 <- run_move(R19, BID, "--apply")
  expect(r19$status == 0L,
         paste("re-running after a post-install kill CONVERGES rather than halting on A0 -", r19$out))
  expect(grepl("ALREADY APPLIED", r19$out),
         "and says the placement was already complete, not that the baseline is stale")
  expect(grepl("TREE CHECK -- every tracked file against baseline epoch 2", r19$out, fixed = TRUE),
         "the ALREADY APPLIED recovery run runs the full-tree check too (T-16b) -- it used to exit 0 without looking")
  expect(!dir.exists(b19), "the wharf bundle dir is retired on the recovery run")
  expect(file.exists(file.path(R19, "archive/transfer_log", BID, "PLACEMENT.tsv")),
         "and the control files reach the transfer log")
  expect(epoch_of(R19) == 2L, "the baseline is not advanced a second time")
  expect(identical(rd(file.path(R19, "analysis/a.R")), charToRaw(NEWA)),
         "and the placed content is untouched by the recovery")

  # The wedge was that the leftover dir blocked EVERY later bundle. Prove it does not.
  #
  # T-33, 2026-09-10: this used to be `run_move(R19, BID, "--apply")`, which
  # builds the path `wharf/to_bianca/<BID>/move.sh` -- INSIDE the bundle
  # directory the assertion two lines above has just proved is gone. bash exits
  # 127 without ever running the placer, so `status != 0L` was true because the
  # SCRIPT was missing, not because move.sh decided there was nothing to place.
  # Any mutation to move.sh whatsoever left it green. The installed copy under
  # src/ survives bundle retirement, which is the whole point of installing it,
  # and is what an operator would actually re-run.
  v19 <- run_installed(R19, "--apply")
  expect(v19$status != 0L, "a third run finds nothing to do (the bundle is gone)")
  expect(grepl("HALT", v19$out, fixed = TRUE),
         paste("...and says so as a HALT from the placer itself, rather than the shell",
               "failing to find a script inside the retired bundle -", v19$out))
}

## --- 20. the already-applied branch demands BOTH pieces of evidence -----------
# It must not fire on a journal alone: an interrupted install can leave
# BASELINE_INSTALLED with the baseline not actually in place, and skipping A0 there
# would silently accept a genuinely stale bundle.
R20 <- scen("false_already")
j20 <- file.path(R20, "archive/transfer_log", BID)
dir.create(j20, recursive = TRUE, showWarnings = FALSE)
wr(file.path(j20, "journal.tsv"), "BASELINE_INSTALLED\tdoc/FILE_MANIFEST.tsv\tepoch=2 deadbeef\n")
c20 <- run_move(R20, BID, "--apply")
expect(c20$status == 0L,
       paste("a BASELINE_INSTALLED journal whose epoch does NOT match the local baseline is ignored -", c20$out))
expect(!grepl("ALREADY APPLIED", c20$out),
       "so the run places normally instead of skipping straight to retirement")
expect(epoch_of(R20) == 2L, "and the baseline advances exactly once")

## --- 21. Ctrl-C during placement STOPS the placement -------------------------
# Found by the adversarial audit 2026-09-02. `trap cleanup EXIT INT TERM HUP` ran
# the handler and then RESUMED the interrupted command list where it left off, so
# a Ctrl-C halfway through placing files went on to place the rest, install the
# new baseline and print SUCCESS -- the operator was shown a completed transfer
# they had explicitly cancelled. The second half was quieter and worse: the
# handler had spent cleanup's CLEANED flag, so a genuine failure later in that
# same run found the mid-promote restore and the temp sweep already marked done.
#
# The interrupt is injected into the BUNDLE'S OWN copy of move.sh, after the
# journal line marking the first payload file committed -- same technique as 19,
# and for the same reason: that is what a real interruption looks like from the
# tree's point of view, and the recovery run then uses the pristine placer.
# A signal death does not surface identically on the two hosts, and neither form
# can be confused with move.sh's own 1/2/3. On Linux -- Bianca -- the parent sees
# the usual 128+n. Under MSYS/Cygwin the child is a native Windows process whose
# exit code carries the raw wait status instead, so SIGINT arrives as 2<<8 = 512
# and SIGTERM as 15<<8 = 3840 (measured on this host, not assumed).

R21  <- scen("sigint_mid")
b21  <- file.path(R21, "wharf/to_bianca", BID)
mv21 <- file.path(b21, "move.sh")
s21  <- strsplit(rawToChar(rd(mv21)), "\n", fixed = TRUE)[[1]]
k21  <- grep('^ *journal "COMMITTED" "\\$dest" "\\$want"$', s21)
expect(length(k21) == 1L, "fixture: found the per-file COMMITTED journal line to interrupt after")
if (length(k21) == 1L) {
  wr(mv21, lf(append(s21, "kill -INT $$", after = k21)))
  i21 <- run_move(R21, BID, "--apply", "--accept-new-placer")

  expect(i21$status != 0L,
         paste("a SIGINT mid-placement ENDS the run instead of resuming past it -", i21$out))
  expect(killed_by(i21$status, 2L),
         paste("and DIES OF the signal rather than exiting through one of move.sh's own",
               "statuses (1/2/3) - got", i21$status))
  expect(grepl("INTERRUPTED by SIGINT", i21$out, fixed = TRUE),
         "and says on stderr which signal ended it")
  expect(!grepl("SUCCESS", i21$out, fixed = TRUE),
         "a cancelled transfer is never reported as a successful one")

  j21 <- file.path(R21, "archive/transfer_log", BID, "journal.tsv")
  jl21 <- if (file.exists(j21)) readLines(j21, warn = FALSE) else character(0)
  expect(sum(startsWith(jl21, "COMMITTED")) < 4L,
         paste("the placement really is cut short, not merely announced as such - got",
               sum(startsWith(jl21, "COMMITTED")), "of 4 COMMITTED"))
  expect(any(grepl("^ABORTED\t.*\trc=130$", jl21)),
         paste("the journal records the interrupt with the SIGNAL's status; inside a trap $? is",
               "whatever the shell was doing (usually 0), which would have suppressed the line -",
               paste(jl21, collapse = " | ")))
  expect(!any(startsWith(jl21, "BASELINE_INSTALLED")), "no baseline install is journaled")
  expect(epoch_of(R21) == 1L, "and the on-disk baseline is NOT advanced")
  expect(dir.exists(b21), "the bundle stays in the wharf, which is what makes the re-run possible")
  tmp21 <- list.files(R21, pattern = "^[.]sync_tmp[.]", recursive = TRUE, all.files = TRUE)
  expect(length(tmp21) == 0L,
         paste("cleanup still ran on the way out -- no temps left:", paste(tmp21, collapse = ", ")))

  # The interrupt must leave a state the documented recovery converges from (I10):
  # stopping the run is only correct if re-running finishes it.
  file.copy(file.path(PROJ, "src", "move.sh"), mv21, overwrite = TRUE)
  r21 <- run_move(R21, BID, "--apply")   # no flag: the placers agree again
  expect(r21$status == 0L,
         paste("re-running after the interrupt CONVERGES rather than halting -", r21$out))
  expect(epoch_of(R21) == 2L, "the baseline advances exactly once, on the run that finished")
  expect(identical(rd(file.path(R21, "analysis/a.R")), charToRaw(NEWA)),
         "the file committed before the interrupt is left as placed")
  expect(identical(rd(file.path(R21, "analysis/new/sub.R")), charToRaw("in a new subdir")),
         "and the ones the interrupt cut off are placed by the recovery run")
  expect(!file.exists(file.path(R21, "doc/notes.md")), "including the tombstone")
  expect(!dir.exists(b21), "with the bundle retired only once the placement is complete")
  v21 <- r_run(R21, "src/sync_check.R", "verify")
  expect(v21$status == 0L,
         paste("and R's own verify agrees with the interrupted-then-resumed result -", v21$out))
}

## --- 21b. the same holds for SIGTERM, with its own status ---------------------
R22 <- scen("sigterm_mid")
mv22 <- file.path(R22, "wharf/to_bianca", BID, "move.sh")
s22  <- strsplit(rawToChar(rd(mv22)), "\n", fixed = TRUE)[[1]]
k22  <- grep('^ *journal "COMMITTED" "\\$dest" "\\$want"$', s22)
# 21 asserts this and 21b was copied from 21 without it, so if that journal line
# in move.sh ever moves or is reworded, 21 fails loudly and 21b's five assertions
# would have vanished in silence. Found by the T-33 guard sweep 2026-09-09.
expect(length(k22) == 1L, "fixture: found the per-file COMMITTED journal line to interrupt after (SIGTERM)")
if (length(k22) == 1L) {
  wr(mv22, lf(append(s22, "kill -TERM $$", after = k22)))
  i22 <- run_move(R22, BID, "--apply", "--accept-new-placer")
  expect(killed_by(i22$status, 15L),
         paste("a SIGTERM mid-placement also dies of its own signal - got", i22$status))
  expect(grepl("INTERRUPTED by SIGTERM", i22$out, fixed = TRUE), "and names SIGTERM, not SIGINT")
  j22 <- file.path(R22, "archive/transfer_log", BID, "journal.tsv")
  expect(file.exists(j22) && any(grepl("^ABORTED\t.*\trc=143$", readLines(j22, warn = FALSE))),
         "journalled as rc=143, so on_signal's signal-number table is right for TERM too")
  expect(epoch_of(R22) == 1L, "and no baseline is installed")
}

## --- 22. the bundle's placer is checked against the installed one -------------
# Found 2026-09-02 by two independent cross-model reviewers. This script executes
# FROM THE BUNDLE, so whatever move.sh was on the sending host at pack time runs
# here, with this operator's permissions, on this tree -- and bundle_id is derived
# from PLACEMENT.tsv alone, so swapping move.sh does not even change the bundle's
# name. Carrying the placer is deliberate (the receiver need not already have the
# newer tool); adopting a DIFFERENT one silently is not.
R23  <- scen("placer_swap")
mv23 <- file.path(R23, "wharf/to_bianca", BID, "move.sh")
s23  <- rawToChar(rd(mv23))
wr(mv23, paste0(s23, "\n# an edit that arrived with the bundle\n"))
c23 <- run_move(R23, BID, "--apply")
expect(c23$status == 1L,
       paste("a bundle whose placer differs from the installed one HALTS in phase A -", c23$out))
expect(grepl("DIFFERENT placer", c23$out, fixed = TRUE), "saying that is why")
expect(grepl("Nothing was changed", c23$out, fixed = TRUE), "and nothing is placed")
expect(identical(rd(file.path(R23, "analysis/a.R")), charToRaw("old body")),
       "the tracked tree is untouched")
c23b <- run_move(R23, BID, "--apply", "--accept-new-placer")
expect(c23b$status == 0L,
       paste("--accept-new-placer proceeds, because a newer sender tool is legitimate -", c23b$out))
expect(grepl("accepted because", c23b$out, fixed = TRUE),
       "and says on stderr that a different placer ran")

## --- 23. the placer will not run twice on one tree ----------------------------
# The documented recovery is "re-run it", so a second process arriving while the
# first is alive is what a dropped session or a sleeping laptop invites. mkdir(2),
# not flock: mkdir is atomically exclusive on the parallel filesystems an HPC site
# actually runs, where flock is unreliable.
R24 <- scen("locked")
lk  <- file.path(R24, "archive/transfer_log/.placer.lock")
dir.create(lk, recursive = TRUE, showWarnings = FALSE)
wr(file.path(lk, "owner"), "pid\t999999\nhost\tsome-other-node\nstarted\t2026-09-02T00:00:00Z\n")
c24 <- run_move(R24, BID, "--apply")
expect(c24$status == 1L, paste("a lock held elsewhere stops the run -", c24$out))
expect(grepl("another placer is already running", c24$out, fixed = TRUE), "and says so")
expect(grepl("some-other-node", c24$out, fixed = TRUE), "naming the holder")
expect(identical(rd(file.path(R24, "analysis/a.R")), charToRaw("old body")), "with nothing placed")

# A holder on THIS host whose process is gone died without cleaning up. Breaking
# that lock is correct -- and must be announced, not silent.
wr(file.path(lk, "owner"),
   paste0("pid\t999999\nhost\t", Sys.info()[["nodename"]], "\nstarted\t2026-09-02T00:00:00Z\n"))
c24b <- run_move(R24, BID, "--apply")
expect(c24b$status == 0L, paste("a stale lock from a dead local pid is broken -", c24b$out))
expect(grepl("breaking a stale lock", c24b$out, fixed = TRUE), "with a warning that it happened")
expect(!dir.exists(lk), "and the lock is released when the run ends")

## --- 24. a dry run still creates nothing, lock included -----------------------
R25 <- scen("dryrun_nolock")
d25 <- run_move(R25, BID)
expect(d25$status == 0L, paste("the dry run succeeds -", d25$out))
expect(!dir.exists(file.path(R25, "archive")),
       "a dry run takes no lock, because taking one would create archive/ and a dry run creates nothing")

## --- 25. D5: deletion backups are purged on the retention schedule ------------
# A tombstone unlinks the live path but copies the bytes into the transfer log
# first, so a mistaken delete is recoverable. Nothing used to remove them, so the
# protocol quietly kept every file anyone had ever deleted -- including any deleted
# BECAUSE it held something it should not. Deletion is deferred, and this bounds it.
R26 <- scen("purge")
old <- file.path(R26, "archive/transfer_log/aaaaaaaaaaaa/backup")
new <- file.path(R26, "archive/transfer_log/bbbbbbbbbbbb/backup")
for (d in c(old, new)) { dir.create(d, recursive = TRUE, showWarnings = FALSE)
                         wr(file.path(d, "analysis__gone.R"), "deleted bytes") }
# cp -p preserves the ORIGINAL file's mtime, so the purge keys on the backup
# DIRECTORY's mtime -- when it was written -- not the files'.
Sys.setFileTime(old, Sys.time() - 200 * 86400)
c26 <- run_move(R26, BID, "--apply")
expect(c26$status == 0L, paste("the run succeeds -", c26$out))
expect(!dir.exists(old), "a backup dir older than backup_retention_days is purged by an ordinary run")
expect(dir.exists(new), "a recent one is kept, because recovery is the point of keeping it")
expect(grepl("purged 1 deletion-backup dir", c26$out, fixed = TRUE), "and the run says what it removed")

# --purge-backups=now is the spill case: a file deleted precisely because it held
# something it should not, where waiting out the retention window is the wrong answer.
R27 <- scen("purge_now")
b27 <- file.path(R27, "archive/transfer_log/cccccccccccc/backup")
dir.create(b27, recursive = TRUE, showWarnings = FALSE)
wr(file.path(b27, "analysis__spill.R"), "should never have existed")
p27 <- sh_run(BASH, file.path(R27, "wharf/to_bianca", BID, "move.sh"),
              paste0("--root=", R27), "--purge-backups=now")
expect(p27$status != 0L, "--purge-backups=now without --apply refuses")
expect(dir.exists(b27), "and destroys nothing")
p27b <- sh_run(BASH, file.path(R27, "wharf/to_bianca", BID, "move.sh"),
               paste0("--root=", R27), "--purge-backups=now", "--apply")
expect(p27b$status == 0L, paste("with --apply it runs -", p27b$out))
expect(!dir.exists(b27), "and removes the backup regardless of age")
expect(dir.exists(file.path(R27, "wharf/to_bianca", BID)),
       "it is a MODE, not a placement: the bundle is left in the wharf, unplaced")

## --- 26. the wharf may live OUTSIDE the project root -------------------------
# This is Bianca's actual shape, measured 2026-09-02:
#   root   /proj/<project>/<user-chosen dir>/
#   wharf  /proj/nobackup/<project>/wharf/<user>/<user>-<project>/
# Different filesystems, neither containing the other, so the receiver's wharf key  # RETIRED-OK: explains why the wharf must be absolute (pre-T-02 name)
# path relative to the root -- and "../.." is refused by the containment rule on
# purpose. An absolute wharf key is therefore not a convenience, it is the only  # RETIRED-OK: explains why the wharf must be absolute (pre-T-02 name)
# way the protocol runs on the machine it was written for.
R28 <- scen("abs_wharf")
W28 <- file.path(tempdir(), "outside_wh_A")   # a sibling of the root
unlink(W28, recursive = TRUE, force = TRUE)
expect(file.rename(file.path(R28, "wharf"), W28), "fixture: the wharf is moved outside the root")
W28 <- normalizePath(W28, winslash = "/", mustWork = TRUE)
# NEG-OK: W28 cannot be empty or wrong here. It is the return of
# normalizePath(mustWork = TRUE) on the line above, which ERRORS rather than
# returning "" if the directory is absent, and the file.rename that created it
# is asserted on the line before that. The vacuity mode this rule exists for --
# an absence claim satisfied by an empty haystack -- is closed by construction.
expect(!startsWith(W28, normalizePath(R28, winslash = "/", mustWork = TRUE)),
       "fixture: and really is outside it, not merely named differently")
wr(file.path(R28, "sync.conf"),
   paste0("track_dirs = analysis src doc results\n",
          "push_dirs  = analysis src doc\n",
          "wharf_bianca = ", W28, "\n"))
c28 <- sh_run(BASH, file.path(W28, "to_bianca", BID, "move.sh"),
              paste0("--root=", R28), "--apply")
expect(c28$status == 0L, paste("move.sh places from an absolute wharf outside the root -", c28$out))
expect(identical(rd(file.path(R28, "analysis/a.R")), charToRaw(NEWA)),
       "with the payload landing in the tracked tree as usual")
expect(!file.exists(file.path(R28, "doc/notes.md")), "and the tombstone applied")
expect(epoch_of(R28) == 2L, "and the baseline advanced")
expect(!dir.exists(file.path(W28, "to_bianca", BID)), "and the bundle retired from the outside wharf")
expect(dir.exists(file.path(R28, "archive/transfer_log", BID)),
       "the journal still lands under the ROOT, because log_dir stayed relative")

# Containment still bites: a bundle that is not under the CONFIGURED wharf is
# refused. Only the prefix being checked moved.
R29 <- scen("abs_wharf_escape")
W29 <- file.path(tempdir(), "outside_wh_B")
unlink(W29, recursive = TRUE, force = TRUE); dir.create(W29, recursive = TRUE)
wr(file.path(R29, "sync.conf"),
   paste0("track_dirs = analysis src doc results\n",
          "push_dirs  = analysis src doc\n",
          "wharf_bianca = ", normalizePath(W29, winslash = "/", mustWork = TRUE), "\n"))
# The bundle is still in the root's own wharf/, which the config no longer names.
c29 <- run_move(R29, BID, "--apply")
expect(c29$status == 1L, paste("a bundle outside the CONFIGURED wharf is refused -", c29$out))
expect(grepl("not a bundle in this project's configured wharf", c29$out, fixed = TRUE),
       "by the containment rule (I13)")
expect(identical(rd(file.path(R29, "analysis/a.R")), charToRaw("old body")), "with nothing placed")

## --- T-02 migration: the one exchange under the pinned pre-T-02 config.sh ----
# The real cutover is a single exchange: a bundle carrying the new tooling,
# placed ON Bianca by a run of the new move.sh whose config parser is still the
# old one (Bianca's installed src/config.sh, pinned below). That combination is
# exactly what these fixtures build, and it is the test that stands between the
# design and a HALT on the secure host (spec 8).
FIX_OLD_CFG <- file.path(PROJ, "src", "tests", "fixtures", "config_pre_t02.sh")
expect(U$content_hash(FIX_OLD_CFG, "text") ==
         "sha256:ad65c53795f052042fcb2820bdf81572b168170989ad0dc8fcafb134c518ff33",
       "fixture: the pinned pre-T-02 config.sh, byte for byte")

# The fake Bianca: the new R tooling (the new R parser cannot read an old-layout
# sync.conf, so it writes its baseline with none present), but the OLD bash
# parser, and an installed placer that differs from the bundle's by exactly one
# line, so the placer-identity check has something to compare.
MB <- new_host("t02_bianca", SEED)
wr(file.path(MB, "src", "config.sh"), rd(FIX_OLD_CFG))
wr(file.path(MB, "src", "move.sh"),
   c(rd(file.path(MB, "src", "move.sh")),
     charToRaw("\n# t02 migration fixture: the installed placer differs from the bundle's by exactly this line.\n")))
mb0 <- r_run(MB, "src/sync_check.R", "write")
expect(mb0$status == 0L, paste("fixture: Bianca writes its baseline without a sync.conf -", mb0$out))

# The fake local: ahead of that baseline, including the tooling itself. The
# packer on this leg applies the denylist and the name gate, not a content
# allowlist, so src/config.sh and src/move.sh travel like any other code.
ML <- new_host("t02_local", SEED)
demote_to_consumer(ML)
unlink(file.path(ML, "results"), recursive = TRUE)
file.copy(file.path(MB, "doc/FILE_MANIFEST.tsv"), file.path(ML, "doc/FILE_MANIFEST.tsv"))
wr(file.path(ML, "analysis/a.R"), NEWA)
mp <- r_run(ML, "src/pack_transfer.R", "--pack")
expect(mp$status == 0L, paste("fixture: local packs the migration bundle -", mp$out))
M_BID <- list.dirs(file.path(ML, "wharf/to_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(M_BID) == 1L, "fixture: exactly one migration bundle")
M_BUNDLE <- file.path(ML, "wharf/to_bianca", M_BID[1])
M_BID <- M_BID[1]
mpl <- readLines(file.path(M_BUNDLE, "PLACEMENT.tsv"), warn = FALSE)
expect(any(grepl("src/config.sh", mpl, fixed = TRUE)), "the bundle carries the new config.sh")
expect(any(grepl("src/move.sh", mpl, fixed = TRUE)), "and the new move.sh")

# The cwd MUST be the fake Bianca root: move.sh resolves src/config.sh against
# the cwd, and every other sh_run in this file runs from PROJ and would source
# the repo's own (new) config.sh, which is not the migration state.
run_at <- function(root, ...) { owd <- getwd(); on.exit(setwd(owd)); setwd(root); sh_run(...) }

# A fresh clone of the fake Bianca, with its own wharf OUTSIDE the root (so the
# bundle's $_SELF_DIR/../../../src/config.sh candidate resolves to nothing) and
# the migration bundle already carried in. Its sync.conf is the old per-host
# layout, which only the old parser still reads.
mig_clone <- function(nm) {
  root <- copy_tree(MB, file.path(tempdir(), paste0("t02mig_", nm)))
  # The directory is created BEFORE the normalizePath: on Windows, normalising
  # a path that does not exist yet warns, and mustWork = TRUE would turn that
  # into an error. (2026-11-28 review: the four t02mig warnings.)
  W0 <- file.path(root, "outside", "wharf")
  dir.create(file.path(W0, "to_bianca", M_BID), recursive = TRUE, showWarnings = FALSE)
  W <- normalizePath(W0, winslash = "/", mustWork = TRUE)
  expect(file.exists(file.path(root, "src", "config.sh")),
         "fixture: the clone carries Bianca's installed (old) config.sh")
  expect(!file.exists(file.path(dirname(W), "src", "config.sh")),
         "fixture: and the bundle's ../../../src/config.sh candidate resolves to nothing")
  copy_tree(M_BUNDLE, file.path(W, "to_bianca", M_BID))
  wr(file.path(root, "sync.conf"),
     paste0("supr_user = rehearsal\n",  # RETIRED-OK: an old-layout line the old parser reads
            "naiss_project = naiss2026-0-0000\n",
            paste0("wd_name = ", basename(root), "\n"),  # RETIRED-OK
            paste0("wharf_dir = ", W, "\n")))  # RETIRED-OK
  root
}

# 3a: the exchange places. The wharf can only come from the pre-T-02 key fallback,  # RETIRED-OK: names the migration exchange
# and the new config.sh lands byte for byte.
MB1 <- mig_clone("a_apply")
a1 <- run_at(MB1, BASH, file.path(MB1, "outside", "wharf", "to_bianca", M_BID, "move.sh"),
             paste0("--root=", MB1), "--accept-new-placer", "--apply")
expect(a1$status == 0L, paste("3a: the migration exchange places under the old config.sh -", a1$out))
expect(grepl("(from wharf_dir", a1$out, fixed = TRUE),  # RETIRED-OK: the fallback names the pre-T-02 key in its output
       "and the header says the wharf came from the fallback key, not wharf_bianca")
expect(grepl("TREE CHECK", a1$out, fixed = TRUE), "with the full placement running")
# T-02 drift: the sender packed with no sync.conf (it predates the shared file),
# and Bianca holds the old per-host one -- the drift WARN the spec expects on the
# T-02 exchange itself, produced by the new move.sh under the pinned config.sh.
expect(grepl("differs from the sender's", a1$out, fixed = TRUE),
       "and the drift WARN: sender absent, here the old per-host conf")
expect(identical(rd(file.path(MB1, "src", "config.sh")), rd(file.path(PROJ, "src", "config.sh"))),
       "Bianca's config.sh is now the new one, byte for byte")

# 3b: the dry run validates the same way and writes nothing.
MBb <- mig_clone("b_dry")
a2 <- run_at(MBb, BASH, file.path(MBb, "outside", "wharf", "to_bianca", M_BID, "move.sh"),
             paste0("--root=", MBb), "--accept-new-placer")
expect(a2$status == 0L, paste("3b: the dry run validates under the old config.sh -", a2$out))
expect(grepl("DRY RUN", a2$out, fixed = TRUE), "and says so")
expect(grepl("(from wharf_dir", a2$out, fixed = TRUE), "naming the fallback key")  # RETIRED-OK: the fallback names the pre-T-02 key in its output
expect(identical(rd(file.path(MBb, "analysis/a.R")), charToRaw("old body")), "with nothing written")

# 3c: an inherited environment variable must not pick the wharf. The old parser
# never assigns CFG_wharf_bianca, so without move.sh clearing it first, a value
# exported in the operator's shell would win the fallback's `${...+x}` test and
# become the wharf the containment check trusts (2026-11-28 final review).
run_with_env_wharf <- function(val, root, ...) {
  Sys.setenv(CFG_wharf_bianca = val)
  on.exit(Sys.unsetenv("CFG_wharf_bianca"))
  run_at(root, ...)
}
MBe <- mig_clone("e_env")
DECOY <- file.path(tempdir(), "t02mig_decoy_wharf")
dir.create(DECOY, showWarnings = FALSE)
a7 <- run_with_env_wharf(DECOY, MBe, BASH,
                         file.path(MBe, "outside", "wharf", "to_bianca", M_BID, "move.sh"),
                         paste0("--root=", MBe), "--accept-new-placer")
expect(a7$status == 0L, paste("3c: an exported CFG_wharf_bianca does not steer the old-parser wharf -", a7$out))
expect(grepl("(from wharf_dir", a7$out, fixed = TRUE), "the wharf still comes from the file's key")  # RETIRED-OK: the fallback names the pre-T-02 key in its output
expect(!grepl("t02mig_decoy_wharf", a7$out, fixed = TRUE), "and the exported decoy wharf is named nowhere")
expect(!nzchar(Sys.getenv("CFG_wharf_bianca")), "and the test leaves no CFG_wharf_bianca behind")

# 4: a receiver-side edit is DRIFT. The non-conflicting tooling still places
# (that is the whole point of the exchange), and the re-run then meets the new
# parser with the still-old file: the refusal, naming every retired line.
MB2 <- mig_clone("c_drift")
wr(file.path(MB2, "analysis/a.R"), "receiver-side edit the sender never saw")
a3 <- run_at(MB2, BASH, file.path(MB2, "outside", "wharf", "to_bianca", M_BID, "move.sh"),
             paste0("--root=", MB2), "--accept-new-placer", "--apply")
expect(a3$status == 2L, paste("4: a receiver-side edit is DRIFT and exits 2, not 1 -", a3$out))
expect(identical(rd(file.path(MB2, "src", "config.sh")), rd(file.path(PROJ, "src", "config.sh"))),
       "the non-conflicting tooling still placed -- config.sh is the new one")
a4 <- run_at(MB2, BASH, file.path(MB2, "outside", "wharf", "to_bianca", M_BID, "move.sh"),
             paste0("--root=", MB2), "--accept-new-placer", "--apply")
expect(a4$status != 0L, paste("the re-run parses the still-old file with the NEW parser -", a4$out))
expect(grepl("uses the old per-host layout", a4$out, fixed = TRUE), "with the refusal")
expect(grepl("line [0-9]+: 'supr_user'", a4$out), "naming the supr_user line")  # RETIRED-OK
expect(grepl("line [0-9]+: 'wd_name'", a4$out), "naming the wd_name line")  # RETIRED-OK
expect(grepl("line [0-9]+: 'wharf_dir'", a4$out), "naming the wharf_dir line")  # RETIRED-OK
expect(grepl("HALT", a4$out, fixed = TRUE), "and a HALT")
# The operator's step: swap in the shared file, clear the drift, re-run.
file.rename(file.path(MB2, "sync.conf"), file.path(MB2, "sync.conf.old"))
wr(file.path(MB2, "sync.conf"),
   paste0("wharf_bianca  = ", normalizePath(file.path(MB2, "outside", "wharf"), winslash = "/"), "\n",
          "uppmax_user   = rehearsal\n",
          "naiss_project = naiss2026-0-0000\n"))
wr(file.path(MB2, "analysis/a.R"), "old body")
a5 <- run_at(MB2, BASH, file.path(MB2, "outside", "wharf", "to_bianca", M_BID, "move.sh"),
             paste0("--root=", MB2), "--accept-new-placer", "--apply")
expect(a5$status == 0L, paste("after the swap and the drift cleared, the exchange completes -", a5$out))
expect(epoch_of(MB2) == 2L, "the baseline advanced")
expect(!dir.exists(file.path(MB2, "outside", "wharf", "to_bianca", M_BID)), "and the bundle retired")

# Review focus 1: the operator swaps sync.conf BEFORE the exchange runs. The
# old parser meets the new-layout file and halts with its own error; the
# tutorial's swap-back line is what undoes this.
MB3 <- mig_clone("d_early_swap")
wr(file.path(MB3, "sync.conf"),
   paste0("uppmax_user   = rehearsal\n",
          "naiss_project = naiss2026-0-0000\n",
          "wharf_bianca  = ", normalizePath(file.path(MB3, "outside", "wharf"), winslash = "/"), "\n"))
a6 <- run_at(MB3, BASH, file.path(MB3, "outside", "wharf", "to_bianca", M_BID, "move.sh"),
             paste0("--root=", MB3), "--accept-new-placer", "--apply")
expect(a6$status == 1L, paste("the early swap halts through the old parser -", a6$out))
expect(grepl("unknown setting 'uppmax_user'", a6$out, fixed = TRUE),
       "the old parser's own error, naming the first new key")
expect(grepl("HALT", a6$out, fixed = TRUE), "with a HALT")
expect(identical(rd(file.path(MB3, "analysis/a.R")), charToRaw("old body")), "and nothing placed")

## --- T-02 drift (to_bianca): the sender's sync.conf hash, the receiver's WARN --
# The sender records in BUNDLE_META the hash of the sync.conf it packed from.
# The two hosts are meant to hold the same file, so a difference is a WARN, never
# a halt -- and the WARN carries no direction ("copy theirs over yours"): on the
# T-02 exchange, obeying one would be the early swap spec 5.5 step 0 forbids, and
# on Bianca it would replace the gate settings with the workstation's.
#
# A second sender with L0's tree and baseline but its own sync.conf: the payload
# (and therefore the content-derived id) is unchanged, only the META line is new.
# Its wharf must be cleared first: L0's bundle is still in flight there, and one
# bundle in flight at a time is enforced on the sender side too.
Lx <- copy_tree(L0, file.path(tempdir(), "t02x_sender"))
wr(file.path(Lx, "sync.conf"), "# drift fixture X\n")
unlink(file.path(Lx, "wharf"), recursive = TRUE)
px <- r_run(Lx, "src/pack_transfer.R", "--pack")
expect(px$status == 0L, paste("fixture: the conf-carrying sender packs -", px$out))
BX <- list.dirs(file.path(Lx, "wharf/to_bianca"), recursive = FALSE, full.names = FALSE)
expect(identical(BX, BID), "same tree and baseline, so the same content-derived id")
BUNDLE_X <- file.path(Lx, "wharf/to_bianca", BX)

# A receiver: a pristine clone of B0 carrying the named bundle, with whatever
# sync.conf the case sets (or none -- B0 itself never gets one).
expect(!file.exists(file.path(B0, "sync.conf")), "fixture: B0 has no sync.conf")
dx <- function(nm, bsrc, conf) {
  root <- copy_tree(B0, file.path(tempdir(), paste0("t02dx_", nm)))
  dir.create(file.path(root, "wharf/to_bianca"), recursive = TRUE, showWarnings = FALSE)
  copy_tree(bsrc, file.path(root, "wharf/to_bianca", BID))
  if (is.null(conf)) expect(!file.exists(file.path(root, "sync.conf")),
                            paste0("fixture: the ", nm, " receiver has no sync.conf"))
  else wr(file.path(root, "sync.conf"), conf)
  root
}

# 1. identical confs: no drift WARN. The header's config line is the positive
#    control that this run read a conf at all.
R1 <- dx("same", BUNDLE_X, "# drift fixture X\n")
r1 <- run_move(R1, BID)
expect(r1$status == 0L, paste("1: identical confs place -", r1$out))
expect(!grepl("differs from the sender's", r1$out, fixed = TRUE), "and no drift WARN")
expect(grepl("config       :", r1$out, fixed = TRUE),
       "positive control: the header's config line")

# 2. a different conf, under --apply: it still places, and the WARN names both
#    hashes -- computed here exactly the way each side computes its own.
R2 <- dx("diff", BUNDLE_X, "# drift fixture Y\n")
r2 <- run_move(R2, BID, "--apply")
expect(r2$status == 0L, paste("2: a conf that differs still places -", r2$out))
expect(epoch_of(R2) == 2L, "and the epoch advanced")
expect(grepl("differs from the sender's", r2$out, fixed = TRUE), "with the drift WARN")
expect(grepl(U$content_hash(file.path(R2, "sync.conf"), "text"), r2$out, fixed = TRUE),
       "naming the receiver's hash")
expect(grepl(U$content_hash(file.path(Lx, "sync.conf"), "text"), r2$out, fixed = TRUE),
       "and the sender's")

# 3. a receiver with no sync.conf at all: here absent, and it places.
R3 <- dx("nocfg", BUNDLE_X, NULL)
r3 <- run_move(R3, BID)
expect(r3$status == 0L, paste("3: no local conf still places -", r3$out))
expect(grepl("here absent", r3$out, fixed = TRUE), "saying so in the WARN")

# 4. the ORIGINAL L0 bundle (packed before the shared conf existed) into a
#    receiver that likewise has none: both sides absent is agreement -- no WARN,
#    and the META pins the sender's absent state.
R4 <- dx("absent", BUNDLE0, NULL)
r4 <- run_move(R4, BID)
expect(r4$status == 0L, paste("4: sender absent, here absent, still places -", r4$out))
expect(!grepl("differs from the sender's", r4$out, fixed = TRUE) &&
       !grepl("sender recorded no config hash", r4$out, fixed = TRUE),
       "and neither drift WARN (both sides absent is agreement)")
expect(any(grepl("sync_conf_hash\tabsent",
             readLines(file.path(BUNDLE0, "BUNDLE_META.tsv"), warn = FALSE), fixed = TRUE)),
       "the META pins the sender's absent state")

# 5. an older sender: the META key itself is missing (a bundle from an older
#    pack_transfer.R). Removing the line does not change the bundle id -- that
#    derives from PLACEMENT.tsv, not from BUNDLE_META.
R5 <- dx("oldmeta", BUNDLE_X, "# drift fixture X\n")
m5 <- readLines(file.path(R5, "wharf/to_bianca", BID, "BUNDLE_META.tsv"), warn = FALSE)
expect(any(grepl("^sync_conf_hash\t", m5)),
       "fixture: the key is there before it is removed")
writeBin(charToRaw(lf(grep("^sync_conf_hash\t", m5, invert = TRUE,
                           value = TRUE))),
         file.path(R5, "wharf/to_bianca", BID, "BUNDLE_META.tsv"))
r5 <- run_move(R5, BID)
expect(r5$status == 0L, paste("5: an older sender's bundle still places -", r5$out))
expect(grepl("sender recorded no config hash", r5$out, fixed = TRUE),
       "with the WARN that the drift was not checked")

## --- 30 - the installed placer finds its own bundle --------------------------
# Typing a bundle id into a 100-character wharf path is not merely tedious. It is
# the step where an operator reaches for tab-completion INSIDE the wharf and ends
# up running the bundle's placer from a cwd that is not the project root, where
# neither ROOT nor the config parser resolves. The one-bundle-in-flight rule
# (spec sec 4) already makes "which bundle" have exactly one answer, so the
# placer can answer it itself and the operator never types the id.
#
# INBOUND is what containment (I13) checks, so these tests are as much about the
# discovery NOT weakening containment as about the convenience.

R30 <- scen("discover")
d30 <- run_installed(R30)
expect(d30$status == 0L,
       paste("the installed placer discovers the single bundle in the wharf -", d30$out))
expect(grepl(BID, d30$out, fixed = TRUE),
       "and NAMES the bundle it chose, so which one ran is on the record")

# An empty wharf must not surface as a containment failure: "not a bundle in this
# project's configured wharf" would send someone hunting a path bug that is not
# there, which is exactly the hour this change exists to give back.
R31 <- scen("discover_none")
unlink(file.path(R31, "wharf/to_bianca", BID), recursive = TRUE)
d31 <- run_installed(R31)
expect(d31$status == 1L, "an empty wharf halts")
expect(grepl("no bundle to place", d31$out, fixed = TRUE),
       paste("and says the wharf is empty rather than blaming containment -", d31$out))

# Two bundles: discovery cannot choose. It must refuse in the SAME vocabulary as
# the one-in-flight rule rather than inventing a second phrasing for one rule.
R32 <- scen("discover_two")
copy_tree(file.path(R32, "wharf/to_bianca", BID),
          file.path(R32, "wharf/to_bianca", "ffffffffffff"))
d32 <- run_installed(R32)
expect(d32$status == 1L, "two bundles in the wharf halt")
expect(grepl("OLDEST first", d32$out, fixed = TRUE),
       paste("under the one-bundle-in-flight rule, not a new discovery error -", d32$out))

# Discovery is a DEFAULT, not an override: naming a bundle still wins.
#
# T-33, 2026-09-10: this scenario used to hold ONE bundle, so the directory
# named by --inbound and the directory discovery would have chosen were the same
# one. Exit 0 then meant nothing -- dropping --inbound on the floor entirely
# (`--inbound=*) : ;;` in the argument parser) produced exactly the same run.
# With a SECOND bundle present, discovery provably refuses (scenario 32 above is
# that assertion), so reaching exit 0 is only possible if the explicit path was
# honoured. move.sh:494 names this risk in a comment; this is the fixture that
# makes the comment testable.
R33 <- scen("discover_explicit")
d33 <- sh_run(BASH, file.path(R33, "src", "move.sh"), paste0("--root=", R33),
              paste0("--inbound=", file.path(R33, "wharf/to_bianca", BID)))
expect(d33$status == 0L, paste("an explicit --inbound is still honoured -", d33$out))
# ...and that assertion ALONE cannot tell "honoured" from "silently ignored":
# this wharf holds one bundle, so the path named by --inbound and the path
# discovery would have chosen are the same directory, and dropping the argument
# on the floor produces an identical run (T-33, 2026-09-10; move.sh:494 names
# exactly this risk in a comment).
#
# The discriminator is an --inbound that discovery would NEVER have produced.
# Point it at a directory that is not a bundle: honoured, it halts naming that
# directory; ignored, INBOUND_AUTO stays 1, discovery finds the single bundle in
# the wharf and the run SUCCEEDS. Measured both ways rather than assumed.
#
# Two bundles was the other candidate and is wrong: the one-in-flight rule fires
# before the bundle is read, so an explicit --inbound halts there too and the
# test would have asserted the opposite of its own message.
e33 <- sh_run(BASH, file.path(R33, "src", "move.sh"), paste0("--root=", R33),
              paste0("--inbound=", file.path(R33, "doc")))
expect(e33$status == 1L,
       paste("an --inbound that is not a bundle is REFUSED, not quietly replaced by",
             "discovery -", e33$out))
# Matched as a SHAPE, not as the absolute path. R reports the scenario root as
# `C:/Users/.../Temp/RtmpXXXX/...` while the MSYS bash that runs move.sh prints
# `/tmp/RtmpXXXX/...` for the same directory, so `grepl(file.path(R33, "doc"),
# out, fixed = TRUE)` is FALSE on Windows however correct the tool is -- an
# assertion that could only ever fail here, which is the mirror image of the
# defect this whole sweep is about.
expect(grepl("not a bundle in this project's configured wharf", e33$out, fixed = TRUE) &&
         grepl("inbound:\\s+\\S+/doc\\b", e33$out),
       paste("...and the refusal names the directory that was actually given, which is",
             "only possible if --inbound was read -", e33$out))

# And the bundle's own placer is untouched: it still resolves INBOUND from its own
# location, which is the path every test above this one exercises.
R34 <- scen("discover_bundle_copy")
d34 <- run_move(R34, BID)
expect(d34$status == 0L, paste("the bundle's own placer still self-resolves -", d34$out))

## --- 31 - the built-in help is the header, so it must not truncate -----------
# usage() prints a FIXED LINE RANGE of this file's own header, which means the
# help silently changes whenever the header grows. That is how it had already
# come to stop one line into a paragraph about hashing, mid-sentence, before
# anyone added a line to USAGE. Nothing covered it, so nothing said so.
#
# The boundary asserted here is the end of the EXIT STATUS block: everything an
# operator needs, and nothing about why the placer is written in bash. If the
# header grows again, the second assertion fails and names the range to widen.
h <- sh_run(BASH, file.path(scen("help"), "src", "move.sh"), "--help")
expect(h$status == 0L, paste("--help exits 0 -", h$out))
expect(grepl("bash src/move.sh", h$out, fixed = TRUE),
       "the help shows the installed-copy form first")
expect(grepl("wharf/to_bianca/<bundle_id>/move.sh", h$out, fixed = TRUE),
       "...and still shows the bundle's own form, which a fresh receiver needs")
expect(grepl("EXIT STATUS", h$out, fixed = TRUE),
       "the help reaches the exit-status table")
expect(!grepl("WHY THIS IS BASH", h$out, fixed = TRUE),
       paste("and stops at a paragraph boundary rather than mid-sentence --",
             "if this fails, widen the sed range in usage() to match the header"))
expect(grepl("5  placed in full", h$out, fixed = TRUE),
       "the help lists exit status 5, the tree-check verdict (T-16b)")

## --- T-16a - bash classifies text/binary exactly as R does -------------------
# hash_mode_sh and TEXT_EXT_SH live in a marked block inside move.sh, and NOT in
# src/config.sh: move.sh sources the INSTALLED config.sh at start-up, before a
# bundle can replace it, so on the first exchange that ships the tree check the
# new placer would run against an old config.sh without the function and die
# after placement. This section extracts the block, sources it in a private
# bash, and pins its answer to R's hash_mode()/TEXT_EXT for names that exercise
# every branch of the rule (no extension, leading dots, multi-dot, case, a space,
# a trailing dot, and a path, not just a name).
m16a <- readLines(file.path(PROJ, "src", "move.sh"), warn = FALSE)
s16a <- which(m16a == "# >>> hash_mode_sh (extracted by test_move_sh.R T-16a)")
e16a <- which(m16a == "# <<< hash_mode_sh")
expect(length(s16a) == 1L && length(e16a) == 1L && e16a > s16a + 1L,
       "T-16a: the marked hash_mode_sh block exists in move.sh")
if (length(s16a) == 1L && length(e16a) == 1L && e16a > s16a + 1L) {
  blk16a <- file.path(tempdir(), "t16a_block.sh")
  writeBin(charToRaw(lf(m16a[(s16a + 1L):(e16a - 1L)])), blk16a)
  names16a <- c("a.R", "b.Rmd", "C.MD", "x.TSV", "noext", ".Rprofile",
                "..x.md", "notes.hidden.md", "a.tar.gz", "dir.d/file",
                "trail.", "y.yaml", "z.YML", "s.sh", "j.json", "t.txt",
                "c.csv", "p.png", "q.py", "sp ace.r")
  r16a <- sh_run(BASH, "-c",
                 '. "$1"; shift; for n in "$@"; do hash_mode_sh "$n"; done',
                 "_", blk16a, names16a)
  expect(r16a$status == 0L,
         paste("T-16a: the marked block sources and runs without error -", r16a$out))
  expect_equal(strsplit(r16a$out, "\n")[[1]], unname(U$hash_mode(names16a)),
               "T-16a: hash_mode_sh classifies each name exactly as R's hash_mode")
  t16a <- sh_run(BASH, "-c", '. "$1"; printf "%s" "$TEXT_EXT_SH"', "_", blk16a)
  expect_equal(sort(strsplit(trimws(t16a$out), " +")[[1]]), sort(U$TEXT_EXT),
               "T-16a: TEXT_EXT_SH holds the same ten extensions as R's TEXT_EXT (the drift tripwire)")
}

## --- T-16b - placed, but the tree does not match (exit 5) --------------------
# When the check finds a problem in files this bundle did not touch, the verdict
# is of its own: placement completed, baseline installed, wharf retired, and the
# tree does not match. That is exit 5 -- not a HALT (nothing to resolve and
# re-run) and not an internal error (no bug) -- and the run must say so, because
# an operator who re-runs after a 5 reading it as a failure would find nothing
# to do.
R16b <- scen("tree_mismatch")
wr(file.path(R16b, "results/out.txt"), "edited on bianca")   # DIFFER
wr(file.path(R16b, "results/fresh.txt"), "new here")         # UNTRACKED (never fatal)
unlink(file.path(R16b, "analysis/keep.R"))                   # fatal MISSING
a16b <- run_move(R16b, BID, "--apply")
expect(a16b$status == 5L,
       paste("a placed tree that does not match the new baseline exits 5 -", a16b$out))
expect(epoch_of(R16b) == 2L, "the baseline was still installed")
expect(!dir.exists(file.path(R16b, "wharf/to_bianca", BID)), "and the bundle was still retired")
expect(grepl("  ~ DIFFER    results/out.txt", a16b$out, fixed = TRUE),
       "the file that differs is named as DIFFER")
expect(grepl("  + UNTRACKED results/fresh.txt", a16b$out, fixed = TRUE),
       "the new file is named as UNTRACKED")
expect(grepl("  - MISSING   analysis/keep.R", a16b$out, fixed = TRUE),
       "the deleted file is named as MISSING")
expect(grepl("PLACED, BUT THE TREE DOES NOT MATCH THE NEW BASELINE (exit 5).",
             a16b$out, fixed = TRUE),
       "and the verdict says the placement happened and this is exit 5")
expect(grepl("This is not a HALT", a16b$out, fixed = TRUE),
       "...and that it is not a HALT, so re-running is not the remedy")
expect(!grepl("HALT:", a16b$out, fixed = TRUE),
       "it is not a HALT, so the HALT banner must not appear")
expect(!grepl("INTERNAL ERROR", a16b$out, fixed = TRUE),
       "...and not an internal error, which would name a bug rather than a verdict")
j16b <- file.path(R16b, "archive/transfer_log", BID, "journal.tsv")
jl16b <- readLines(j16b, warn = FALSE)
expect(sum(startsWith(jl16b, "TREE_VERIFY\tMISMATCH")) == 1L,
       "the journal records the check as TREE_VERIFY MISMATCH, with its counts")
expect(!any(startsWith(jl16b, "ABORTED")),
       "...and not as ABORTED, which would say the run died when it finished")
v16b <- r_run(R16b, "src/sync_check.R", "verify")
expect(v16b$status == 1L,
       paste("R's own verify is fatal on the same tree (exit 1) -", v16b$out))
expect_equal(report_lines(a16b$out), report_lines(v16b$out),
             "bash's verdict block is R's verify verdict on the same tree, line for line")

# Each fatal cause ALONE (review of the relay run, 2026-11-27). T-16b combines a
# DIFFER with a fatal MISSING, so dropping either one's `TV_FATAL=1` still exited
# 5 there. A DIFFER alone is the commonest real case: results edited on Bianca
# and not yet sent home.
R16h <- scen("tree_differ_only")
wr(file.path(R16h, "results/out.txt"), "edited on bianca")
a16h <- run_move(R16h, BID, "--apply")
expect(a16h$status == 5L,
       paste("a DIFFER alone, with nothing missing, exits 5 -", a16h$out))
expect(grepl("DIFFER: 1   MISSING: 0 (0 fatal)", a16h$out, fixed = TRUE),
       "...and it is the only cause: one DIFFER, no MISSING")
expect(!grepl("OK: every tracked file matches the manifest.", a16h$out, fixed = TRUE),
       "...and the check does not also print OK")
v16h <- r_run(R16h, "src/sync_check.R", "verify")
expect(v16h$status == 1L, paste("R's verify is fatal on the same tree -", v16h$out))
expect_equal(report_lines(a16h$out), report_lines(v16h$out),
             "a DIFFER-only verdict is R's, line for line")

R16i <- scen("tree_missing_only")
unlink(file.path(R16i, "analysis/keep.R"))
a16i <- run_move(R16i, BID, "--apply")
expect(a16i$status == 5L,
       paste("a fatal MISSING alone, with nothing differing, exits 5 -", a16i$out))
expect(grepl("DIFFER: 0   MISSING: 1 (1 fatal)", a16i$out, fixed = TRUE),
       "...and it is the only cause: no DIFFER, one fatal MISSING")
v16i <- r_run(R16i, "src/sync_check.R", "verify")
expect(v16i$status == 1L, paste("R's verify is fatal on the same tree -", v16i$out))
expect_equal(report_lines(a16i$out), report_lines(v16i$out),
             "a MISSING-only verdict is R's, line for line")

# An installed manifest the check cannot read must not pass the tree. Read
# through a process substitution, the failed redirect was invisible to set -e:
# empty baseline, every file UNTRACKED, "OK", exit 0 -- a pass without a look.
# The bundle's placer is pointed at a manifest that is not there just before
# the check, after the real one was installed.
R16j <- scen("tree_unreadable_manifest")
mv16j <- file.path(R16j, "wharf/to_bianca", BID, "move.sh")
s16j <- strsplit(rawToChar(rd(mv16j)), "\n", fixed = TRUE)[[1]]
k16j <- grep('^tree_verify "\\$C_EPOCH"$', s16j)
expect(length(k16j) == 1L,
       "fixture: exactly one line runs the tree check on the normal path, to break the manifest before")
if (length(k16j) == 1L) {
  wr(mv16j, lf(append(s16j, 'MANIFEST="$MANIFEST.not-there"', after = k16j - 1L)))
  a16j <- run_move(R16j, BID, "--apply", "--accept-new-placer")
  expect(a16j$status == 5L,
         paste("an unreadable manifest makes the check exit 5, not pass -", a16j$out))
  expect(grepl("could not be read", a16j$out, fixed = TRUE) &&
           grepl("the tree was NOT compared with it", a16j$out, fixed = TRUE),
         "...and it says the manifest could not be read and the tree was not compared")
  expect(!grepl("OK: every tracked file matches the manifest.", a16j$out, fixed = TRUE),
         "...and it does not print OK")
  expect(epoch_of(R16j) == 2L, "the baseline was installed before the check ran")
  j16j <- readLines(file.path(R16j, "archive/transfer_log", BID, "journal.tsv"), warn = FALSE)
  expect(sum(startsWith(j16j, "TREE_VERIFY\tMISMATCH")) == 1L,
         "the journal records the check as MISMATCH")
}

## --- T-16c - the check runs without R, and lists what R lists ----------------
# The check must work in the very state it is placed into: the bundle it places
# routinely replaces the R files, so R may be gone while the check runs. The
# PATH-shadow below makes `Rscript` and `R` record-and-fail, and the positive
# control first proves the shadow is what bash finds.
shadow16c <- file.path(tempdir(), "t16c_shadow")
dir.create(shadow16c, showWarnings = FALSE)
marker16c <- file.path(shadow16c, "called")
for (nm in c("Rscript", "R")) {
  wr(file.path(shadow16c, nm),
     paste0("#!/bin/sh\necho 1 >> '", marker16c, "'\nexit 1\n"))
  Sys.chmod(file.path(shadow16c, nm), "0755")
}
no_r <- function(expr) {
  old16c <- Sys.getenv("PATH")
  Sys.setenv(PATH = paste(shadow16c, old16c, sep = .Platform$path.sep))
  on.exit(Sys.setenv(PATH = old16c), add = TRUE)
  expr
}
rc16c <- no_r(sh_run(BASH, "-c", "Rscript --version"))
expect(file.exists(marker16c),
       "fixture: the shadow Rscript is what bash finds (and it records the call)")
unlink(marker16c)
R16c <- scen("no_r")
a16c <- no_r(run_move(R16c, BID, "--apply"))
expect(a16c$status == 0L,
       paste("move.sh --apply completes with no R anywhere on PATH -", a16c$out))
expect(grepl("OK: every tracked file matches the manifest.", a16c$out, fixed = TRUE),
       "...and its tree check still ran and passed, so the check itself called no R")
expect(!file.exists(marker16c), "move.sh --apply never invoked R")

# What is listed: hidden files and directories are invisible (as in R's
# list.files), a tracked name with a space is listed and hashed, and a
# denylisted extension is reported and fatal -- line for line against R.
R16d <- scen("listing")
wr(file.path(R16d, "analysis/.hidden.R"), "hidden")     # invisible to R's list.files
wr(file.path(R16d, "analysis/.cache/x.R"), "cache")     # ...and so is anything under a hidden dir
wr(file.path(R16d, "analysis/sp ace.R"), "space")       # UNTRACKED, name with a space
wr(file.path(R16d, "results/fit.rds"), "fit")           # DENYLIST (rds is a deny_ext)
a16d <- run_move(R16d, BID, "--apply")
expect(a16d$status == 5L,
       paste("a denylisted file in the tracked tree makes the check exit 5 -", a16d$out))
expect(grepl("  + UNTRACKED analysis/sp ace.R", a16d$out, fixed = TRUE),
       "a tracked name with a space is listed, hashed and reported")
expect(grepl("  ! DENYLIST  results/fit.rds", a16d$out, fixed = TRUE),
       "and the denylisted extension is reported as DENYLIST")
expect(!grepl(".hidden.R", a16d$out, fixed = TRUE),
       "hidden files are not listed (R's list.files skips them)")
expect(!grepl(".cache", a16d$out, fixed = TRUE),
       "...and neither is anything under a hidden directory")
v16d <- r_run(R16d, "src/sync_check.R", "verify")
expect(v16d$status == 1L, paste("R's own verify is fatal on the same tree (the denylist) -",
                                v16d$out))
expect_equal(report_lines(a16d$out), report_lines(v16d$out),
             "bash lists exactly what R lists on the same tree, line for line")

# A consumer host: a tracked subtree it does not push is authored by the other
# host, so a missing row there is INFO, not fatal.
R16e <- scen("consumer")
demote_to_consumer(R16e)
unlink(file.path(R16e, "results/out.txt"))
a16e <- run_move(R16e, BID, "--apply")
expect(a16e$status == 0L,
       paste("a missing file in a subtree the other host authors is not fatal here -",
             a16e$out))
expect(grepl("  - MISSING   results/out.txt  (not this host's to hold, INFO)",
             a16e$out, fixed = TRUE),
       "the missing row is marked INFO, with the reason")
expect(grepl("INFO: subtree(s) the other host authors", a16e$out, fixed = TRUE),
       "and the foreign-subtree INFO line is printed, so the operator knows why")
v16e <- r_run(R16e, "src/sync_check.R", "verify")
expect_equal(report_lines(a16e$out), report_lines(v16e$out),
             "bash's consumer-host verdict is R's, line for line")

# A wholly absent tracked subtree is the legitimate local state (spec sec 12):
# INFO, not fatal.
R16f <- scen("absent")
unlink(file.path(R16f, "results"), recursive = TRUE)
a16f <- run_move(R16f, BID, "--apply")
expect(a16f$status == 0L,
       paste("a wholly absent tracked subtree is not a failure -", a16f$out))
expect(grepl("INFO: tracked subtree(s) wholly absent here (not a failure): results",
             a16f$out, fixed = TRUE),
       "the absent subtree is named as INFO rather than reported as fatal MISSING")
v16f <- r_run(R16f, "src/sync_check.R", "verify")
expect_equal(report_lines(a16f$out), report_lines(v16f$out),
             "bash's absent-subtree verdict is R's, line for line")

# An interrupt DURING the check: the placement is complete, so the messages must
# not say "partial, re-run", and the journal must not say ABORTED -- the check is
# not the placement, and a re-run would change nothing.
R16g <- scen("tree_kill")
mv16g <- file.path(R16g, "wharf/to_bianca", BID, "move.sh")
s16g <- strsplit(rawToChar(rd(mv16g)), "\n", fixed = TRUE)[[1]]
k16g <- grep('TREE CHECK -- ', s16g)
expect(length(k16g) == 1L,
       "fixture: exactly one line prints the tree-check heading, to interrupt after")
if (length(k16g) == 1L) {
  wr(mv16g, lf(append(s16g, "kill -INT $$", after = k16g)))
  i16g <- run_move(R16g, BID, "--apply", "--accept-new-placer")
  expect(killed_by(i16g$status, 2L),
         paste("the interrupt during the check DIES OF the signal, not a move.sh status - got",
               i16g$status))
  expect(grepl("The placement is complete and the new baseline is installed",
               i16g$out, fixed = TRUE),
         "and the message says the placement is COMPLETE, so a re-run is not the remedy")
  expect(!grepl("placement is partial", i16g$out, fixed = TRUE),
         "...and not partial, which is what an ACT-phase interrupt would say")
  expect(epoch_of(R16g) == 2L, "the baseline was installed before the check ran")
  j16g <- readLines(file.path(R16g, "archive/transfer_log", BID, "journal.tsv"), warn = FALSE)
  expect(sum(startsWith(j16g, "TREE_VERIFY\tINTERRUPTED")) == 1L,
         "the journal records the interrupted check with the signal's status")
  expect(!any(startsWith(j16g, "ABORTED")),
         "...and not as ABORTED, which would describe a placement rather than a check")
}

## --- 32 - a container image rides in the bundle (--with-sif) ----------------
# CR and NUL bytes, so a text-mode copy anywhere on the way would change its hash.
SIFB <- as.raw(c(0x53, 0x49, 0x46, 0x0d, 0x0a, 0x00, 0x0d, 0xff, 0x0a))
L32 <- copy_tree(L0, file.path(tempdir(), "mv_local_sif"))
unlink(file.path(L32, "wharf"), recursive = TRUE)
x32 <- r_run(L32, "src/pack_transfer.R", "--with-sif")
expect(x32$status == 1L && grepl("--with-sif: no archive/transfer_log/transfer.sif", x32$out, fixed = TRUE),
       paste("--with-sif with no image in log_dir is refused -", x32$out))

SIF32 <- file.path(L32, "archive/transfer_log/transfer.sif")
wr(SIF32, SIFB)
p32 <- r_run(L32, "src/pack_transfer.R", "--pack", "--with-sif")
expect(p32$status == 0L, paste("--with-sif packs -", p32$out))
expect(grepl("container image", p32$out, fixed = TRUE), "the packer reports the image it carries")
expect(grepl(paste0("apptainer exec -B /proj <its wharf>/to_bianca/", BID, "/transfer.sif bash <its wharf>/to_bianca/", BID, "/move.sh"),
             p32$out, fixed = TRUE),
       "...and tells the receiver to place it with the image it carries, so a first run needs no image there yet")
B32 <- file.path(L32, "wharf/to_bianca", BID)
expect(identical(rd(file.path(B32, "transfer.sif")), SIFB),
       "the image travels as transfer.sif, byte for byte, in the same bundle")
expect(paste0("sif_hash\t", U$content_hash(SIF32, "binary")) %in%
         readLines(file.path(B32, "BUNDLE_META.tsv"), warn = FALSE),
       "BUNDLE_META records the image's hash")

sif_scen <- function(nm) {
  root <- copy_tree(B0, file.path(tempdir(), paste0("mv_", nm)))
  dir.create(file.path(root, "wharf/to_bianca"), recursive = TRUE, showWarnings = FALSE)
  copy_tree(B32, file.path(root, "wharf/to_bianca", BID))
  root
}

need_of <- function(out) as.numeric(sub(".*space: need ([0-9]+) bytes.*", "\\1",
                                        grep("space: need", strsplit(out, "\n", fixed = TRUE)[[1]], value = TRUE)))

R32 <- sif_scen("sif_ok")
d32 <- run_move(R32, BID)
expect(d32$status == 0L, paste("the dry run accepts a bundle with a verified image -", d32$out))
expect(grepl("container    : transfer.sif, hash checked", d32$out, fixed = TRUE),
       "the dry run reports the image as checked")
n32 <- run_move(scen("sif_none"), BID)
expect(n32$status == 0L && identical(need_of(d32$out) - need_of(n32$out), length(SIFB) + 0),
       paste("the space check counts the image's bytes -", need_of(d32$out), need_of(n32$out)))
SIF_AT <- file.path(R32, "archive/transfer_log/transfer.sif")
wr(SIF_AT, "an older image")
a32 <- run_move(R32, BID, "--apply")
expect(a32$status == 0L, paste("the placement succeeds with an image aboard -", a32$out))
expect(identical(rd(SIF_AT), SIFB),
       "the image is installed at log_dir/transfer.sif, replacing the older one, byte for byte")
expect(file.exists(file.path(R32, "archive/transfer_log", BID, "journal.tsv")) &&
         !file.exists(file.path(R32, "archive/transfer_log", BID, "transfer.sif")),
       "...and is not kept a second time beside the bundle's journal")
expect(!dir.exists(file.path(R32, "wharf/to_bianca", BID)), "the bundle is retired from the wharf")
expect(epoch_of(R32) == 2L, "the baseline advanced")
m32 <- readLines(file.path(R32, "doc/FILE_MANIFEST.tsv"), warn = FALSE)
expect(any(grepl("analysis/a.R", m32, fixed = TRUE)) && !any(grepl("transfer.sif", m32, fixed = TRUE)),
       "the image never enters the baseline")

# A kill after the baseline install, before retire_bundle, converges on re-run
# with the image installed (the scenario-19 window, with an image aboard).
R32k <- sif_scen("sif_kill")
mv32k <- file.path(R32k, "wharf/to_bianca", BID, "move.sh")
s32k <- strsplit(rawToChar(rd(mv32k)), "\n", fixed = TRUE)[[1]]
k32 <- grep('^journal "BASELINE_INSTALLED"', s32k)
expect(length(k32) == 1L, "fixture: found the BASELINE_INSTALLED journal line to cut after")
wr(mv32k, lf(append(s32k, "kill -9 $$", after = k32[1])))
i32k <- run_move(R32k, BID, "--apply", "--accept-new-placer")
expect(killed_by(i32k$status, 9L) && epoch_of(R32k) == 2L,
       paste("fixture: the run died of the kill, after the baseline install -", i32k$status))
file.copy(file.path(PROJ, "src", "move.sh"), mv32k, overwrite = TRUE)
r32k <- run_move(R32k, BID, "--apply")
expect(r32k$status == 0L && identical(rd(file.path(R32k, "archive/transfer_log/transfer.sif")), SIFB),
       paste("the re-run converges and installs the image -", r32k$out))

# An interrupt between staging the image and installing it leaves no staged copy.
R32i <- sif_scen("sif_int")
mv32i <- file.path(R32i, "wharf/to_bianca", BID, "move.sh")
s32i <- strsplit(rawToChar(rd(mv32i)), "\n", fixed = TRUE)[[1]]
k32i <- grep('cp -- "$INBOUND/$SIF" "$tmp"', s32i, fixed = TRUE)
expect(length(k32i) == 1L && endsWith(s32i[k32i[1]], "||"),
       "fixture: found the line that stages the image, continued onto the next")
# After the continuation line: between the two, the kill would become the || branch.
wr(mv32i, lf(append(s32i, "kill -INT $$", after = k32i[1] + 1L)))
i32i <- run_move(R32i, BID, "--apply", "--accept-new-placer")
tmp32 <- list.files(file.path(R32i, "archive/transfer_log"), all.files = TRUE)
expect(killed_by(i32i$status, 2L) && grepl("INTERRUPTED by SIGINT", i32i$out, fixed = TRUE),
       paste("fixture: the run died of the interrupt -", i32i$status, i32i$out))
expect(BID %in% tmp32 && !any(startsWith(tmp32, ".sync_tmp.")),
       paste("the interrupted install leaves no staged image behind -", paste(tmp32, collapse = " ")))

R32t <- sif_scen("sif_tampered")
st <- file.path(R32t, "wharf/to_bianca", BID, "transfer.sif")
wr(st, c(SIFB, as.raw(0x00)))
t32 <- run_move(R32t, BID, "--apply")
expect(t32$status == 1L && grepl("transfer.sif does not match BUNDLE_META", t32$out, fixed = TRUE),
       paste("an image that does not match its hash halts the placement -", t32$out))
expect(identical(rd(file.path(R32t, "analysis/a.R")), charToRaw("old body")) && epoch_of(R32t) == 1L,
       "...before anything is placed")

R32m <- sif_scen("sif_missing")
unlink(file.path(R32m, "wharf/to_bianca", BID, "transfer.sif"))
g32 <- run_move(R32m, BID)
expect(g32$status == 1L && grepl("records a transfer.sif but the bundle has none", g32$out, fixed = TRUE),
       paste("a META row without its image halts -", g32$out))

R32s <- scen("sif_unvouched")
wr(file.path(R32s, "wharf/to_bianca", BID, "transfer.sif"), SIFB)
u32 <- run_move(R32s, BID)
expect(u32$status == 1L && grepl("stray file(s) in the bundle", u32$out, fixed = TRUE),
       paste("an image BUNDLE_META does not vouch for is a stray -", u32$out))

# --- NOT COVERED, deliberately ------------------------------------------------
# The A-recheck (re-stat + re-hash each destination immediately before acting on
# it) has no test, and a mutation removing it passes the whole suite. Reaching it
# needs a write to the tracked tree in the window between phase A and phase B of
# the SAME process, and the only ways to arrange that are a real race -- untestable
# -- or a test-only seam in the placer, which would mean shipping a hook into the
# tracked tree for the benefit of a test. Its absence is not silent corruption: the
# atomic primitive still verifies the temp copy and re-hashes after the rename, so
# what is lost is the DETECTION of a concurrent edit, which would then be clobbered
# without comment. Recorded here so the assertion count is not read as branch
# coverage.

}  # end: bash available
