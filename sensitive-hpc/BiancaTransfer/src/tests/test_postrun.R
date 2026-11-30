# =============================================================================
# src/tests/test_postrun.R — the review-back leg (spec §10, §13): postrun.R on
# Bianca, stage_review.R on local.
#
# This is the ONLY leg on which a disclosure is possible, so the tests are
# weighted differently again. On the inbound leg the expensive failure was
# destroying work; here it is a file leaving the secure environment that should
# not have. The three that matter:
#
#   * something in results/ travels because no rule forbade it, rather than
#     because a rule admitted it — default-deny failing open
#   * a file is correctly withheld, and its NAME travels anyway, in the listing
#     that explains why it was withheld (I5: a path leaks even when the file does
#     not, and the explanation is the obvious place for it to happen)
#   * the local end quietly writes Bianca content into the tracked tree
#
# The gate-ordering tests are deliberately built on files the allowlist WOULD
# admit — a .png that fails the name gate — because a gate that only fires on
# files nothing else wanted is untested.
# =============================================================================

PROJ    <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
RSCRIPT <- file.path(R.home("bin"),
                     if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
# The tool files a fake host gets. `preflight.R` was missing here for as long as
# preflight.R has existed -- found 2026-09-09 by the vacuity sweep, and the reason
# TOOL_FILES in name_gate.R now carries a test that compares it against the real
# directory listing. A fake host that is missing one of the tool's files cannot
# exercise the D24 narrowing on it.
TOOLS   <- c("config.R", "config.sh", "hash_util.R", "manifest_io.R", "sync_check.R",
             "name_gate.R", "bundle_util.R", "overrides.R", "pack_transfer.R",
             "postrun.R", "preflight.R", "stage_review.R", "move.sh")

U <- new.env(parent = globalenv())
sys.source(file.path(PROJ, "src", "hash_util.R"),   envir = U)
sys.source(file.path(PROJ, "src", "manifest_io.R"), envir = U)

run_in <- function(root, ...) {
  owd <- getwd(); on.exit(setwd(owd)); setwd(root)
  out <- suppressWarnings(system2(RSCRIPT, shQuote(c(...)), stdout = TRUE, stderr = TRUE))
  st  <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}
wr <- function(p, v) {
  dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
  writeBin(if (is.raw(v)) v else charToRaw(v), p)
}
rd <- function(p) if (file.exists(p)) readBin(p, "raw", file.info(p)$size) else NULL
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
# Every byte of every file in a directory, as a RAW vector. Used to assert that a
# name does NOT appear anywhere in a bundle -- checking only the file we expect it
# in would pass while the name sat in REVIEW.md or BUNDLE_META.
#
# RAW, and searched with grepRaw(), because the string version this used to be was
# a SILENT HOLE. Any byte above 0x7F in the bundle made the concatenation invalid
# in the session's locale, and grepl() then returned FALSE for every needle with
# nothing but a warning -- so each "this name appears NOWHERE" assertion below
# passed without ever comparing anything. That is the one way these particular
# assertions must not fail, since a vacuous pass here reads exactly like a gate
# working. Found 2026-09-08, when a new fixture PNG beginning 0x89 made a new
# assertion vacuous; the older ones had survived only because their fake binaries
# happened to use bytes 1-3, which are locale-valid. test_iris_scenario.R:64
# already used the raw idiom and credits the idea to this function -- so this is
# the back-port that never happened.
# The member list is now a FUNCTION of its own, so a test can assert what the
# reader covered rather than only how many bytes it returned. T-33, 2026-09-10,
# from the cross-model review: a `length(bytes) > 500L` floor proves the haystack
# is NON-EMPTY and says nothing about SCOPE. Measured both ways -- truncating
# all_bytes() to the first file IS caught, because one file is far under the
# floor; skipping exactly one member is NOT, because the remainder stays over it,
# and every "this name appears NOWHERE in the bundle" assertion then passes over
# a bundle it did not fully read. n_read() is what closes that.
all_members <- function(path) {
  fs <- if (dir.exists(path))
    list.files(path, recursive = TRUE, all.files = TRUE, no.. = TRUE, full.names = TRUE)
  else path
  fs[file.exists(fs) & !dir.exists(fs)]
}
# The returned bytes CARRY the member list that produced them, as an attribute.
# The first attempt at this asserted `length(all_members(dir)) == n_on_disk(dir)`
# -- which compares a sibling function with the disk and says nothing about what
# all_bytes() actually concatenated. Dropping a member INSIDE all_bytes() left it
# green: a control observing a different object from the one the claim is about,
# which is the wrong-oracle class in its purest form, committed while fixing
# scope. The attribute ties the assertion to the value under test.
all_bytes <- function(path) {
  fs <- all_members(path)
  if (!length(fs)) return(structure(raw(0), members = character(0)))
  structure(unlist(lapply(fs, function(f)
              c(readBin(f, "raw", file.info(f)$size), charToRaw("\n")))),
            members = fs)
}
# How many files a bundle holds on disk, counted independently of the reader --
# so "the reader covered every member" is an assertion and not an assumption.
n_on_disk <- function(dir)
  length(list.files(dir, recursive = TRUE, all.files = TRUE, no.. = TRUE))
has_str <- function(bytes, s) length(grepRaw(s, bytes, fixed = TRUE)) > 0L
# The same bytes as text, for asserting on ONE control file that is known to be
# text -- REVIEW.md, WITHHELD.tsv. Do not point this at a directory that can hold
# a figure: rawToChar() refuses a NUL, and the pair above exists for that case.
all_text <- function(path) rawToChar(all_bytes(path))

SEED <- list("analysis/a.R" = "code", "src/tool.R" = "tool", "doc/r.md" = "docs",
             "results/summary_old.txt" = "old summary")

## --- the outbound gate, on a tree that has moved ahead -----------------------
B <- new_host("pr_bianca", SEED)
w <- run_in(B, "src/sync_check.R", "write")
expect(w$status == 0L, paste("fixture: Bianca writes a baseline -", w$out))

# Everything below is produced AFTER the baseline, i.e. genuinely "ahead".
wr(file.path(B, "results/summary_new.txt"),  "new summary")            # allowlisted
# allowlisted, by extension. A REAL PNG signature, not c(1, 2, 3): since T-37 a
# file of any extension whose bytes sniff as text is read, and three control
# bytes are valid UTF-8 with no NUL -- a stub that stood for "binary" stopped
# being one. A PNG's first 12 bytes carry 0x89 and NULs, so this one still is.
wr(file.path(B, "results/figure_ok.png"),
   as.raw(c(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d)))
wr(file.path(B, "results/export/SYN_x.tsv"), "syn\tdata")      # allowlisted
wr(file.path(B, "results/notes_freetext.txt"), "clinical notes")      # NOT allowlisted
wr(file.path(B, "results/fit.rds"), as.raw(c(9, 9)))                  # denylisted
wr(file.path(B, "results/PCA_outlier_SUBJ0423.png"), as.raw(c(4, 5)))   # .png BUT fails M1
wr(file.path(B, "results/within_grp_V2_n3_lm.png"), as.raw(c(6, 7)))   # .png BUT fails M2
wr(file.path(B, "analysis/hotfix.R"), "edited on bianca")             # code, not results

p <- run_in(B, "src/postrun.R", "--pack")
expect(p$status == 0L, paste("postrun packs on the sensitive-tree host -", p$out))
BID <- list.dirs(file.path(B, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(BID) == 1L, "exactly one review bundle is produced")

if (length(BID) == 1L) {
  bdir <- file.path(B, "wharf/from_bianca", BID)
  idx  <- read.table(file.path(bdir, "CONTENTS.tsv"), sep = "\t", header = TRUE,
                     quote = "", comment.char = "", colClasses = "character")

  expect(setequal(idx$src_path,
                  c("results/summary_new.txt", "results/figure_ok.png",
                    "results/export/SYN_x.tsv", "analysis/hotfix.R")),
         paste("only allowlisted results/ and code travel; got",
               paste(sort(idx$src_path), collapse = ", ")))

  ## default-deny: absence of a rule withholds, it does not admit
  expect(!("results/notes_freetext.txt" %in% idx$src_path),
         "a results/ file no rule admits is WITHHELD (default-deny, not default-allow)")
  expect(!("results/fit.rds" %in% idx$src_path), "a denylisted artefact never travels")

  ## gate ORDER: the name gate beats the allowlist, on files the allowlist wanted
  expect(!("results/PCA_outlier_SUBJ0423.png" %in% idx$src_path),
         "a .png the allowlist admits is still withheld when its name fails M1")
  expect(!("results/within_grp_V2_n3_lm.png" %in% idx$src_path),
         "...and when its name carries a sub-threshold count (M2)")

  ## I5: a withheld name must not travel in the explanation of why it was withheld
  bytes <- all_bytes(bdir)
  # Vacuity guard, first: an empty or unread bundle satisfies every negative below,
  # and so did an unsearchable one until 2026-09-08 (see all_bytes above).
  expect(length(bytes) > 500L,
         paste("the bundle was actually read (", length(bytes), "bytes across its files)"))
  expect_equal(length(attr(bytes, "members")), n_on_disk(bdir),
               paste("...and every member of it, not merely enough bytes to clear the floor --",
               "skipping ONE member keeps the byte count over 500 and leaves every",
               "\"appears NOWHERE in the bundle\" assertion below passing"))
  expect(!has_str(bytes, "SUBJ0423"),
         "the M1-failing NAME appears nowhere in the bundle -- not in WITHHELD.tsv, REVIEW.md or META")
  expect(!has_str(bytes, "n3_lm"),
         "nor does the M2-failing name")
  expect(has_str(bytes, "notes_freetext"),
         "but a file withheld for its CONTENT is named, because that name is safe and the reviewer needs it")

  ## --- every withheld file arrives with the row that would clear it ---------
  # From the first real Bianca transfer: the report said what was held and why,
  # and stopped there. The two things it did NOT say were the pinned hash and the
  # exact rule key -- the two fields an operator cannot guess.
  sug <- grep("<<your name>>", unlist(strsplit(p$out, "\n", fixed = TRUE)),
              value = TRUE, fixed = TRUE)
  expect(length(sug) > 0L, "a run that withholds prints paste-ready override rows")
  expect(any(grepl("^results/notes_freetext\\.txt\tsha256:[0-9a-f]{64}\tallowlist\t", sug)),
         paste("the row offered for a default-deny hold names rule 'allowlist' -- the key",
               "override_for() matches -- and NOT the report's human label 'default-deny',",
               "which would match nothing and look like the gate ignoring a valid row"))
  expect(!any(grepl("fit.rds", sug, fixed = TRUE)),
         paste("the denylisted .rds is offered no row at all: file TYPE is not overridable,",
               "and printing one would teach the opposite"))
  expect(any(grepl("PCA_outlier_SUBJ0423.png", sug, fixed = TRUE)),
         paste("an unnameable file gets a row too -- on the Bianca console, the one place",
               "its name is allowed to appear"))
  # The I5 assertions on all_bytes(bdir) above now also cover this feature: they
  # fail if any suggested name reaches the bundle. Stated here so the coupling is
  # not accidental.

  meta <- read.table(file.path(bdir, "BUNDLE_META.tsv"), sep = "\t", header = TRUE,
                     quote = "", comment.char = "", colClasses = "character")
  mv <- function(k) meta$value[meta$key == k]
  expect_equal(mv("n_withheld_unnameable"), "2",
               "the unnameable files are COUNTED, so the bundle cannot under-report what it held back")
  expect_equal(mv("direction"), "from_bianca", "the bundle records its direction")

  # T-04 GUARD (D29). The bundle selects rows by verdict EQUALITY in three places
  # -- CONTENTS.tsv, WITHHELD.tsv, the unnameable count -- and nothing reconciled
  # their sum against what was ahead. A verdict none of them consumes would put a
  # file in no list at all. Written alongside T-04's hold; it passed before it, by
  # design, so it cannot be watched failing first.
  wtab <- read.table(file.path(bdir, "WITHHELD.tsv"), sep = "\t", header = TRUE,
                     quote = "", comment.char = "", colClasses = "character")
  .ah <- regmatches(p$out, regexpr("AHEAD OF BASELINE \\([0-9]+ file", p$out))
  expect(length(.ah) == 1L, "PRECONDITION: the console states how many files were ahead")
  expect_equal(nrow(idx) + nrow(wtab) + as.integer(mv("n_withheld_unnameable")),
               as.integer(gsub("[^0-9]", "", .ah)),
               "T-04 GUARD: every file ahead lands in exactly one of CONTENTS, WITHHELD or the unnameable count")
  expect_equal(anyDuplicated(c(idx$src_path, wtab$path)), 0L,
               "T-04 GUARD: ...and in only one of them")

  ## the figure caveat is surfaced where a human will see it
  expect(grepl("not by review", all_text(file.path(bdir, "REVIEW.md"))),
         "REVIEW.md flags files admitted by extension alone")
  expect(grepl("figure_ok.png", all_text(file.path(bdir, "REVIEW.md")), fixed = TRUE),
         "and names the figure in question")

  ## the baseline is not advanced by packing (I11)
  expect(U$read_manifest_header(file.path(B, "doc/FILE_MANIFEST.tsv"))$epoch == 1L,
         "postrun does not advance the baseline -- nothing is agreed until local has it")

  ## --- the local end ---------------------------------------------------------
  L <- new_host("pr_local", SEED)
  demote_to_consumer(L)                                          # local is not the author
  file.copy(file.path(B, "doc/FILE_MANIFEST.tsv"), file.path(L, "doc/FILE_MANIFEST.tsv"))
  dir.create(file.path(L, "wharf/from_bianca"), recursive = TRUE, showWarnings = FALSE)
  file.copy(bdir, file.path(L, "wharf/from_bianca"), recursive = TRUE)

  d <- run_in(L, "src/stage_review.R")
  expect(d$status == 0L, paste("stage_review dry run verifies the bundle -", d$out))
  expect(!dir.exists(file.path(L, "archive/review_incoming")), "and stages nothing")
  expect(!file.exists(file.path(L, "results/summary_new.txt")),
         "and places nothing -- the dry run is the review surface and it writes nowhere")

  ## --- --apply: stage AND place (D21) ----------------------------------------
  # This REVERSES the leg's original design, in which staging never touched the
  # tracked tree and reintegration was a hand `cp`. Two things were wrong with it.
  # The bump carried no information -- the dry run above already names every
  # difference, so by the time the operator typed `cp` every decision had been
  # made. And the workaround it produced in practice, `cp -r .../files/* .`, has no
  # drift detection, no backup and no journal, so the manual step did not prevent
  # automation, it guaranteed the unsafe kind. See doc/DECISIONS.md D21.
  s <- run_in(L, "src/stage_review.R", "--apply")
  expect(s$status == 0L, paste("stage_review --apply lands the bundle -", s$out))
  # The whole from_bianca/ is retired, not just the bundle inside it (6a) -- the
  # mirror of what move.sh does to to_bianca/ on the inbound leg. Removed only
  # when EMPTY: base R has no rmdir, and unlink(recursive = TRUE) would happily
  # take a second, unplaced bundle with it, so emptiness is checked first and that
  # check is the safety rather than the call.
  expect(!dir.exists(file.path(L, "wharf/from_bianca")),
         "and from_bianca/ goes with it, mirroring move.sh on the inbound leg")
  st <- file.path(L, "archive/review_incoming", BID, "files")
  expect(identical(rd(file.path(st, "results/summary_new.txt")), charToRaw("new summary")),
         "the archive copy is still made, in the original directory shape, so the bundle stays auditable")
  expect(file.exists(file.path(L, "archive/review_incoming", BID, "REVIEW.md")),
         "and REVIEW.md is kept alongside it")

  ## ...and now the tracked tree IS written, which is the whole change
  expect(identical(rd(file.path(L, "results/summary_new.txt")), charToRaw("new summary")),
         "a bundle file absent from the tracked tree is placed: NEW")
  expect(identical(rd(file.path(L, "analysis/hotfix.R")), charToRaw("edited on bianca")),
         "including a code file, which is the one local most wants back")
  expect(identical(rd(file.path(L, "results/export/SYN_x.tsv")), charToRaw("syn\tdata")),
         "and a nested path is recreated rather than flattened")
  expect(identical(rd(file.path(L, "analysis/a.R")), charToRaw("code")),
         "a tracked file the bundle does not carry is untouched")
  expect(!file.exists(file.path(L, "results/notes_freetext.txt")),
         "and a WITHHELD file is not placed, because it was never in the bundle to place")
  expect(!dir.exists(file.path(L, "wharf/from_bianca", BID)),
         "the wharf is cleared, so an applied bundle cannot look unprocessed")

  ## --apply is the only spelling; --stage was the old one and is worth a hint
  sold <- run_in(L, "src/stage_review.R", "--stage")
  expect(sold$status == 1L, "--stage no longer exists")
  expect(grepl("--apply", sold$out, fixed = TRUE),
         "and the refusal names its replacement rather than saying 'unknown argument'")

  ## --- direction: each tool reads its own wharf key (T-02, acceptance 5) -----
  # postrun packs from Bianca into wharf_bianca; stage_review reads the bundle
  # from wharf_local. The shared fixtures are cloned, never mutated: B and L
  # still back every scenario above and below.
  clone_host <- function(nm, from) {
    to <- file.path(tempdir(), nm)
    unlink(to, recursive = TRUE, force = TRUE)
    dir.create(to, recursive = TRUE, showWarnings = FALSE)
    file.copy(list.files(from, full.names = TRUE, all.files = TRUE, no.. = TRUE),
              to, recursive = TRUE)
    normalizePath(to, winslash = "/", mustWork = TRUE)
  }
  DIRCONF <- "wharf_local  = wl_x\nwharf_bianca = wb_x\n"
  BC <- clone_host("pr_dir_bianca", B)
  wr(file.path(BC, "sync.conf"), DIRCONF)
  dp <- run_in(BC, "src/postrun.R", "--pack")
  expect(dp$status == 0L, paste("postrun packs on the clone -", dp$out))
  expect(identical(list.dirs(file.path(BC, "wb_x/from_bianca"), recursive = FALSE,
                           full.names = FALSE), BID),
         "one bundle under wharf_bianca, with the same content-derived id as B's pack")
  expect(!dir.exists(file.path(BC, "wl_x")),
         "postrun writes to wharf_bianca only, not wharf_local")
  LC <- clone_host("pr_dir_local", L)
  wr(file.path(LC, "sync.conf"), DIRCONF)
  dir.create(file.path(LC, "wl_x/from_bianca"), recursive = TRUE, showWarnings = FALSE)
  file.copy(file.path(BC, "wb_x/from_bianca", BID), file.path(LC, "wl_x/from_bianca"),
            recursive = TRUE)
  dr <- run_in(LC, "src/stage_review.R")
  expect(dr$status == 0L, paste("stage_review dry run reads the bundle from wharf_local -", dr$out))
  expect(grepl(BID, dr$out, fixed = TRUE), "and the dry run names the bundle id")
  LC2 <- clone_host("pr_dir_local2", L)
  wr(file.path(LC2, "sync.conf"), DIRCONF)
  dir.create(file.path(LC2, "wb_x/from_bianca"), recursive = TRUE, showWarnings = FALSE)
  file.copy(file.path(BC, "wb_x/from_bianca", BID), file.path(LC2, "wb_x/from_bianca"),
            recursive = TRUE)
  d3 <- run_in(LC2, "src/stage_review.R")
  expect(d3$status != 0L, paste("a bundle only under wharf_bianca is not staged -", d3$out))
  expect(grepl("no ", d3$out, fixed = TRUE) && grepl("wl_x/from_bianca", d3$out, fixed = TRUE),
         "and the refusal names the wharf_local directory it looked in")

  ## --- T-02 drift (from_bianca): the sender's sync.conf hash, the WARN -------
  # The mirror of the move.sh side: postrun records in BUNDLE_META the hash of
  # the sync.conf it packed from, and stage_review WARNS (never halts) when the
  # two hosts' copies differ -- with no direction, for the same reasons as the
  # inbound leg: on the T-02 exchange, obeying one would be the early swap.
  expect(!file.exists(file.path(B, "sync.conf")), "fixture: B has no sync.conf")
  Bx <- clone_host("t02dx_bianca", B)
  wr(file.path(Bx, "sync.conf"), "# drift fixture X\n")
  unlink(file.path(Bx, "wharf"), recursive = TRUE)   # B's bundle is still in flight there
  pxb <- run_in(Bx, "src/postrun.R", "--pack")
  expect(pxb$status == 0L, paste("fixture: the conf-carrying Bianca packs -", pxb$out))
  BX <- list.dirs(file.path(Bx, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
  expect(identical(BX, BID), "same tree and baseline, so the same content-derived id")
  BUNDLE_XB <- file.path(Bx, "wharf/from_bianca", BX)
  # A fresh receiver host (baseline epoch 1, like L before its first --apply),
  # carrying the named bundle and whatever sync.conf the case sets (or none).
  dmk <- function(nm, bsrc, conf) {
    r <- new_host(paste0("t02dx_", nm), SEED)
    demote_to_consumer(r)
    file.copy(file.path(B, "doc/FILE_MANIFEST.tsv"), file.path(r, "doc/FILE_MANIFEST.tsv"))
    dir.create(file.path(r, "wharf/from_bianca"), recursive = TRUE, showWarnings = FALSE)
    file.copy(bsrc, file.path(r, "wharf/from_bianca"), recursive = TRUE)
    if (is.null(conf)) expect(!file.exists(file.path(r, "sync.conf")),
                              paste0("fixture: the ", nm, " receiver has no sync.conf"))
    else wr(file.path(r, "sync.conf"), conf)
    r
  }
  # 1. identical confs: no drift WARN. The baseline line is the positive control
  #    that the dry run read the bundle at all.
  D1 <- dmk("same", BUNDLE_XB, "# drift fixture X\n")
  d1 <- run_in(D1, "src/stage_review.R")
  expect(d1$status == 0L, paste("1: identical confs verify -", d1$out))
  expect(!grepl("differs from the sender's", d1$out, fixed = TRUE), "and no drift WARN")
  expect(grepl("packed against baseline epoch", d1$out, fixed = TRUE),
         "positive control: the dry run named the baseline")
  # 2. a different conf, under --apply: it still applies, and the WARN names both
  #    hashes -- computed here exactly the way each side computes its own.
  D2 <- dmk("diff", BUNDLE_XB, "# drift fixture Y\n")
  d2 <- run_in(D2, "src/stage_review.R", "--apply")
  expect(d2$status == 0L, paste("2: a conf that differs still applies -", d2$out))
  expect(grepl("differs from the sender's", d2$out, fixed = TRUE), "with the drift WARN")
  expect(grepl(U$content_hash(file.path(D2, "sync.conf"), "text"), d2$out, fixed = TRUE),
         "naming the receiver's hash")
  expect(grepl(U$content_hash(file.path(Bx, "sync.conf"), "text"), d2$out, fixed = TRUE),
         "and the sender's")
  # 3. a receiver with no sync.conf at all: here absent, and it verifies.
  D3 <- dmk("nocfg", BUNDLE_XB, NULL)
  d3 <- run_in(D3, "src/stage_review.R")
  expect(d3$status == 0L, paste("3: no local conf still verifies -", d3$out))
  expect(grepl("here absent", d3$out, fixed = TRUE), "saying so in the WARN")
  # 4. the ORIGINAL B bundle (packed before the shared conf existed) into a host
  #    that likewise has none: both sides absent is agreement -- no WARN, and the
  #    META pins the sender's absent state.
  D4 <- dmk("absent", bdir, NULL)
  d4 <- run_in(D4, "src/stage_review.R")
  expect(d4$status == 0L, paste("4: sender absent, here absent, still verifies -", d4$out))
  expect(!grepl("differs from the sender's", d4$out, fixed = TRUE) &&
         !grepl("sender recorded no config hash", d4$out, fixed = TRUE),
         "and neither drift WARN (both sides absent is agreement)")
  expect(any(grepl("sync_conf_hash\tabsent",
                   readLines(file.path(bdir, "BUNDLE_META.tsv"), warn = FALSE), fixed = TRUE)),
         "the META pins the sender's absent state")
  # 5. an older sender: the META key itself is missing (a bundle from an older
  #    postrun.R). Removing the line does not change the bundle id -- that
  #    derives from the index, not from BUNDLE_META.
  D5 <- dmk("oldmeta", BUNDLE_XB, "# drift fixture X\n")
  m5 <- readLines(file.path(D5, "wharf/from_bianca", BX, "BUNDLE_META.tsv"), warn = FALSE)
  expect(any(grepl("^sync_conf_hash\t", m5)),
         "fixture: the key is there before it is removed")
  writeBin(charToRaw(paste0(paste(grep("^sync_conf_hash\t", m5, invert = TRUE,
                                      value = TRUE),
                                collapse = "\n"), "\n")),
           file.path(D5, "wharf/from_bianca", BX, "BUNDLE_META.tsv"))
  d5 <- run_in(D5, "src/stage_review.R")
  expect(d5$status == 0L, paste("5: an older sender's bundle still verifies -", d5$out))
  expect(grepl("sender recorded no config hash", d5$out, fixed = TRUE),
         "with the WARN that the drift was not checked")

  ## --- T-02: a broken config hash read fails the pack, with no half-built bundle
  # The in-process twin of the pack_transfer.R check (spec 5.6): the hash is
  # recorded before the bundle dir exists, so a hashing failure leaves nothing
  # behind that would block the next pack. Sourced the way test_iris_scenario.R
  # sources it, so the injection lands in the env postrun() closes over.
  BC3 <- clone_host("t02_rf3", B)
  unlink(file.path(BC3, "wharf"), recursive = TRUE)   # B's in-flight bundle would halt first
  owd <- getwd(); on.exit(setwd(owd), add = TRUE)
  setwd(BC3)
  P <- new.env(parent = globalenv())
  suppressWarnings(capture.output(sys.source("src/postrun.R", envir = P)))
  # After the source: postrun.R's own top level defines halt(), which would
  # overwrite an earlier override, and a halt must not quit() the suite process.
  P$halt <- function(...) stop(paste0(...), call. = FALSE)
  P$config_file_hash <- function(...) stop("injected: the config hash read broke")
  # The message must carry the injection (as test_pack_transfer.R pins with
  # expect_halt): a bare expect_error would pass for ANY earlier halt, and the
  # no-bundle-dir check below would pass vacuously with it.
  expect_halt(capture.output(P$postrun(pack = TRUE)), "injected",
              "a broken config hash read fails the postrun pack")
  expect(!dir.exists(file.path(BC3, "wharf", "from_bianca")),
         "and the postrun pack leaves no bundle directory behind to block the next pack")
  setwd(owd)

  ## --- failure injections ----------------------------------------------------
  mk <- function(nm) {
    r <- new_host(nm, SEED)
    demote_to_consumer(r)
    file.copy(file.path(B, "doc/FILE_MANIFEST.tsv"), file.path(r, "doc/FILE_MANIFEST.tsv"))
    dir.create(file.path(r, "wharf/from_bianca"), recursive = TRUE, showWarnings = FALSE)
    file.copy(bdir, file.path(r, "wharf/from_bianca"), recursive = TRUE)
    r
  }
  fn <- idx$flat_name[idx$src_path == "results/summary_new.txt"]

  L2 <- mk("pr_corrupt")
  wr(file.path(L2, "wharf/from_bianca", BID, fn), "tampered in transit")
  c2 <- run_in(L2, "src/stage_review.R", "--apply")
  expect(c2$status == 1L, "a payload that does not match its recorded hash HALTs")
  # THE REASON. T-33, 2026-09-10: `bad <- integer(0)` in stage_review.R -- i.e.
  # deleting the pre-write verification entirely -- left this scenario's status
  # assertion GREEN. The run still halts, but from the archive-copy re-hash
  # further down ("could not archive a verified copy of ..."), which reads like a
  # disk problem rather than a tampered payload, and by then the tool has already
  # WRITTEN into archive/review_incoming. The comment on that check promises it
  # fires "before anything is written anywhere"; only this assertion holds it to
  # that.
  expect(grepl("do not match their recorded hash", c2$out, fixed = TRUE),
         paste("...caught by the PRE-WRITE verification and named as tampering, not by",
               "the archive re-hash after something has already been written -", c2$out))
  expect(!dir.exists(file.path(L2, "archive/review_incoming", BID)), "and stages nothing")

  L3 <- mk("pr_stray")
  wr(file.path(L3, "wharf/from_bianca", BID, "unlisted.txt"), "where did this come from")
  c3 <- run_in(L3, "src/stage_review.R", "--apply")
  expect(c3$status == 1L, "a file not listed in CONTENTS.tsv HALTs")
  expect(grepl("bypassed the sensitivity gate", c3$out),
         "and says what a stray means on an OUTBOUND bundle")

  L4 <- mk("pr_direction")
  mfile <- file.path(L4, "wharf/from_bianca", BID, "BUNDLE_META.tsv")
  writeBin(charToRaw(paste0(paste(sub("^direction\tfrom_bianca$", "direction\tto_bianca",
                                      readLines(mfile, warn = FALSE)), collapse = "\n"), "\n")),
           mfile)
  c4 <- run_in(L4, "src/stage_review.R", "--apply")
  expect(c4$status == 1L, "an inbound bundle is refused by the staging tool")
  expect(grepl("placed with move.sh, not staged", c4$out),
         "and points at the right tool, since staging a push would silently make it a no-op")

  L5 <- mk("pr_escape")
  # The two paths `../../escaped.txt` can actually reach, cleared and then
  # ASSERTED clear before the run. One of them is the system temp root, which is
  # shared with every other process on the host: a stray escaped.txt left there
  # by anything at all -- including an earlier mutation experiment on this very
  # scenario, which is how this was found on 2026-09-10 -- makes the assertions
  # below fail for a reason that has nothing to do with the tool. A fixture that
  # does not control its own preconditions is not a fixture.
  .esc <- c(file.path(L5, "archive/review_incoming", "escaped.txt"),
            file.path(dirname(dirname(L5)), "escaped.txt"))
  unlink(.esc, force = TRUE)
  expect(!any(file.exists(.esc)),
         "fixture: neither escape target exists before the run, so the checks after it mean something")
  cf <- file.path(L5, "wharf/from_bianca", BID, "CONTENTS.tsv")
  writeBin(charToRaw(paste0(paste(sub("\tresults/summary_new.txt\t", "\t../../escaped.txt\t",
                                      readLines(cf, warn = FALSE)), collapse = "\n"), "\n")),
           cf)
  c5 <- run_in(L5, "src/stage_review.R", "--apply")
  expect(c5$status == 1L, "a '..' in a src_path from the other host is refused (I13)")
  expect(grepl("unsafe src_path in CONTENTS.tsv", c5$out, fixed = TRUE),
         paste("...for THAT reason, and not because some later check happened to",
               "object first -", c5$out))
  # T-33, 2026-09-10: this used to check file.path(dirname(L5), "escaped.txt"),
  # which is a path NEITHER write site can reach, so it passed whatever the tool
  # did. `../../escaped.txt` resolves differently for the two writes stage_review
  # makes: the archive copy is rooted at <L5>/archive/review_incoming/<BID>/files,
  # landing at <L5>/archive/review_incoming/escaped.txt, and the placement runs
  # with the cwd at L5, landing TWO levels up at dirname(dirname(L5)). The old
  # assertion looked one level up, between the two. Proved by deleting the I13
  # loop from src/stage_review.R: only the status assertion above fired.
  expect(!file.exists(.esc[1]),
         "and the archive copy did not escape its staging directory")
  expect(!file.exists(.esc[2]),
         "...nor did the placement escape the project root")
}

## --- placement classification: ALREADY, UPDATE, DRIFT ------------------------
## The bundle above yields only NEW rows: every file in it is absent from local.
## The three cases that decide whether a TRACKED file gets overwritten need a
## bundle carrying a path the baseline also has, so this builds one.
##
## The arbiter is the BASELINE, not recency and not whoever spoke last -- the same
## rule move.sh uses on the inbound leg. A local copy that still matches the
## baseline is untouched work and may be replaced; one that does not is a local
## edit, and the tool must not guess which of the two versions is wanted.
B2 <- new_host("pr_bianca2", SEED)
w2 <- run_in(B2, "src/sync_check.R", "write")
expect(w2$status == 0L, paste("fixture: second Bianca writes a baseline -", w2$out))
wr(file.path(B2, "analysis/a.R"), "code, edited on bianca")   # IN the baseline, now changed
wr(file.path(B2, "results/summary_new.txt"), "new summary")   # allowlisted, not in the baseline
p2 <- run_in(B2, "src/postrun.R", "--pack")
expect(p2$status == 0L, paste("fixture: and packs a bundle carrying both -", p2$out))
BID2 <- list.dirs(file.path(B2, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(BID2) == 1L, "fixture: one bundle from the second Bianca")

if (length(BID2) == 1L) {
  mk2 <- function(nm) {
    r <- new_host(nm, SEED)
    demote_to_consumer(r)
    file.copy(file.path(B2, "doc/FILE_MANIFEST.tsv"), file.path(r, "doc/FILE_MANIFEST.tsv"),
              overwrite = TRUE)
    dir.create(file.path(r, "wharf/from_bianca"), recursive = TRUE, showWarnings = FALSE)
    file.copy(file.path(B2, "wharf/from_bianca", BID2), file.path(r, "wharf/from_bianca"),
              recursive = TRUE)
    r
  }

  LU <- mk2("pr_update")
  wr(file.path(LU, "results/summary_new.txt"), "new summary")   # byte-identical to the bundle
  u <- run_in(LU, "src/stage_review.R", "--apply")
  expect(u$status == 0L, paste("--apply succeeds with an UPDATE and an ALREADY -", u$out))
  expect(identical(rd(file.path(LU, "analysis/a.R")), charToRaw("code, edited on bianca")),
         "a tracked file that still matches the baseline is UPDATEd from the bundle")
  expect(identical(rd(file.path(LU, "archive/review_incoming", BID2, "backup/analysis/a.R")),
                   charToRaw("code")),
         "and the bytes it replaced are kept, because on a host without git nothing else has them")
  expect(grepl("ALREADY", u$out, fixed = TRUE),
         "a file already byte-identical to the bundle reports ALREADY rather than being rewritten")

  ## --- the NEXT pack must not call the received output a local edit -----------
  # A defect D21 introduced and shipped knowingly on 2026-09-06. --apply now
  # PLACES Bianca's output into results/, but the local baseline does not advance
  # -- I11, it advances only when both hosts converge -- so the very next pack dry
  # run finds files in results/ the baseline does not have and reports them as
  # local drift, telling the operator to "reconcile them through review-back": the
  # leg that delivered them ninety seconds earlier.
  #
  # Nothing is ever shipped by this (results/ is not a push dir) and the alarm
  # clears itself once the next baseline arrives from Bianca -- which makes it
  # HARDER to diagnose, not easier, because by the time anyone investigates it has
  # gone. It is a classification bug, and the evidence that fixes it is already on
  # disk: STAGED.tsv records the path and hash of everything review-back placed.
  pk <- run_in(LU, "src/pack_transfer.R")
  expect(pk$status == 0L, paste("a pack dry run after --apply succeeds -", pk$out))
  expect(!grepl("summary_new.txt", pk$out, fixed = TRUE),
         paste("output just placed by review-back is not reported as a local results/ edit -",
               pk$out))

  # THE GUARD, and the reason the exclusion is keyed on CONTENT and not on path:
  # the same file, received and then genuinely edited here, must still be
  # reported. An exclusion keyed on the path alone would silence this for good.
  wr(file.path(LU, "results/summary_new.txt"), "received, and then edited here")
  pk2 <- run_in(LU, "src/pack_transfer.R")
  expect(grepl("summary_new.txt", pk2$out, fixed = TRUE),
         paste("...but the same file edited AFTER it was received is still reported -", pk2$out))

  LD <- mk2("pr_drift")
  wr(file.path(LD, "analysis/a.R"), "code, edited HERE as well")
  df <- run_in(LD, "src/stage_review.R", "--apply")
  expect(identical(rd(file.path(LD, "analysis/a.R")), charToRaw("code, edited HERE as well")),
         "a local edit is NEVER clobbered: it differs from the baseline, so it is DRIFT")
  expect(grepl("DRIFT", df$out, fixed = TRUE),
         "and DRIFT is reported, not resolved silently -- the operator decides which version wins")
  expect(identical(rd(file.path(LD, "results/summary_new.txt")), charToRaw("new summary")),
         "one DRIFT does not block the rest of the bundle from being placed")
  expect(grepl("local edit", df$out, fixed = TRUE),
         "a DRIFT on a path the baseline HAS is still blamed on a local edit -- that is what it is")

  ## --- T-42: DRIFT on a path the baseline has never heard of -----------------
  # Raised by the T-26 run, 2026-09-22. results/ rows enter the baseline only when
  # sync_check.R write runs on Bianca, so between an --apply and the next write, a
  # results/ file received in an EARLIER bundle has no baseline row. When Bianca
  # changes it, the copy here cannot be proved untouched, so DRIFT is still the
  # right verdict -- but the cause printed was "a local edit", which nobody made,
  # and it sent the operator looking for one. The cause must name what the tool
  # actually knows: the baseline has no row for this path.
  LN <- mk2("pr_nobase")
  wr(file.path(LN, "results/summary_new.txt"), "an older copy, received in an earlier bundle")
  ln <- run_in(LN, "src/stage_review.R", "--apply")
  expect(ln$status == 0L, paste("--apply completes when the only DRIFT has no baseline row -", ln$out))
  expect(identical(rd(file.path(LN, "results/summary_new.txt")),
                   charToRaw("an older copy, received in an earlier bundle")),
         "the placement decision is unchanged: with no baseline row, the copy here is still not replaced")
  expect(grepl("DRIFT +results/summary_new.txt", ln$out),
         "and it is still reported as DRIFT")
  expect(grepl("the baseline has no row", ln$out, fixed = TRUE),
         paste("the cause names the missing baseline row -", ln$out))
  expect(!grepl("local edit", ln$out, fixed = TRUE),
         paste("...and does not claim a local edit nobody made -", ln$out))
}

## --- D26 / T-13: --apply installs Bianca's manifest ---------------------------
# Every review bundle carries Bianca's baseline as MANIFEST_BIANCA.tsv. Until D26
# stage_review archived it and stopped, and the operator carried
# doc/FILE_MANIFEST.tsv home by hand; forgetting that is how the T-26 run nearly
# packed cycle 2 against a stale baseline. The fixture is that near-miss: local
# still at epoch 1, Bianca at epoch 3 -- epoch 2 is local's own push, epoch 3 a
# `sync_check write` on Bianca alone, so the jump is two.
B3 <- new_host("pr_bianca3", SEED)
expect(run_in(B3, "src/sync_check.R", "write")$status == 0L, "fixture: Bianca writes epoch 1")
M3_1 <- rd(file.path(B3, "doc/FILE_MANIFEST.tsv"))
wr(file.path(B3, "analysis/a.R"), "code, as local pushed it")
expect(run_in(B3, "src/sync_check.R", "write")$status == 0L, "fixture: local's push lands, epoch 2")
wr(file.path(B3, "doc/r.md"), "docs, edited on bianca")
expect(run_in(B3, "src/sync_check.R", "write")$status == 0L, "fixture: a write on Bianca alone, epoch 3")
M3_3 <- rd(file.path(B3, "doc/FILE_MANIFEST.tsv"))
expect_equal(U$read_manifest_header(file.path(B3, "doc/FILE_MANIFEST.tsv"))$epoch, 3L,
             "fixture: Bianca's baseline is epoch 3")
wr(file.path(B3, "analysis/a.R"), "code, then changed on bianca")
wr(file.path(B3, "results/summary_new.txt"), "new summary")
p3 <- run_in(B3, "src/postrun.R", "--pack")
expect(p3$status == 0L, paste("fixture: Bianca packs a review bundle against epoch 3 -", p3$out))
BID3 <- list.dirs(file.path(B3, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect_equal(length(BID3), 1L, "fixture: one bundle from the third Bianca")

# A local host whose baseline is `base`, with a copy of B3's bundle in its wharf.
mk3 <- function(nm, base) {
  r <- new_host(nm, SEED)
  demote_to_consumer(r)
  writeBin(base, file.path(r, "doc/FILE_MANIFEST.tsv"))
  dir.create(file.path(r, "wharf/from_bianca"), recursive = TRUE, showWarnings = FALSE)
  file.copy(file.path(B3, "wharf/from_bianca", BID3[1]), file.path(r, "wharf/from_bianca"),
            recursive = TRUE)
  r
}
LMF <- "doc/FILE_MANIFEST.tsv"

LS <- mk3("pr_stale", M3_1)
wr(file.path(LS, "analysis/a.R"), "code, as local pushed it")
sd <- run_in(LS, "src/stage_review.R")
expect(sd$status == 0L, paste("the dry run succeeds with a stale local baseline -", sd$out))
expect(grepl("--apply will INSTALL Bianca's baseline", sd$out, fixed = TRUE),
       paste("the dry run says the baseline will be installed, before anything is -", sd$out))
expect(identical(rd(file.path(LS, LMF)), M3_1), "...and the dry run itself installs nothing")
sa <- run_in(LS, "src/stage_review.R", "--apply")
expect(sa$status == 0L, paste("--apply succeeds -", sa$out))
expect(identical(rd(file.path(LS, LMF)), M3_3),
       "--apply installs Bianca's epoch-3 manifest, byte for byte: no hand copy (D26)")
expect(identical(rd(file.path(LS, "doc/manifest_archive/FILE_MANIFEST_epoch1.tsv")), M3_1),
       "and keeps the manifest it replaced in the archive, as sync_check write does")
expect(grepl("2 epochs ahead", sa$out, fixed = TRUE),
       paste("a jump of more than one epoch is printed, not hidden -", sa$out))
expect(identical(rd(file.path(LS, "analysis/a.R")), charToRaw("code, then changed on bianca")),
       paste("D26 point 2: a file local pushed and Bianca then changed is an UPDATE against",
             "Bianca's manifest, not a DRIFT against local's stale one"))

# The refusals. Each must stop before anything is placed or installed.
LI <- mk3("pr_selfdisagree", M3_1)
meta <- file.path(LI, "wharf/from_bianca", BID3[1], "BUNDLE_META.tsv")
mt <- sub("^base_epoch\t.*$", "base_epoch\t2", readLines(meta))
writeBin(charToRaw(paste0(paste(mt, collapse = "\n"), "\n")), meta)
si <- run_in(LI, "src/stage_review.R", "--apply")
expect(si$status == 1L, paste("a bundle whose manifest is not the one it says it was packed against is refused -", si$out))
expect(grepl("does not match the baseline this bundle says it was packed against", si$out, fixed = TRUE),
       paste("...for THAT reason -", si$out))
expect(identical(rd(file.path(LI, LMF)), M3_1), "...with nothing installed")
expect(!file.exists(file.path(LI, "results/summary_new.txt")), "...and nothing placed")

LC <- mk3("pr_corrupt", M3_1)
mb <- file.path(LC, "wharf/from_bianca", BID3[1], "MANIFEST_BIANCA.tsv")
writeBin(charToRaw(paste0(paste(sub("analysis/a.R", "analysis/b.R", readLines(mb), fixed = TRUE),
                                 collapse = "\n"), "\n")), mb)
sc <- run_in(LC, "src/stage_review.R", "--apply")
expect(sc$status == 1L, paste("a MANIFEST_BIANCA.tsv whose body no longer matches its header is refused -", sc$out))
expect(grepl("is not a readable baseline", sc$out, fixed = TRUE), paste("...for THAT reason -", sc$out))
expect(identical(rd(file.path(LC, LMF)), M3_1), "...with nothing installed")

# A second lineage, so local can hold a baseline at the same epoch with other content.
BO <- new_host("pr_other", SEED)
for (k in 1:4) {
  wr(file.path(BO, "doc/r.md"), paste("another lineage, write", k))
  expect(run_in(BO, "src/sync_check.R", "write")$status == 0L,
         paste("fixture: the other lineage writes epoch", k))
  if (k == 3L) MO3 <- rd(file.path(BO, "doc/FILE_MANIFEST.tsv"))
}
MO4 <- rd(file.path(BO, "doc/FILE_MANIFEST.tsv"))

LV <- mk3("pr_diverged", MO3)
sv <- run_in(LV, "src/stage_review.R", "--apply")
expect(sv$status == 1L, paste("same epoch, different content: the hosts disagree, and it is refused -", sv$out))
expect(grepl("different baselines at the same epoch", sv$out, fixed = TRUE), paste("...for THAT reason -", sv$out))
expect(identical(rd(file.path(LV, LMF)), MO3), "...with nothing installed")
expect(!file.exists(file.path(LV, "results/summary_new.txt")), "...and nothing placed")

LO <- mk3("pr_ahead", MO4)
so <- run_in(LO, "src/stage_review.R", "--apply")
expect(so$status == 0L, paste("a bundle OLDER than local's baseline is still applied -", so$out))
expect(grepl("older than this host's", so$out, fixed = TRUE),
       paste("...with a note that its manifest is older -", so$out))
expect(identical(rd(file.path(LO, LMF)), MO4), "...and is NOT installed: a baseline never moves backwards")
expect(identical(rd(file.path(LO, "results/summary_new.txt")), charToRaw("new summary")),
       "placement itself runs as before")

## --- D27 / T-13: a baseline-only bundle when nothing else goes home ----------
# D26 brings Bianca's baseline home inside a review bundle -- but only when there
# IS one. Push twice with no results between and local was stale at the second
# push (A0) unless the manifest was carried by hand. D27: postrun --pack with
# nothing to send builds a bundle that carries only Bianca's baseline, and
# stage_review installs it under every D26 check. Bianca cannot know whether local
# already holds that baseline and need not: then stage_review says "already".
BE <- new_host("pr_bonly", SEED)
expect(run_in(BE, "src/sync_check.R", "write")$status == 0L, "fixture: Bianca writes epoch 1")
ME1 <- rd(file.path(BE, LMF))
wr(file.path(BE, "analysis/a.R"), "code, as local pushed it")
expect(run_in(BE, "src/sync_check.R", "write")$status == 0L, "fixture: local's push lands, epoch 2")
ME2 <- rd(file.path(BE, LMF))
fb <- function(h) list.dirs(file.path(h, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)

ed <- run_in(BE, "src/postrun.R")
expect(ed$status == 0L, paste("postrun's dry run with nothing to review succeeds -", ed$out))
expect(grepl("Nothing to review", ed$out, fixed = TRUE), "...still says there is nothing to review")
expect(!grepl("AHEAD OF BASELINE", ed$out, fixed = TRUE),
       paste("...and prints no empty gate report, which would also list every override row as stale -", ed$out))
expect(grepl("BASELINE-ONLY", ed$out, fixed = TRUE),
       paste("...and says --pack will build a baseline-only bundle (D27) -", ed$out))
expect_equal(length(fb(BE)), 0L, "...and the dry run writes nothing")

ep <- run_in(BE, "src/postrun.R", "--pack")
expect(ep$status == 0L, paste("postrun --pack with nothing to review still packs (D27) -", ep$out))
BIDE <- fb(BE)
expect_equal(length(BIDE), 1L, "...exactly one bundle")
EB <- file.path(BE, "wharf/from_bianca", BIDE[1])
expect(identical(rd(file.path(EB, "MANIFEST_BIANCA.tsv")), ME2),
       "...carrying Bianca's epoch-2 baseline, byte for byte")
expect_equal(sort(list.files(EB)),
             sort(c("BUNDLE_META.tsv", "CONTENTS.tsv", "GONE.tsv", "MANIFEST_BIANCA.tsv",
                    "REVIEW.md", "WITHHELD.tsv")),
             "...and control files only: no payload")

# A local host whose baseline is `base`, with a copy of BE's baseline-only bundle.
mkE <- function(nm, base) {
  r <- new_host(nm, SEED)
  demote_to_consumer(r)
  writeBin(base, file.path(r, LMF))
  dir.create(file.path(r, "wharf/from_bianca"), recursive = TRUE, showWarnings = FALSE)
  file.copy(EB, file.path(r, "wharf/from_bianca"), recursive = TRUE)
  r
}
LE <- mkE("pr_bonly_stale", ME1)
de <- run_in(LE, "src/stage_review.R")
expect(de$status == 0L, paste("local's dry run accepts a bundle with no files when it carries a baseline -", de$out))
expect(grepl("--apply will INSTALL Bianca's baseline", de$out, fixed = TRUE),
       paste("...and says the baseline will be installed -", de$out))
expect(grepl("baseline-only", de$out, fixed = TRUE),
       paste("...and that the bundle carries no files, only the baseline -", de$out))
ae <- run_in(LE, "src/stage_review.R", "--apply")
expect(ae$status == 0L, paste("--apply succeeds -", ae$out))
expect(identical(rd(file.path(LE, LMF)), ME2),
       "a baseline-only bundle installs Bianca's baseline: the second push will not meet A0 (D27)")
expect(grepl("BASELINE INSTALLED", ae$out, fixed = TRUE), paste("...and says so -", ae$out))
expect(!dir.exists(file.path(LE, "wharf/from_bianca")), "...and the wharf is cleared like any applied bundle")

LA <- mkE("pr_bonly_already", ME2)
aa <- run_in(LA, "src/stage_review.R", "--apply")
expect(aa$status == 0L, paste("a baseline-only bundle local already holds is harmless -", aa$out))
expect(grepl("already holds Bianca's epoch 2", aa$out, fixed = TRUE),
       paste("...it says so: Bianca cannot know whether the baseline went home, and need not -", aa$out))
expect(identical(rd(file.path(LA, LMF)), ME2), "...and changes nothing")

LZ <- mkE("pr_bonly_nomanifest", ME1)
unlink(file.path(LZ, "wharf/from_bianca", BIDE[1], "MANIFEST_BIANCA.tsv"))
az <- run_in(LZ, "src/stage_review.R", "--apply")
expect(az$status == 1L, "a bundle with no files AND no baseline carries nothing, and is refused")
expect(grepl("carries nothing", az$out, fixed = TRUE), paste("...for THAT reason -", az$out))

# A bundle id derives from the file list, and every baseline-only bundle has the
# same (empty) one. Without the baseline in the id, the second such bundle ever
# made would be refused on local as "already applied".
unlink(EB, recursive = TRUE)
wr(file.path(BE, "doc/r.md"), "docs, edited on bianca")
expect(run_in(BE, "src/sync_check.R", "write")$status == 0L, "fixture: a write on Bianca, epoch 3")
ep3 <- run_in(BE, "src/postrun.R", "--pack")
expect(ep3$status == 0L, paste("a second baseline-only bundle packs -", ep3$out))
BIDE3 <- fb(BE)
expect_equal(length(BIDE3), 1L, "...exactly one")
expect(length(BIDE3) == 1L && !identical(BIDE3, BIDE),
       "...under its own id, because the baseline it carries differs")

# Everything withheld is also "nothing to pack": the baseline still goes home.
BW <- new_host("pr_allheld", SEED)
expect(run_in(BW, "src/sync_check.R", "write")$status == 0L, "fixture: Bianca writes epoch 1")
wr(file.path(BW, "results/fit.rds"), "a model fit")
wp <- run_in(BW, "src/postrun.R", "--pack")
expect(wp$status == 0L, paste("postrun --pack when the gate withholds everything -", wp$out))
expect(grepl("include 0   withheld 1", wp$out, fixed = TRUE), paste("fixture: the .rds is withheld -", wp$out))
BWB <- fb(BW)
expect_equal(length(BWB), 1L, "...still packs a bundle, so the baseline goes home (D27)")
expect(identical(rd(file.path(BW, "wharf/from_bianca", BWB[1], "MANIFEST_BIANCA.tsv")),
                 rd(file.path(BW, LMF))),
       "...carrying Bianca's baseline")

## --- packing is refused off the sensitive host -------------------------------
L6 <- new_host("pr_wronghost", SEED)
demote_to_consumer(L6)
run_in(L6, "src/sync_check.R", "write", "--bootstrap")
wr(file.path(L6, "results/summary_new.txt"), "made on the wrong host")
c6 <- run_in(L6, "src/postrun.R", "--pack")
expect(c6$status == 1L, "postrun refuses to PACK on a host that does not own the sensitive tree")
expect(grepl("never went near it", c6$out),
       "because such a bundle would claim content passed a gate it never reached")
c6d <- run_in(L6, "src/postrun.R")
expect(c6d$status == 0L, "but the dry run still works there, so the gate can be inspected anywhere")
expect(grepl("inspection only", c6d$out), "and says that is what it is")

## =============================================================================
## The content gate (added 2026-09-01) and the manual override mechanism.
##
## The content gate exists because everything above it reads NAMES. A subject id
## or a sub-5 cell sitting inside a file with a perfectly innocuous name left the
## secure environment the moment an allowlist rule matched that name -- which is
## not hypothetical: it is how a spreadsheet export's SHEET NAMES behaved until
## a hand review caught it.
## =============================================================================

ovrow <- function(path, hash, rule, why = "reviewed and accepted for the demo")
  paste(path, hash, rule, "A Reviewer", "2026-09-01", why, sep = "\t")
write_ov <- function(root, rows) {
  hdr <- "path\thash\trule\treviewed_by\treviewed_on\trationale"
  writeBin(charToRaw(paste0(paste(c(hdr, rows), collapse = "\n"), "\n")),
           file.path(root, "doc", "sensitivity_overrides.tsv"))
}

C <- new_host("pr_content", SEED)
cw <- run_in(C, "src/sync_check.R", "write")
expect(cw$status == 0L, "fixture: baseline for the content-gate host")

# Clean NAME, dirty CONTENTS -- and allowlisted, so only the content gate can stop it.
wr(file.path(C, "results/summary_leaky.txt"), "top variable for subject SUBJ0304 was Blautia\n")
# Clean name, clean contents, allowlisted: the control.
wr(file.path(C, "results/summary_clean.txt"), "Blautia 0.81\nPrevotella 0.44\n")
# Clean name and contents apart from a sub-5 derived count.
wr(file.path(C, "results/summary_counts.txt"), "stratum A: 12 cases\nstratum B: 3 cases\n")

cp <- run_in(C, "src/postrun.R", "--pack")
expect(cp$status == 0L, paste("postrun runs with the content gate -", cp$out))
CBID <- list.dirs(file.path(C, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(CBID) == 1L, "the content-gate host produces one bundle")

if (length(CBID) == 1L) {
  cidx <- read.table(file.path(C, "wharf/from_bianca", CBID, "CONTENTS.tsv"), sep = "\t",
                     header = TRUE, quote = "", comment.char = "", colClasses = "character")
  expect("results/summary_clean.txt" %in% cidx$src_path,
         "an allowlisted file with clean contents still travels")
  expect(!("results/summary_leaky.txt" %in% cidx$src_path),
         "an ALLOWLISTED file whose CONTENTS carry a subject id is withheld -- the gate the name checks cannot be")
  expect(!("results/summary_counts.txt" %in% cidx$src_path),
         "and so is one carrying a sub-5 derived count in its contents")
  expect(grepl("its name is clean", all_text(file.path(C, "wharf/from_bianca", CBID, "WITHHELD.tsv")))
         || grepl("CONTENTS", all_text(file.path(C, "wharf/from_bianca", CBID, "WITHHELD.tsv"))),
         "and the reason says the contents, not the name, are the problem")
}

## --- an override releases exactly what it names, and says so loudly ----------
C2 <- new_host("pr_override", SEED)
run_in(C2, "src/sync_check.R", "write")
wr(file.path(C2, "results/summary_leaky.txt"), "top variable for subject SUBJ0304 was Blautia\n")
lh <- U$content_hash(file.path(C2, "results/summary_leaky.txt"), "text")
write_ov(C2, ovrow("results/summary_leaky.txt", lh, "content:M1:subject_code",
                   "aggregate ranking; the id is a feature label, not a subject"))
o1 <- run_in(C2, "src/postrun.R", "--pack")
expect(o1$status == 0L, paste("postrun packs with a reviewed content override -", o1$out))
OB <- list.dirs(file.path(C2, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(OB) == 1L, "the content-override host produces one bundle")
if (length(OB) == 1L) {
  oidx <- read.table(file.path(C2, "wharf/from_bianca", OB, "CONTENTS.tsv"), sep = "\t",
                     header = TRUE, quote = "", comment.char = "", colClasses = "character")
  expect("results/summary_leaky.txt" %in% oidx$src_path,
         "a reviewed override releases the file the content gate caught")
  expect(grepl("MANUAL OVERRIDE", o1$out),
         "and the console says it travelled by override, not by clearing a gate")
  rev <- all_text(file.path(C2, "wharf/from_bianca", OB, "REVIEW.md"))
  expect(grepl("manual override", rev, ignore.case = TRUE),
         "REVIEW.md has its own section for overridden files")
  expect(grepl("feature label, not a subject", rev, fixed = TRUE),
         "carrying the rationale, so the reviewer sees the reasoning and not just the fact")
  # REVIEW.md shows the pinned hash so a reviewer can check WHICH bytes were
  # cleared -- "if you are checking anything in this bundle, check these first".
  # It used to print substr(<tagged hash>, 1, 8): the seven characters "sha256:"
  # plus ONE hex digit, identical for every file in the bundle and useless as a pin.
  # Scoped to the override BULLET. REVIEW.md also prints the baseline's content
  # hash in full and tagged, which is correct and must stay -- so a blanket
  # "no sha256: anywhere" assertion would forbid a legitimate string.
  ovline <- grep("^- `results/summary_leaky", strsplit(rev, "\n", fixed = TRUE)[[1]], value = TRUE)
  expect_equal(length(ovline), 1L, "the overridden file has exactly one bullet in REVIEW.md")
  expect(any(grepl(substr(U$hash_hex(lh), 1L, 8L), ovline, fixed = TRUE)),
         "REVIEW.md shows 8 real hex digits of the pinned hash, so the reviewer can check it")
  expect(!any(grepl("sha256:", ovline, fixed = TRUE)),
         "and not a 'sha256:'-truncated stub, which would be the same string for every file")
  om <- read.table(file.path(C2, "wharf/from_bianca", OB, "BUNDLE_META.tsv"), sep = "\t",
                   header = TRUE, quote = "", comment.char = "", colClasses = "character")
  expect_equal(om$value[om$key == "n_overridden"], "1",
               "and the bundle metadata counts it")
}

## --- an override that clears ONE gate does not make the file travel ----------
# The report used to select on the `overridden` FLAG alone, without also requiring
# the verdict to be INCLUDE. gate_out() raises that flag as soon as an EARLIER
# gate is cleared -- so a file whose NAME was released by a reviewed row, and whose
# CONTENTS were then caught by a rule nobody overrode, appeared under
# "MANUAL OVERRIDE -- these travel" AND four lines later under "WITHHELD -- these
# stay on Bianca". It was counted in n_overridden, and REVIEW.md -- the document
# that TRAVELS -- repeated the claim to the reviewer.
#
# This is the exact shape the iris tutorial teaches at step 9: clearing one gate
# does not clear a file, because an override is keyed on (path, rule).
C2B <- new_host("pr_partial_override", SEED)
run_in(C2B, "src/sync_check.R", "write")
# The NAME fails M1; the CONTENTS independently fail M2. Only M1 is overridden.
wr(file.path(C2B, "results/SUBJ0304_notes.txt"), "smallest stratum n=3\n")
wr(file.path(C2B, "results/summary_ok.txt"), "nothing to see here\n")
ph <- U$content_hash(file.path(C2B, "results/SUBJ0304_notes.txt"), "text")
write_ov(C2B, ovrow("results/SUBJ0304_notes.txt", ph, "M1:subject_code",
                    "assay code, not a subject id"))
o2b <- run_in(C2B, "src/postrun.R", "--pack")
expect(grepl("WITHHELD", o2b$out) && grepl("SUBJ0304_notes", o2b$out),
       "a file whose contents are still caught is WITHHELD even though its NAME was overridden")
# Nothing travelled by override here, so that section must not be printed AT ALL.
# Asserting on the section's absence rather than on the path's absence, because the
# path legitimately appears elsewhere in the output -- in the AHEAD listing, and
# again as WITHHELD.
expect(!grepl("MANUAL OVERRIDE", o2b$out, fixed = TRUE),
       "no 'MANUAL OVERRIDE -- these travel' section at all, because nothing travelled by one")
OB2 <- list.dirs(file.path(C2B, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(OB2) == 1L, "the partial-override host produces one bundle")
if (length(OB2) == 1L) {
  om2 <- read.table(file.path(C2B, "wharf/from_bianca", OB2, "BUNDLE_META.tsv"), sep = "\t",
                    header = TRUE, quote = "", comment.char = "", colClasses = "character")
  expect_equal(om2$value[om2$key == "n_overridden"], "0",
               "n_overridden counts files that TRAVELLED under an override, and none did")
  rev2 <- all_text(file.path(C2B, "wharf/from_bianca", OB2, "REVIEW.md"))
  expect(!grepl("Travelled under a manual override", rev2, fixed = TRUE),
         "and REVIEW.md -- which TRAVELS -- has no 'travelled under an override' section to mislead the reviewer")
  # Positive control, so the assertion above cannot pass because REVIEW.md is empty
  # or the path never reached it: the file must still be REPORTED, as withheld.
  expect(grepl("SUBJ0304_notes", rev2, fixed = TRUE),
         "the file is still named in REVIEW.md -- as withheld, which is what it is")
}

## --- the overrides file is read ONCE, so its warnings are said once ----------
# read_overrides() warns when a row still carries the <<...>> placeholders of a
# suggested row. postrun() reached it through THREE separate default arguments --
# gate_out(ov = read_overrides()), stale_overrides(ov = ...) and ng_released(ov =
# ...) -- so one unedited row produced the same warning two or three times, as
# "Warning messages: 1: ... 2: ...". The tutorial quotes the singular form, and a
# participant who is told they have one bad row and shown two warnings reasonably
# concludes they have two.
#
# This is the same defect shape as travelled_by_override above: a value that is
# one fact about the run, recomputed at each site that needs it.
C2W <- new_host("pr_warn_once", SEED)
run_in(C2W, "src/sync_check.R", "write")
wr(file.path(C2W, "results/summary_leaky.txt"), "top variable for subject SUBJ0304 was Blautia\n")
wh2 <- U$content_hash(file.path(C2W, "results/summary_leaky.txt"), "text")
write_ov(C2W, ovrow("results/summary_leaky.txt", wh2, "content:M1:subject_code",
                    "<<why these exact bytes are safe to release>>"))
o2w <- run_in(C2W, "src/postrun.R")
nwarn <- length(gregexpr("placeholders of a", o2w$out, fixed = TRUE)[[1]])
if (!grepl("placeholders of a", o2w$out, fixed = TRUE)) nwarn <- 0L
expect_equal(nwarn, 1L,
             "one unedited override row produces exactly ONE placeholder warning, not two or three")
expect(grepl("WITHHELD", o2w$out) && grepl("summary_leaky", o2w$out),
       "and the row is still IGNORED, so the file stays withheld -- the warning is not cosmetic")

## --- the pin bites in the real pipeline, not just in the loader --------------
C3 <- new_host("pr_pinbite", SEED)
run_in(C3, "src/sync_check.R", "write")
wr(file.path(C3, "results/summary_leaky.txt"), "top variable for subject SUBJ0304 was Blautia\n")
write_ov(C3, ovrow("results/summary_leaky.txt", fake_hash("0"), "content:M1:subject_code"))
o3 <- run_in(C3, "src/postrun.R")
expect(grepl("WITHHELD", o3$out) && grepl("summary_leaky", o3$out),
       "an override pinned to different bytes does not release the file")
expect(grepl("different bytes", o3$out),
       "and the reason distinguishes a stale decision from an unreviewed file")

## --- a stale exact-path ALLOWLIST exception is not an exception --------------
# The ruling was about specific bytes. If the producing script regenerates the
# file, inheriting the old decision is exactly the failure pinning prevents.
#
# This used to exercise OUT_PINNED, a second exception mechanism living inside
# src/postrun.R. That was deleted as redundant: an exact-path allowlist exception
# is a row in the overrides file with rule = "allowlist", which gate_out() already
# consults, and that file carries a reviewer, a date, loud validation and
# stale-row reporting the pin never had. The BEHAVIOUR under test is unchanged, so
# the test moved rather than went -- deleting it along with the mechanism would
# have quietly dropped coverage of a rule that still applies.
CP <- new_host("pr_pin", c(SEED, list("results/notes_reviewed.txt" = "reviewed content")))
cpw <- run_in(CP, "src/sync_check.R", "write")
expect(cpw$status == 0L, "fixture: baseline with the excepted file present")
# Pinned to the bytes that were reviewed. Nothing in the fixture allowlist admits
# this name, so the override is the ONLY thing that can release it -- which is
# what makes the negative result below meaningful.
write_ov(CP, ovrow("results/notes_reviewed.txt",
                   U$content_hash(file.path(CP, "results/notes_reviewed.txt"), "text"),
                   "allowlist"))
cp1 <- run_in(CP, "src/postrun.R")
# T-33, 2026-09-10. This was `!grepl(A) || !grepl(B)` and nothing else: a
# disjunction of two absences, with no positive match on cp1$out and no status
# check. It passed whenever EITHER string was missing -- including when the tool
# printed nothing at all. Proved by putting `quit(status = 1)` at the top of
# src/postrun.R: this assertion, whose own message says the test below proves
# nothing without it, still passed. It is the only thing in this file that
# separates "the exact-path override released the file" from "that mechanism is
# dead", so it is now three assertions: the run worked, it reached the report,
# and the file is not in the withheld section.
expect(cp1$status == 0L, paste("the dry run on the pinned host succeeds -", cp1$out))
expect(grepl("AHEAD OF BASELINE", cp1$out, fixed = TRUE),
       paste("...and reaches the report, so the absence below is a verdict and not silence -",
             cp1$out))
expect(!grepl("WITHHELD -- these stay", cp1$out) || !grepl("notes_reviewed", cp1$out),
       paste("while the bytes match, the exact-path exception releases the file -",
             "otherwise the test below proves nothing -", cp1$out))

wr(file.path(CP, "results/notes_reviewed.txt"), "REGENERATED, different bytes")
cp2 <- run_in(CP, "src/postrun.R")
expect(grepl("WITHHELD", cp2$out) && grepl("notes_reviewed", cp2$out),
       "an exception whose content changed is withheld, not silently re-admitted")
expect(grepl("different bytes", cp2$out),
       "and the reason names the decision going stale rather than a generic denial")

## --- the denylist is not overridable -----------------------------------------
# One gate stays absolute, or the mechanism stops meaning anything.
C4 <- new_host("pr_denyoverride", SEED)
run_in(C4, "src/sync_check.R", "write")
wr(file.path(C4, "results/fit.rds"), as.raw(c(1, 2, 3)))
fh <- U$content_hash(file.path(C4, "results/fit.rds"), "binary")
write_ov(C4, c(ovrow("results/fit.rds", fh, "denylist"),
               ovrow("results/fit.rds", fh, "allowlist")))
o4 <- run_in(C4, "src/postrun.R")
expect(grepl("WITHHELD", o4$out) && grepl("fit.rds", o4$out),
       "no override releases a denylisted artefact -- that gate is about file TYPE, not naming")

## --- unscannable files are reported as such, not as cleared ------------------
C5 <- new_host("pr_unscannable", SEED)
run_in(C5, "src/sync_check.R", "write")
wr(file.path(C5, "results/plot.png"), as.raw(c(0x89, 0x50, 0x4e, 0x47)))
o5 <- run_in(C5, "src/postrun.R")
expect(grepl("NOT READ", o5$out),
       "a binary that cleared name and allowlist is reported as never having been read")
# T-04: and under the reason that is TRUE of it. The heading alone passed while
# the tool called every unread file binary, including files it could have read in
# full, so the group is the part worth asserting.
expect(grepl("binary -- nothing a text scan could read", o5$out, fixed = TRUE),
       "...and grouped as binary, which for a PNG stub is the honest reason")

# T-04, THE CASE THAT MOTIVATED THE SPLIT, and since T-37 (D28) the case that is
# READ. An SVG is plain text: it carries one coordinate pair per point and
# whatever label was written beside it. Its extension is not in TEXT_EXT, so until
# T-37 nothing read it and it travelled -- first called "binary", from 2026-09-09
# called "TEXT, but not a file type this scan reads". Now its bytes sniff as text
# and the content scan reads it, so an identifier used as a point label withholds
# the figure, exactly as it would a .txt.
#
# NAMED `SYN_` DELIBERATELY: this host runs the built-in default gate_mode =
# allowlist, and the fixture allowlist admits `(^|/)SYN_[^/]*$` and `[.]png$` and
# nothing else. A plain `scores.svg` is default-denied and so never reaches the
# content gate at all -- which is not what this assertion is about.
wr(file.path(C5, "results/SYN_scores.svg"), "<svg><text>SUBJ9917</text></svg>\n")
o5b <- run_in(C5, "src/postrun.R")
expect(o5b$status == 0L, paste("T-37: postrun runs with an unlisted-ext text file ahead -", o5b$out))
expect(grepl("[console only] results/SYN_scores.svg: content:M1:subject_code", o5b$out, fixed = TRUE),
       paste("T-37: the .svg's CONTENTS are read, and the point label is a content:M1 finding -", o5b$out))
expect(grepl("WITHHELD -- these stay", o5b$out, fixed = TRUE),
       "T-37: ...so the figure is withheld, not admitted unread")
expect(!grepl("TEXT, but not a file type this scan reads", o5b$out, fixed = TRUE),
       "T-37: ...and the unread group for unlisted extensions is gone from the console")
expect(!grepl("SUBJ9917", o5b$out, fixed = TRUE),
       "...and the console quotes the M1 count, never the identifier it found")
expect(grepl("plot.png", o5$out), "and is named, so a human knows which file to look at")

## --- T-04 (D29): an unread file is HELD where nothing else has judged it --------
# Option C + E, decided by the operator 2026-11-26. Two places hold an unread file:
#   C  text over the size cap -- the shape of a data table, and nothing read it;
#   E  any unread file outside results/ -- no allowlist rule ever looks there.
# An unread BINARY in results/ still travels, labelled: under gate_mode =
# allowlist it got there only because an operator-written class rule admitted it,
# and that rule is the review. Holding it too would be option B, rejected for
# making a row per figure per regeneration a rubber stamp.
C7 <- new_host("pr_t04_hold", SEED)
w7 <- run_in(C7, "src/sync_check.R", "write")
expect(w7$status == 0L, paste("fixture: the T-04 host writes a baseline -", w7$out))
PNG <- as.raw(c(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d))
wr(file.path(C7, "results/SYN_fig.png"), PNG)        # results/, allowlisted, unread: travels
wr(file.path(C7, "analysis/heatmap.png"), PNG)       # E: unread outside results/
# C: allowlisted text one line over the default 5 MB cap (make_fake_tree writes no
# sync.conf, so content_scan_max is its default).
wr(file.path(C7, "results/SYN_big.tsv"), strrep("abcdefghi\n", 500001L))
o7 <- run_in(C7, "src/postrun.R")
expect(o7$status == 0L, paste("T-04: postrun runs on a host with unread files ahead -", o7$out))
g7 <- strsplit(o7$out, "\n", fixed = TRUE)[[1]]
vline <- function(lines, verdict, path)
  any(grepl(paste0("^ +", verdict, " +[A-Z-]+ +", gsub(".", "[.]", path, fixed = TRUE), "$"), lines))
expect(vline(g7, "WITHHELD", "analysis/heatmap.png"),
       paste("T-04 (E): an unread binary OUTSIDE results/ is withheld -", o7$out))
expect(vline(g7, "WITHHELD", "results/SYN_big.tsv"),
       "T-04 (C): text over the size cap is withheld, though an allowlist rule admits its name")
expect(vline(g7, "INCLUDE", "results/SYN_fig.png"),
       "T-04 CONTROL: an unread binary IN results/ that the allowlist admits still travels")
expect(any(grepl("^analysis/heatmap[.]png\tsha256:[0-9a-f]{64}\tcontent:unread\t", g7)),
       "T-04: the operator is handed a paste-ready row keyed `content:unread` to release it after looking")
expect(any(grepl("^results/SYN_big[.]tsv\tsha256:[0-9a-f]{64}\tcontent:unread\t", g7)),
       "T-04: ...and for the over-cap file too")

# The release path: one reviewed, hash-pinned row frees exactly that file.
write_ov(C7, ovrow("analysis/heatmap.png",
                   U$content_hash(file.path(C7, "analysis/heatmap.png"), "binary"),
                   "content:unread", "opened and looked at; a QC heatmap with no labels"))
o7b <- run_in(C7, "src/postrun.R")
g7b <- strsplit(o7b$out, "\n", fixed = TRUE)[[1]]
expect(o7b$status == 0L, paste("T-04: postrun runs with a content:unread override -", o7b$out))
expect(vline(g7b, "INCLUDE", "analysis/heatmap.png"),
       paste("T-04: a content:unread row releases the held file -", o7b$out))
expect(grepl("MANUAL OVERRIDE", o7b$out, fixed = TRUE),
       "T-04: ...and it is reported as travelling by override, not as cleared")
expect(vline(g7b, "WITHHELD", "results/SYN_big.tsv"),
       "T-04: ...and the row for one file releases nothing else")

## --- an override-released name IN THE BASELINE must not abort the leg --------
# sc_write() honours a reviewed, hash-pinned override, so such a name is
# legitimately recorded in the baseline (see test_sync_check.R). From that moment
# gate_out() never sees the file again -- it is no longer ahead of the baseline --
# so the exemption postrun builds from g$overridden cannot cover it. Without a
# second source of exemption, one gate releases what the next refuses, for ever:
# the assertion over base$rows$path aborts the whole outbound leg and the operator
# cannot get back to a working state except by renaming a file a reviewer already
# accepted.
C6 <- new_host("pr_base_ovr", SEED)
wr(file.path(C6, "results/SUBJ0423_qc.png"), as.raw(c(1, 2, 3)))
write_ov(C6, ovrow("results/SUBJ0423_qc.png",
                   U$content_hash(file.path(C6, "results/SUBJ0423_qc.png"), "binary"),
                   "M1:subject_code",
                   "probe: an assay code that happens to match the subject shape"))
w6 <- run_in(C6, "src/sync_check.R", "write")
expect(w6$status == 0L,
       paste("fixture: write records the override-released name in the baseline -", w6$out))
expect(grepl("SUBJ0423_qc.png", paste(readLines(file.path(C6, "doc/FILE_MANIFEST.tsv"),
                                                warn = FALSE), collapse = "\n"), fixed = TRUE),
       "fixture: and the row really is there")

# Something else to send, so postrun reaches the assertion at all: it returns
# early when nothing is includable, before ever building the bundle.
wr(file.path(C6, "results/summary_extra.txt"), "an aggregate")
o6 <- run_in(C6, "src/postrun.R")
expect(o6$status == 0L,
       paste("postrun does NOT abort on an override-released name in the baseline -", o6$out))
expect(grepl("summary_extra.txt", o6$out, fixed = TRUE),
       "and gets far enough to classify the file that actually travels")

## =============================================================================
## D22 (2026-09-08): gate 4 reads CODE AND DOCS, and the three policy files are
## exempt from it definitionally.
##
## Until D22 the content scan stopped at results/, so a subject id in the body of
## a doc/ note or an analysis/ script left Bianca unread -- the file was INCLUDEd
## with the reason "not results/", which is true and says nothing about what is
## inside it. The operator's reason for widening it was that his own errors are
## likelier in prose and analysis code than in a curated results table.
##
## WHAT WAS WATCHED FAILING, AND AGAINST WHAT. Not every assertion here can fail
## against pre-D22 code, and saying so is the point:
##   * 1, 1b, 2, 4, 4b fail against pre-D22 code -- the scan never ran on these
##     files, so nothing was withheld and nothing was flagged unscannable.
##   * 3 CANNOT fail against pre-D22 code: before the widening these files were
##     not scanned either, for the unrelated reason that nothing outside results/
##     was. It was watched failing against the INTERMEDIATE implementation --
##     widened, exemption not yet added -- which is the state a future refactor
##     would recreate. That is the failure it guards.
##   * 5, 5b likewise pass pre-fix; they were watched failing against a
##     deliberately wrong fix that dropped the non-results/ early return
##     altogether and let doc/ files fall through to the outbound allowlist.
## =============================================================================
D <- new_host("pr_widen", SEED)
dw <- run_in(D, "src/sync_check.R", "write")
expect(dw$status == 0L, paste("fixture: baseline for the widened-scan host -", dw$out))

# Append bytes without going through a text connection: cat(append=TRUE) would
# translate \n to CRLF on Windows, and content identity here is raw bytes.
ap <- function(p, s) wr(p, c(rd(p), charToRaw(s)))

# Ahead of the baseline, and every one of them OUTSIDE results/ -- so gate 3 is
# not involved in any verdict below.
wr(file.path(D, "doc/note_leaky.md"),
   "# field note\n\nthe outlier was SUBJ0304; dropped before the fit\n")
wr(file.path(D, "analysis/count_note.R"),
   "# after filtering n=3 remained, so the split is not usable\nx <- 1\n")
wr(file.path(D, "doc/plain.md"), "an ordinary note, with nothing in it at all\n")
wr(file.path(D, "doc/diagram.png"), as.raw(c(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a)))

# The self-reference case, in all three policy files: each is given content that
# the gate WOULD match, because that is what these files are for. An overrides
# row recording that a count of 2 is a false positive contains the string "n=2";
# an identifier list carries an example of the shape it configures; an allowlist
# comment names the class of file it is written about. Scan them and the file
# that records reviewed exceptions is itself withheld, releasable only by a row
# in a file that cannot travel.
write_ov(D, ovrow("results/tuning_note.txt", paste0("sha256:", strrep("a", 64)),
                  "content:M2:small_count",
                  "the n=2 here is a tuning parameter, not a group size"))
# A DIFFERENT token from the one in doc/note_leaky.md above, and it has to be.
# An exempt policy file travels, so its worked example travels with it -- which is
# by design, since both hosts must hold the same policy and local already has this
# file. Reuse one token across the two fixtures and assertion 1b can no longer
# tell "the withheld file's identifier leaked" from "the policy file carried its
# own example", and would fail on the second while claiming the first.
ap(file.path(D, "doc/identifiers.tsv"),
   "# worked example of the shape above: SUBJ0911\n")
ap(file.path(D, "doc/allowlist.tsv"),
   "# a per-site table with n=3 in it is NOT admitted by the rule above\n")

# PRECONDITION, asserted rather than assumed: the strings used above really do
# trip the gate. Without this, assertion 3 would pass just as happily on content
# the detectors never matched, and would be proving nothing. Same bytes as the
# overrides rationale, in results/, where the scan has always run.
wr(file.path(D, "results/probe_selfref.txt"),
   "the n=2 here is a tuning parameter, not a group size\n")

dp <- run_in(D, "src/postrun.R", "--pack")
expect(dp$status == 0L, paste("postrun packs with the widened content scan -", dp$out))
DBID <- list.dirs(file.path(D, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(DBID) == 1L, "the widened-scan host produces one bundle")

if (length(DBID) == 1L) {
  ddir <- file.path(D, "wharf/from_bianca", DBID)
  didx <- read.table(file.path(ddir, "CONTENTS.tsv"), sep = "\t", header = TRUE,
                     quote = "", comment.char = "", colClasses = "character")
  dbytes <- all_bytes(ddir)

  # T-33, 2026-09-10: this precondition used to be the absence of the probe from
  # the bundle, and absence proved the wrong thing. `results/probe_selfref.txt`
  # matches none of the four fixture allowlist patterns, and this host runs the
  # built-in default gate_mode = "allowlist", so gate 3 default-denies it
  # whatever the content scan concluded. Switching M2 off entirely left the
  # assertion green -- and with it assertion 3 below, which rests on this one and
  # would then have been proving that three policy files travel because nothing
  # matched. The withheld ROW names the rule; that is the falsifiable form, and
  # it is the same idiom used at the `ewh$rule` assertion further down.
  dwh <- read.table(file.path(ddir, "WITHHELD.tsv"), sep = "\t", header = TRUE,
                    quote = "", comment.char = "", colClasses = "character")
  expect(any(grepl("M2", dwh$rule[dwh$path == "results/probe_selfref.txt"], fixed = TRUE)),
         paste("PRECONDITION: the string used for the self-reference case really does trip",
               "the content gate -- withheld BY M2, not by the allowlist default-deny that",
               "would hold this path anyway"))

  ## 1 -- an identifier in the BODY of a doc/ file
  expect(!("doc/note_leaky.md" %in% didx$src_path),
         paste("D22: a doc/ note whose CONTENTS carry an identifier is WITHHELD --",
               "before D22 it travelled unread, labelled 'not results/'"))
  ## 1b -- I5 still holds on the widened surface: the file is named, the token is not
  expect(length(dbytes) > 500L,
         paste("PRECONDITION: the bundle was actually read (", length(dbytes), "bytes)"))
  expect_equal(length(attr(dbytes, "members")), n_on_disk(ddir),
               paste("...and every member of it, not merely enough bytes to clear the floor --",
               "skipping ONE member keeps the byte count over 500 and leaves every",
               "\"appears NOWHERE in the bundle\" assertion below passing"))
  expect(!has_str(dbytes, "SUBJ0304"),
         "and the identifier it was held for is not quoted anywhere in the bundle")
  expect(has_str(dbytes, "note_leaky"),
         "while the file's own NAME does travel, because it is clean and the reviewer needs it")

  ## 2 -- a small count in the body of an analysis/ script
  expect(!("analysis/count_note.R" %in% didx$src_path),
         "D22: an analysis/ script whose CONTENTS carry a sub-5 count is WITHHELD")

  ## 3 -- the three policy files, scanned by nothing, definitionally
  for (pf in c("doc/identifiers.tsv", "doc/allowlist.tsv", "doc/sensitivity_overrides.tsv"))
    expect(pf %in% didx$src_path,
           paste0("D22 self-reference: ", pf, " travels although its contents match the ",
                  "gate -- it is a description of what the gate looks for, and holding it ",
                  "would need a reviewed row in a file that is itself held"))

  ## 4 -- a binary outside results/. Under D22 it travelled, reported as never
  ## read. Since T-04 (D29, option E) it is HELD: no allowlist rule judges a file
  ## outside results/, so an unread one there has had no decision at all.
  expect(identical(dwh$rule[dwh$path == "doc/diagram.png"], "content:unread"),
         paste("T-04 (E): a binary outside results/ is withheld, keyed content:unread -- got rule:",
               paste(dwh$rule[dwh$path == "doc/diagram.png"], collapse = ",")))
  expect(!("doc/diagram.png" %in% didx$src_path),
         "...so it is not in the payload")
  ## 4b -- and on the surface that TRAVELS, not only on the Bianca console.
  ## Scoped to the WITHHELD section: the "never read" list uses the same bullet
  ## form, so a search of the whole file could not tell held from travelled.
  .rv <- all_text(file.path(ddir, "REVIEW.md"))
  .rw <- sub("^.*## Withheld", "", .rv)
  expect(nchar(.rw) < nchar(.rv), "PRECONDITION: REVIEW.md has a Withheld section")
  expect(grepl("doc/diagram.png", .rw, fixed = TRUE),
         "...and REVIEW.md, which the operator reads on local, lists it as withheld")

  ## 5 -- gate 3 is still results/-only: widening the content scan did not widen
  ## the outbound allowlist, and a doc/ file no allowlist rule admits still travels
  expect("doc/plain.md" %in% didx$src_path,
         "gate 3 is unchanged: a doc/ file no allowlist rule admits still travels")
  expect(identical(didx$rule[didx$src_path == "doc/plain.md"], "code/doc"),
         "...and is labelled code/doc, not by an allowlist rule that was never consulted")
}

## =============================================================================
## =============================================================================
## =============================================================================
## D24, AS REVERSED 2026-09-09. The content scan reads every tracked file's
## contents, the tool's own source included. For one day it did not; D24 carries
## the evidence that took that apart, and the two assertions marked CLOSES below
## pin the holes that were reproduced before the reversal.
##
## WHAT WAS WATCHED FAILING, AND AGAINST WHAT. Both CLOSES assertions fail
## against the exemption as implemented on 2026-09-08/09 -- verified by putting
## the predicate back, which is the mutation recorded in D24. The rest pass
## either way and are edge pins.
## =============================================================================
E <- new_host("pr_m2scope", SEED)
ew <- run_in(E, "src/sync_check.R", "write")
expect(ew$status == 0L, paste("fixture: baseline for the content-scope host -", ew$out))

# Append to a file already in the baseline, so it goes CODE-CHANGED. This is the
# only way a tool file ever reaches gate 4 at all -- an unchanged one is not
# ahead of the baseline and so is never in a bundle. That fact is why the
# exemption was reversed: it could only ever fire on a HOST-EDITED tool file.
apnd <- function(root, rel, txt) {
  p <- file.path(root, rel)
  writeBin(c(readBin(p, "raw", file.info(p)$size), charToRaw(txt)), p)
}

## CLOSES the premise: a count in the tool's own source is WITHHELD like any
## other. move.sh and stage_review.R are used because --pack executes neither,
## so the fixture cannot break the run it is measuring.
apnd(E, "src/move.sh",        "\n# scratch: only n=3 rows survived the filter here\n")
apnd(E, "src/stage_review.R", "\n# scratch: n=2 in a note to self\n")

## CLOSES the reproduced bypass: a data table written into a REAL tool filename.
## Under the exemption this travelled with M2 off.
##
## config.sh, NOT manifest_io.R, and the reason is a finding in itself: postrun
## SOURCES manifest_io.R, so clobbering that one breaks the run instead of
## leaking. The bypass is therefore bounded to tool files the outbound run does
## not load -- config.sh (the bash parser), move.sh, stage_review.R. Bounded is
## not closed: all three are clobberable and would have travelled. Neither .sh
## nor .csv is in deny_ext (checked, not assumed), so nothing but the content
## scan stands in the way.
wr(file.path(E, "src/config.sh"), "# group,count\n# responders,2 cases\n")

# M1 in a tool file, which the exemption never touched -- kept as the control
# that distinguishes "M1 still works" from "the scan is uniform again".
apnd(E, "src/bundle_util.R",  "\n# probe fixture for SUBJ0304\n")

# The operator's own trees, unchanged by any of this.
wr(file.path(E, "analysis/count_note.R"), "# after filtering n=3 remained\nx <- 1\n")
wr(file.path(E, "doc/note_count.md"), "the pilot had n=3 at one site\n")
wr(file.path(E, "results/summary_count.txt"), "stratum B: n=3\n")
# Gate 2 must still read src/ NAMES.
wr(file.path(E, "src/within_DR_V2_n3_lm.R"), "helper\n")
# Something allowlisted, so a bundle is built at all, and a clean doc/ file so
# there is a positive control for "scanned and nothing matched".
wr(file.path(E, "results/summary_new.txt"), "an aggregate\n")
wr(file.path(E, "doc/note_plain.md"), "an ordinary note, with no counts in it\n")

ep <- run_in(E, "src/postrun.R", "--pack")
expect(ep$status == 0L, paste("postrun packs with a uniform content scan -", ep$out))
EBID <- list.dirs(file.path(E, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(EBID) == 1L, "the content-scope host produces one bundle")

if (length(EBID) == 1L) {
  edir <- file.path(E, "wharf/from_bianca", EBID)
  eidx <- read.table(file.path(edir, "CONTENTS.tsv"), sep = "\t", header = TRUE,
                     quote = "", comment.char = "", colClasses = "character")
  ewh <- read.table(file.path(edir, "WITHHELD.tsv"), sep = "\t", header = TRUE,
                    quote = "", comment.char = "", colClasses = "character")
  erev <- all_text(file.path(edir, "REVIEW.md"))
  ebytes <- all_bytes(edir)
  expect(length(ebytes) > 500L,
         paste("PRECONDITION: the bundle was actually read (", length(ebytes), "bytes)"))
  expect_equal(length(attr(ebytes, "members")), n_on_disk(edir),
               paste("...and every member of it, not merely enough bytes to clear the floor --",
               "skipping ONE member keeps the byte count over 500 and leaves every",
               "\"appears NOWHERE in the bundle\" assertion below passing"))
  # The same precondition for the INDEX, which is a different file and can fail
  # independently of the bundle's bytes. Eight of the assertions below are
  # `!(path %in% eidx$src_path)`, and an empty or misparsed CONTENTS.tsv
  # satisfies every one of them at once (T-33, 2026-09-10). A clean file that
  # DOES travel is the control: it proves the index was read and that membership
  # is decided by the gate rather than by the frame being empty.
  expect("doc/note_plain.md" %in% eidx$src_path,
         paste("PRECONDITION: a clean doc/ file travels, so the index is real --",
               "otherwise every absence claim below is satisfied by an empty frame"))

  ## 1 -- CLOSES the premise
  expect(!("src/move.sh" %in% eidx$src_path),
         "a sub-threshold count in the TOOL'S OWN source is WITHHELD -- the exemption that let this travel could only ever fire on a host-edited tool file")
  expect(!("src/stage_review.R" %in% eidx$src_path),
         "...and so is a second one, so the first is not passing on some property unique to move.sh")
  ## 2 -- CLOSES the reproduced bypass
  expect(!("src/config.sh" %in% eidx$src_path),
         "a data table written into a real tool filename is WITHHELD -- under the exemption this was the confirmed way out")
  expect(any(grepl("M2", ewh$rule[ewh$path == "src/config.sh"], fixed = TRUE)),
         "...withheld BY THE CONTENT SCAN, not by the denylist -- .sh is not a denied extension")

  ## 3 -- M1 still reads a tool file's contents
  expect(!("src/bundle_util.R" %in% eidx$src_path),
         "an identifier in the tool's own contents is WITHHELD")

  ## 4 -- the operator's own trees
  expect(!("analysis/count_note.R" %in% eidx$src_path),
         "analysis/ keeps M2 -- a count in the operator's own script is a count of people")
  expect(!("doc/note_count.md" %in% eidx$src_path),
         "doc/ keeps M2 -- this is half of why the scan was widened in D22")
  expect(!("results/summary_count.txt" %in% eidx$src_path),
         "results/ keeps M2, which was never in question")

  ## 5 -- the report still names what read the bytes. The narrowing is gone; the
  ## reporting it forced is kept, because it is what would make a future
  ## narrowing visible rather than silent.
  expect("scanned_for" %in% names(eidx),
         "CONTENTS.tsv carries scanned_for, so the receiving host can see which families ran")
  expect_equal(eidx$scanned_for[eidx$src_path == "doc/note_plain.md"], "M1+M2",
               "...and reports both families for a file that travelled clean")
  expect(grepl("scanned for M1 and M2", erev, fixed = TRUE),
         "REVIEW.md states the families by name rather than only 'scanned and nothing matched'")

  ## 6 -- gate 2 is untouched
  expect(!("src/within_DR_V2_n3_lm.R" %in% eidx$src_path),
         "gate 2 still reads src/ NAMES: the same token in a path is withheld and not named")
  expect(!has_str(ebytes, "n3_lm"),
         "...and that name does not travel in the bundle that explains the hold (I5)")
} else {
  # T-33's shape: without this else, 13 assertions silently do not run and the
  # suite still reports a single failure.
  expect(FALSE, "SKIPPED: 13 assertions did not run, because no bundle was produced")
}

## --- the OVERRIDDEN row still reports what read its bytes --------------------
# Kept from the reversed work, because it is independent of the narrowing: the
# scan sentence used to sit inside `if (!overridden[k])`, so a file released by a
# reviewed row said nothing about the scan at all.
F <- new_host("pr_m2ovr", SEED)
fw <- run_in(F, "src/sync_check.R", "write")
expect(fw$status == 0L, paste("fixture: baseline for the override host -", fw$out))
apnd(F, "src/preflight.R", "\n# probe fixture for SUBJ0304\n")
wr(file.path(F, "results/summary_new.txt"), "an aggregate\n")
fh <- U$content_hash(file.path(F, "src/preflight.R"), "text")
write_ov(F, ovrow("src/preflight.R", fh, "content:M1:subject_code",
                  "invented id in a fixture comment"))
fp <- run_in(F, "src/postrun.R", "--pack")
expect(fp$status == 0L, paste("the override host packs -", fp$out))
FBID <- list.dirs(file.path(F, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(FBID) == 1L, "the override host produces one bundle")
if (length(FBID) == 1L) {
  frev <- all_text(file.path(F, "wharf/from_bianca", FBID, "REVIEW.md"))
  fidx <- read.table(file.path(F, "wharf/from_bianca", FBID, "CONTENTS.tsv"),
                     sep = "\t", header = TRUE, quote = "", comment.char = "",
                     colClasses = "character")
  expect("src/preflight.R" %in% fidx$src_path,
         "PRECONDITION: the reviewed row released the file, so there is an overridden row to inspect")
  frow <- grep("src/preflight.R", strsplit(frev, "\n", fixed = TRUE)[[1]],
               fixed = TRUE, value = TRUE)
  expect(length(frow) > 0L, "PRECONDITION: REVIEW.md names it")
  expect(any(grepl("override", frow, ignore.case = TRUE)),
         "PRECONDITION: and reports the override, which is the text that used to be ALL it reported")
  expect(any(grepl("scanned for M1 and M2", frow, fixed = TRUE)),
         "an OVERRIDDEN row still states which families read its contents -- the sentence used to be skipped on this branch entirely")
} else {
  expect(FALSE, "SKIPPED: 5 override assertions did not run, because the override host produced no bundle")
}

## =============================================================================
## T-38 -- the console names the token, and now the line it is on.
##
## The line number is a pointer to the disclosure, exactly as the matched value
## is. That is why it is console-only (I5): the bundle's `why` carries the rule
## names and a hit count, and the console carries the tokens and the lines. The
## assertions below pin the console lines exactly, and pin the bundle's two
## `why` sentences VERBATIM, so that no spelling of the annotation can reach a
## file that travels.
## =============================================================================

G <- new_host("pr_linenum", SEED)
run_in(G, "src/sync_check.R", "write")

# Line 1 trips nothing but carries two multi-byte UTF-8 characters (an en dash
# and a micro sign), so from line 2 on this file's LF byte-offsets and
# character-offsets DISAGREE: an implementation that mixes the two units names
# the line-2 match as line 1. Escapes rather than literals, because run_file()
# sources this file with no encoding argument, so the bytes of literal
# multi-byte source characters would depend on the session's locale at read
# time. The byte assertion below pins that the en dash really landed.
wr(file.path(G, "results/summary_line.txt"),
   paste0("an ordinary header row \u2013 \u00b5g\n",
          "SUBJ0512 was the outlier, dropped before the fit\n",
          "a second note about SUBJ0613 in the same file\n",
          "stratum B: 3 cases\n"))
# A withheld file with NO line breaks at all: the -1 that gregexpr("\n")
# returns when it finds nothing must not be counted as a line break, or this
# file's only line would come out as line 2. wr() writes exactly these 18
# bytes, no trailing newline.
wr(file.path(G, "results/summary_oneline.txt"), "stratum B: 2 cases")
# Allowlisted and clean: what builds the bundle, and what gives the absence
# assertions below a real haystack.
wr(file.path(G, "results/summary_clean.txt"), "an aggregate")

gp <- run_in(G, "src/postrun.R", "--pack")
expect(gp$status == 0L, paste("postrun packs on the line-number host -", gp$out))
GBID <- list.dirs(file.path(G, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(GBID) == 1L, "the line-number host produces one bundle")

if (length(GBID) == 1L) {
  gbdir  <- file.path(G, "wharf/from_bianca", GBID)
  gidx   <- read.table(file.path(gbdir, "CONTENTS.tsv"), sep = "\t", header = TRUE,
                       quote = "", comment.char = "", colClasses = "character")
  gwh    <- read.table(file.path(gbdir, "WITHHELD.tsv"), sep = "\t", header = TRUE,
                       quote = "", comment.char = "", colClasses = "character")
  gbytes <- all_bytes(gbdir)
  expect(length(gbytes) > 500L,
         paste("the bundle was actually read (", length(gbytes), "bytes across its files)"))
  expect_equal(length(attr(gbytes, "members")), n_on_disk(gbdir),
               paste("...and every member of it, not merely enough bytes to clear the floor --",
               "skipping ONE member keeps the byte count over 500 and leaves every",
               "\"appears NOWHERE in the bundle\" assertion below passing"))
  expect(any(rd(file.path(G, "results/summary_line.txt")) == as.raw(0xe2L)),
         paste("the fixture's line 1 really carries the multi-byte en dash (byte 0xE2), which",
               "no ASCII character produces -- the character-vs-byte trap is in the fixture"))
  expect(!("results/summary_line.txt" %in% gidx$src_path),
         "summary_line.txt is WITHHELD -- and allowlisted, so only the content gate held it")
  expect(!("results/summary_oneline.txt" %in% gidx$src_path),
         "the no-line-break file is withheld on the same rule")
  expect("results/summary_clean.txt" %in% gidx$src_path,
         paste("a clean allowlisted file DOES travel, so the index is real -- otherwise",
               "both absence claims above are satisfied by an empty frame"))
  gl  <- strsplit(gp$out, "\n", fixed = TRUE)[[1]]
  gl1 <- grep("[console only] results/summary_line.txt", gl, fixed = TRUE)
  gl2 <- grep("[console only] results/summary_oneline.txt", gl, fixed = TRUE)
  expect(length(gl1) == 1L,
         "exactly one [console only] line names results/summary_line.txt")
  expect(any(grepl("content:M1:subject_code=x2 (lines 2, 3)", gl[gl1], fixed = TRUE)),
         paste("the M1 finding names the line of EACH of its two matches, plural form --",
               "including the start-of-line one and the one after the multi-byte line"))
  expect(any(grepl("content:M2:small_count=3 (line 4)", gl[gl1], fixed = TRUE)),
         "the M2 finding names the line of its match, singular form")
  expect(length(gl2) == 1L,
         "exactly one [console only] line names results/summary_oneline.txt")
  expect(any(grepl("content:M2:small_count=2 (line 1)", gl[gl2], fixed = TRUE)),
         paste("a file with no line break at all is named on line 1 -- the -1 that gregexpr",
               "returns when it finds nothing is not counted as a line break"))
  expect(has_str(gbytes, "summary_line"),
         paste("the withheld file's NAME does travel, so the bundle bytes are searchable",
               "and are what the absence assertions below claim"))
  expect(!has_str(gbytes, "(lines 2, 3)"),
         paste("the M1 annotation -- the plural form a bare 'line 2' needle would miss --",
               "is in no file the bundle carries (I5: a line number is a pointer to the disclosure)"))
  expect(!has_str(gbytes, "(line 4)"),
         "nor is the M2 annotation for the multi-line file")
  expect(!has_str(gbytes, "(line 1)"),
         "nor is the annotation for the no-line-break file")
  expect_equal(gwh$why[gwh$path == "results/summary_line.txt"],
               paste0("the file's CONTENTS match content:M1:subject_code, content:M2:small_count (2 hit(s); ",
                      "the matched values are deliberately not quoted here -- they are the disclosure) -- ",
                      "its name is clean, which is exactly why the name gate did not catch it"),
                paste("the travelling why is today's sentence VERBATIM: any annotation, in any",
                      "spelling, added to the bundle's explanation fails this"))
  expect_equal(gwh$why[gwh$path == "results/summary_oneline.txt"],
               paste0("the file's CONTENTS match content:M2:small_count (1 hit(s); ",
                      "the matched values are deliberately not quoted here -- they are the disclosure) -- ",
                      "its name is clean, which is exactly why the name gate did not catch it"),
               "the same pin on the second withheld row, so a leak onto either row fails")
} else {
  expect(FALSE, "SKIPPED: 17 assertions did not run, because no bundle was produced")
}

## --- the planted control: the absence assertions above can fail --------------
# A host with the same withheld files plus one file that TRAVELS and carries all
# three annotation strings verbatim. If the bundle-byte search below could not
# find them, the I5 assertions above would pass over any bundle.
G2 <- new_host("pr_linenum_planted", SEED)
run_in(G2, "src/sync_check.R", "write")
wr(file.path(G2, "results/summary_line.txt"),
   paste0("an ordinary header row \u2013 \u00b5g\n",
          "SUBJ0512 was the outlier, dropped before the fit\n",
          "a second note about SUBJ0613 in the same file\n",
          "stratum B: 3 cases\n"))
wr(file.path(G2, "results/summary_oneline.txt"), "stratum B: 2 cases")
wr(file.path(G2, "results/summary_clean.txt"), "an aggregate")
# Content-clean by construction: no M1 shape (the id_list shape wants a keyword
# directly before [:=] and the space breaks it), no n+digit, and every digit is
# followed by `)`, so no digit+keyword either. Allowlisted, so it travels --
# and puts all three annotation strings into a bundle, on purpose.
wr(file.path(G2, "results/summary_probe.txt"),
   "probe (lines 2, 3)\nprobe (line 4)\nprobe (line 1)\n")

gp2 <- run_in(G2, "src/postrun.R", "--pack")
expect(gp2$status == 0L, paste("postrun packs on the planted control host -", gp2$out))
G2BID <- list.dirs(file.path(G2, "wharf/from_bianca"), recursive = FALSE, full.names = FALSE)
expect(length(G2BID) == 1L, "the planted control host produces one bundle")

if (length(G2BID) == 1L) {
  g2bytes <- all_bytes(file.path(G2, "wharf/from_bianca", G2BID))
  expect(length(g2bytes) > 500L,
         paste("the control bundle was actually read (", length(g2bytes), "bytes across its files)"))
  expect(has_str(g2bytes, "(lines 2, 3)"),
         paste("the planted PLURAL form is found by the same bundle-byte search the",
               "I5 assertion uses: that absence assertion can fail"))
  expect(has_str(g2bytes, "(line 4)"),
         "the planted line-4 form is found: that absence assertion can fail")
  expect(has_str(g2bytes, "(line 1)"),
         "the planted line-1 form is found: that absence assertion can fail")
} else {
  expect(FALSE, "SKIPPED: 4 assertions did not run, because no bundle was produced")
}

## --- the default-deny message: absent vs empty vs rules (task 93) ------------
dd_seed <- list("analysis/a.R" = "code", "src/tool.R" = "tool", "doc/r.md" = "docs",
                "results/summary_old.txt" = "old")

## absent: the file does not exist at all
HA <- new_host("pr93_absent", dd_seed)
unlink(file.path(HA, "doc", "allowlist.tsv"))
wa <- run_in(HA, "src/sync_check.R", "write")
expect(wa$status == 0L, paste("fixture: baseline written with no allowlist file -", wa$out))
wr(file.path(HA, "results/notes_freetext.txt"), "clinical notes")
pa <- run_in(HA, "src/postrun.R")
expect(pa$status == 0L, paste("postrun dry run exits 0 with an absent allowlist -", pa$out))
expect(grepl("is absent -- the file does not exist -- so nothing is admitted", pa$out, fixed = TRUE),
       "an ABSENT allowlist gets its own message -- the operator can tell the file is missing")
expect(!grepl("is empty -- it holds no rules -- so nothing is admitted", pa$out, fixed = TRUE),
       "...and it does not wear the empty-allowlist wording")

## empty: the file exists but holds no rules
HE <- new_host("pr93_empty", dd_seed)
wr(file.path(HE, "doc", "allowlist.tsv"), "# no rules yet\n")
we <- run_in(HE, "src/sync_check.R", "write")
expect(we$status == 0L, paste("fixture: baseline written with an empty allowlist -", we$out))
wr(file.path(HE, "results/notes_freetext.txt"), "clinical notes")
pe <- run_in(HE, "src/postrun.R")
expect(pe$status == 0L, paste("postrun dry run exits 0 with an empty allowlist -", pe$out))
expect(grepl("is empty -- it holds no rules -- so nothing is admitted", pe$out, fixed = TRUE),
       "an EMPTY allowlist gets its own message -- present, but holding no rules")
expect(!grepl("is absent -- the file does not exist -- so nothing is admitted", pe$out, fixed = TRUE),
       "...and it does not wear the absent-allowlist wording")

## rules: the allowlist holds rules but admits nothing for this file -- today's wording stays
HR <- new_host("pr93_rules", dd_seed)
wrh <- run_in(HR, "src/sync_check.R", "write")
expect(wrh$status == 0L, paste("fixture: baseline written with the fixture allowlist -", wrh$out))
wr(file.path(HR, "results/notes_freetext.txt"), "clinical notes")
pr <- run_in(HR, "src/postrun.R")
expect(pr$status == 0L, paste("postrun dry run exits 0 with a rules-bearing allowlist -", pr$out))
expect(grepl("no allowlist rule admits it (default-deny)", pr$out, fixed = TRUE),
       "an allowlist WITH rules keeps today's message for a file no rule admits")
