# =============================================================================
# src/tests/test_overrides.R — reviewed manual overrides (src/overrides.R).
#
# An override mechanism is the most dangerous thing in a default-deny design,
# because it is the one component whose JOB is to let something through. The
# failures that matter are all in the direction of it being too generous:
#
#   * a row releasing more than the finding it was written for
#   * a row surviving the file being regenerated, so a decision made about one set
#     of bytes silently covers another
#   * a malformed row being ignored quietly, so nobody learns the decision they
#     recorded is not in force
#   * the denylist becoming overridable, which would turn "no data leaves" into
#     "no data leaves unless someone typed a row"
# =============================================================================

PROJ <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
O <- new.env(parent = globalenv())
sys.source(file.path(PROJ, "src", "hash_util.R"), envir = O)
sys.source(file.path(PROJ, "src", "overrides.R"), envir = O)

H1 <- fake_hash("a"); H2 <- fake_hash("b")
ovf <- file.path(tempdir(), "ov_test.tsv")
mk <- function(rows) {
  writeBin(charToRaw(paste0(paste(c(paste(O$OVERRIDE_COLS, collapse = "\t"), rows),
                                  collapse = "\n"), "\n")), ovf)
  ovf
}
row <- function(path = "results/x.txt", hash = H1, rule = "content:M2:small_count",
                by = "Someone", on = "2026-09-01", why = "reviewed and accepted")
  paste(path, hash, rule, by, on, why, sep = "\t")

## --- a well-formed row does exactly what it says -----------------------------
ov <- O$read_overrides(mk(row()))
expect_equal(nrow(ov), 1L, "a well-formed row loads")
o <- O$override_for("results/x.txt", H1, "content:M2:small_count", ov = ov)
expect(isTRUE(o$applies), "and applies to the exact (path, hash, rule) it names")
expect(grepl("reviewed and accepted", o$why), "carrying its rationale into the report")

## --- ...and nothing else -----------------------------------------------------
expect(is.null(O$override_for("results/other.txt", H1, "content:M2:small_count", ov = ov)),
       "it does not cover a different FILE")
expect(is.null(O$override_for("results/x.txt", H1, "content:M1:site_code", ov = ov)),
       "nor a different RULE on the same file -- a new finding is a new decision")

## --- the hash pin is the whole point -----------------------------------------
o2 <- O$override_for("results/x.txt", H2, "content:M2:small_count", ov = ov)
expect(!isTRUE(o2$applies), "a regenerated file loses its override")
expect(isTRUE(o2$stale), "and is reported STALE, not silently unreviewed")
expect(grepl("different bytes", o2$why),
       "because 'the file changed since review' and 'nobody looked' need different responses")

# ...and it must SHOW the two hashes it is distinguishing. This message is the
# scenario's centrepiece demonstration of why an override is pinned, so a reader
# has to be able to see that the bytes really differ. It used to truncate the
# TAGGED hash to 8 characters -- "sha256:" plus one hex digit -- so it claimed
# "the decision was about different bytes" while displaying two IDENTICAL strings
# one time in sixteen. hash_hex() exists for exactly this and refuses an untagged
# or foreign-algorithm value rather than truncating it into something plausible.
expect(!grepl("sha256:", o2$why, fixed = TRUE),
       "the stale message shows bare hex, not a truncated 'sha256:' tag")
expect(grepl(substr(O$hash_hex(H1), 1L, 8L), o2$why, fixed = TRUE),
       "it shows 8 real hex digits of the hash that WAS reviewed")
expect(grepl(substr(O$hash_hex(H2), 1L, 8L), o2$why, fixed = TRUE),
       "and 8 of the hash the file has NOW -- the two the reader is asked to compare")

## --- malformed rows are dropped LOUDLY ---------------------------------------
warned <- NULL
quiet_warn <- function(...) warned <<- paste0(...)
bad <- O$read_overrides(mk(c(
  row(path = "results/ok.txt"),
  row(path = "results/norat.txt", why = ""),            # no rationale
  row(path = "results/badhash.txt", hash = "nothex"),   # not an md5
  row(path = "results/nodate.txt", on = "sept 1"),      # not ISO
  row(path = "results/nowho.txt", by = ""))),           # no reviewer
  warn = quiet_warn)
expect_equal(nrow(bad), 1L, "four unusable rows are dropped, one good row survives")
expect(!is.null(warned) && grepl("IGNORED", warned),
       "and the operator is TOLD -- a recorded decision that is not in force is worse than none")
expect_equal(bad$path, "results/ok.txt", "the surviving row is the well-formed one")

## --- a rationale is not optional ---------------------------------------------
# Stated separately because it is the one field with no machine consequence: the
# code would work fine without it, and that is exactly why it needs a test.
none <- O$read_overrides(mk(row(why = "   ")), warn = function(...) invisible(NULL))
expect_equal(nrow(none), 0L, "whitespace is not a rationale")

## --- two decisions for one finding is a contradiction, not a merge -----------
expect_error(O$read_overrides(mk(c(row(why = "yes"), row(why = "actually no")))),
             "duplicate (path, rule) rows are refused")

## --- absent and empty files are the normal state -----------------------------
expect_equal(nrow(O$read_overrides(file.path(tempdir(), "does_not_exist.tsv"))), 0L,
             "no override file means no overrides, not an error")
writeBin(raw(0), ovf)
expect_equal(nrow(O$read_overrides(ovf)), 0L, "an empty file means the same")

## --- comments and a wrong schema ---------------------------------------------
writeBin(charToRaw(paste0("# a comment\n", paste(O$OVERRIDE_COLS, collapse = "\t"),
                          "\n", row(), "\n")), ovf)
expect_equal(nrow(O$read_overrides(ovf)), 1L, "leading comments are skipped")
writeBin(charToRaw("path\thash\n results/x.txt\tabc\n"), ovf)
# The MESSAGE, not merely that something threw. T-33, 2026-09-10: deleting the
# schema check from read_overrides() left this file at 34 passed, 0 failed,
# because the truncated frame errors again downstream with "undefined columns
# selected" and expect_error accepts any error. The consequence was measured, not
# assumed: with the check gone, a SUPERSET schema is half-read and its rows are
# applied -- override_for() returned applies = TRUE for a file whose header the
# tool does not recognise. That is the release mechanism honouring a schema it
# never agreed to.
expect(grepl("unrecognised schema",
             tryCatch(O$read_overrides(ovf), error = conditionMessage), fixed = TRUE),
       "a wrong schema is refused BY THE SCHEMA CHECK, not by whatever fails next")
# The superset case, which is the one an editor actually produces: extra columns,
# every required one present. A check that only compared lengths would pass it.
writeBin(charToRaw(paste0(paste(c(O$OVERRIDE_COLS, "note"), collapse = "\t"), "\n",
                          row(), "\textra\n")), ovf)
expect(grepl("unrecognised schema",
             tryCatch(O$read_overrides(ovf), error = conditionMessage), fixed = TRUE),
       "...and a SUPERSET of the schema is refused too -- it is the shape a hand-edited file takes, and half-reading it applies rows from a header the tool never agreed to")

## --- stale-row detection -----------------------------------------------------
# Dead rows are how an override file rots into a list nobody trusts.
ov3 <- O$read_overrides(mk(c(row(path = "results/used.txt"), row(path = "results/dead.txt"))))
st <- O$stale_overrides("results/used.txt content:M2:small_count", ov = ov3)
expect_equal(st$path, "results/dead.txt", "a row matching no finding this run is reported stale")

## --- a suggested row: the mechanical half done, the judgement half refused ---
# The failure this guards is not a wrong hash -- it is an operator who cannot see
# how to act on a finding, edits the detector instead, and silently widens the
# gate for every future file. The suggestion exists so the recorded, pinned,
# one-file exception is the path of least resistance.
sgt <- file.path(tempdir(), "sugg_target.txt")
writeBin(charToRaw("some results\n"), sgt)
sr <- O$suggest_override_row(sgt, "content:M2:small_count")
sf <- strsplit(sr, "\t", fixed = TRUE)[[1]]
expect_equal(length(sf), length(O$OVERRIDE_COLS), "a suggested row has one field per column")
expect_equal(sf[1], sgt, "naming the exact path, because a glob would be a hole")
expect_equal(sf[2], O$content_hash(sgt),
             "with the file's REAL hash already pinned -- nobody should hand-compute one")
expect_equal(sf[3], "content:M2:small_count", "and the exact rule the gate asked about")
expect(grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", sf[5]),
       "today's date is a fact, not a judgement, so it is filled in")

msg <- ""
expect_equal(nrow(O$read_overrides(mk(sr), warn = function(...) msg <<- paste0(...))), 0L,
             "pasted UNEDITED, a suggested row grants nothing -- it fails closed")
expect(grepl("placeholder", msg),
       paste("and says so loudly, so nobody believes a decision is in force that is not -", msg))

sedit <- paste(sf[1], sf[2], sf[3], "Carl", "2026-09-02",
               "assay code, not a subject id", sep = "\t")
sok <- O$read_overrides(mk(sedit),
                        warn = function(...) expect(FALSE, paste0("edited row: ", ...)))
expect_equal(nrow(sok), 1L, "with the two <<...>> fields replaced by a human, it loads")
expect(isTRUE(O$override_for(sgt, O$content_hash(sgt), "content:M2:small_count", ov = sok)$applies),
       "and clears exactly the finding it was suggested for -- the round trip closes")

writeBin(charToRaw("some results, regenerated\n"), sgt)
expect(isTRUE(O$override_for(sgt, O$content_hash(sgt), "content:M2:small_count", ov = sok)$stale),
       "regenerate the file and the row goes STALE: the pin survives the convenience")

## --- one row per rule, not one per file --------------------------------------
blk <- strsplit(O$suggest_override_block(c("results/a.png", "results/a.png"),
                                         c("M1:subject_id", "M2:small_count"),
                                         c(H1, H1)), "\n", fixed = TRUE)[[1]]
expect_equal(length(grep("^results/a\\.png\t", blk)), 2L,
             "two findings on one file get two rows -- an override covers one rule, not a file")
expect_equal(length(grep("^results/a\\.png\t.*<<", blk)), 2L,
             "and every emitted ROW carries the placeholders that make it inert")

## --- the real project file loads and is fully in force -----------------------
real <- O$read_overrides(file.path(PROJ, "doc", "sensitivity_overrides.tsv"),
                         warn = function(...) expect(FALSE, paste0("live override file: ", ...)))
# NOT "has rows". An empty override file is the right state for a project that has
# not had to overrule a gate, and the template ships that way. What must hold is
# that it parses without a single complaint -- read_overrides() warns loudly about
# any row it drops, and a dropped row means someone believes a decision is in
# force that is not.
# NEG-OK / knowingly inert. T-33, 2026-09-10: this assertion cannot fail, and
# saying so is better than the appearance of coverage. The template ships this
# file with ONE non-comment line (its header) and `.githooks/pre-commit` refuses
# any commit that adds a second, so `read_overrides()` returns `empty_overrides()`
# at overrides.R:76 -- BEFORE the header is read -- and `empty_overrides()` builds
# its names from OVERRIDE_COLS. The assertion therefore compares the constructor
# with itself. Proved by replacing the live file's header with nonsense: 34
# passed, 0 failed. The `warn` tripwire above is inert for the same reason: no
# row is ever read, so none can be dropped.
#
# It stays, with its message corrected, because it will start meaning something
# the moment a downstream project fills the file in -- which is the state this
# template exists to be forked into.
expect(is.data.frame(real) && identical(names(real), O$OVERRIDE_COLS),
       "read_overrides() returns the expected schema for the shipped (empty) file -- which is the CONSTRUCTOR's shape, since an empty file never reaches the header")
# GUARD-OK: correct by design, and stated four lines up -- the template SHIPS this
# file empty, so "has rows" is the wrong precondition. What is asserted
# unconditionally is that it parses to the expected schema.
if (nrow(real)) {
  expect(all(nzchar(real$rationale)), "and every live row carries a rationale")
  expect(all(is_hash(real$hash)), "and a pinned hash")
}
