# =============================================================================
# src/tests/test_wharf_mount.R — a mounted wharf (T-50, decision D34).
#
# With wharf_local_mount = yes the workstation packs straight into Bianca's wharf
# and stages straight out of it, so neither leg is carried by hand. The failure
# this file guards is a quiet one: when the mount has dropped, the mount point is
# an ordinary empty local directory, every write into it succeeds, and the bundle
# never reaches Bianca. So the load-bearing assertions are the REFUSALS on a dead
# mount, and each has a control beside it showing the same tool on the same tree
# doing the ordinary thing.
#
# A "live mount" here is any writable directory on a different filesystem from
# the fixture trees -- /dev/shm on Linux. Where there is none (macOS, Windows),
# the live half announces that it was skipped; the dead half needs nothing and
# always runs.
# =============================================================================

PROJ    <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
RSCRIPT <- file.path(R.home("bin"),
                     if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
TOOLS   <- c("config.R", "config.sh", "hash_util.R", "manifest_io.R", "sync_check.R",
             "name_gate.R", "bundle_util.R", "overrides.R", "pack_transfer.R",
             "postrun.R", "stage_review.R", "preflight.R", "move.sh")

M <- new.env(parent = globalenv())
sys.source(file.path(PROJ, "src", "config.R"), envir = M)

sh <- function(...) {
  a   <- c(...)
  out <- suppressWarnings(system2(a[1], shQuote(a[-1]), stdout = TRUE, stderr = TRUE))
  st  <- attr(out, "status"); if (is.null(st)) st <- 0L
  list(status = as.integer(st), out = paste(out, collapse = "\n"))
}
inR <- function(root, ...) { owd <- getwd(); on.exit(setwd(owd)); setwd(root); sh(RSCRIPT, ...) }
wr  <- function(p, v) { dir.create(dirname(p), recursive = TRUE, showWarnings = FALSE)
                        writeBin(if (is.raw(v)) v else charToRaw(v), p) }
rd  <- function(p) if (file.exists(p)) readBin(p, "raw", file.info(p)$size) else NULL
conf <- function(root, wharf, mount) wr(file.path(root, "sync.conf"), paste0(
  "wharf_local = ", wharf, "\n",
  "wharf_bianca = ", wharf, "\n",
  "wharf_local_mount = ", mount, "\n"))
host <- function(nm, files) {
  r <- make_fake_tree(file.path(tempdir(), nm), files)
  for (f in TOOLS) file.copy(file.path(PROJ, "src", f), file.path(r, "src", f), overwrite = TRUE)
  # The FIXTURE's shapes and rules, not this project's -- see src/tests/fixtures/.
  file.copy(file.path(PROJ, "src", "tests", "fixtures", "identifiers.tsv"),
            file.path(r, "doc", "identifiers.tsv"), overwrite = TRUE)
  file.copy(file.path(PROJ, "src", "tests", "fixtures", "allowlist.tsv"),
            file.path(r, "doc", "allowlist.tsv"), overwrite = TRUE)
  r
}
# A Bianca that authored epoch 1 and a workstation that holds it, plus one new
# file on the workstation to push. Both read the same sync.conf, as on the real
# pair: Bianca reads wharf_bianca, the workstation wharf_local.
pair <- function(nm, wharf, mount) {
  B <- host(paste0(nm, "_bianca"), SEED)
  L <- host(paste0(nm, "_local"),  SEED)
  demote_to_consumer(L)
  unlink(file.path(L, "results"), recursive = TRUE)
  conf(B, wharf, mount); conf(L, wharf, mount)
  r <- inR(B, "src/sync_check.R", "write")
  expect(r$status == 0L, paste(nm, "fixture: Bianca writes epoch 1 -", r$out))
  file.copy(file.path(B, "doc/FILE_MANIFEST.tsv"), file.path(L, "doc/FILE_MANIFEST.tsv"))
  wr(file.path(L, "analysis/new.R"), "pushed through the wharf\n")
  list(B = B, L = L)
}
SEED <- list("analysis/pipeline.R" = "step one\n", "src/util.R" = "util\n",
             "doc/readme.md" = "docs\n", "results/summary_v1.txt" = "bianca made this\n")

## --- 1. the df -P parse, on lines as each OS prints them; no df needed -------
p <- M$.df_parse("tmpfs 8216140 16 8216124 1% /dev/shm")
expect_equal(p$mount, "/dev/shm", "GNU df -P: the mount point is what follows the capacity")
expect_equal(p$source, "tmpfs", "and the source is the first column")
p <- M$.df_parse("proc 0 0 0 - /proc")
expect_equal(p$mount, "/proc", "a pseudo filesystem's '-' capacity still parses")
p <- M$.df_parse(paste("hackuser@bianca-sftp.uppmax.uu.se:naiss0000-0-0000/hackuser",
                       "2097152 1024 2096128 1% /Users/hackuser/bianca wharf"))
expect_equal(p$source, "hackuser@bianca-sftp.uppmax.uu.se:naiss0000-0-0000/hackuser",
             "an sshfs source keeps its user, host and remote path, so preflight can show it")
expect_equal(p$mount, "/Users/hackuser/bianca wharf", "and a mount point with a space survives")
expect(is.null(M$.df_parse("Filesystem 1024-blocks Used Available Capacity Mounted on")),
       "df's header line is not mistaken for a filesystem")

## --- 2. the Windows volume, as a string; no Windows needed --------------------
expect_equal(M$.win_volume("C:/Users/x/proj"), "C:", "a drive-letter path is on its drive")
expect_equal(M$.win_volume("x:\\wharf"), "X:", "either slash, either case")
expect_equal(M$.win_volume("//sshfs/hackuser@bianca-sftp/x"), "//sshfs/hackuser@bianca-sftp",
             "a UNC path (sshfs-win's \\\\sshfs\\...) is on its server and share")
expect(is.na(M$.win_volume("/home/x")), "a POSIX path has no Windows volume")

## --- 3. a directory beside the project is NOT a mount ------------------------
# This is the whole failure: an unmounted mount point exists, is writable, and is
# on the project's own disk.
dead <- file.path(tempdir(), "wm_mountpoint_unmounted")
dir.create(dead, showWarnings = FALSE)
st <- M$wharf_mount_state(dead, root = tempdir())
expect_equal(st$state, "down", paste("an existing, writable, empty mount point with nothing mounted is DOWN -", st$detail))
st <- M$wharf_mount_state(file.path(tempdir(), "wm_no_such_dir"), root = tempdir())
expect_equal(st$state, "down", "a mount point that does not exist is DOWN")
expect(grepl("does not exist", st$detail, fixed = TRUE), "and says so")

## --- 4. config: both parsers know the key; tested in test_config.R ------------
wm_bad <- file.path(tempdir(), "wm_bad.conf")
writeBin(charToRaw("wharf_local_mount = maybe\n"), wm_bad)
expect_error(M$read_config(wm_bad), "R refuses a wharf_local_mount that is neither no nor yes")
expect_equal(M$read_config(file.path(tempdir(), "wm_absent.conf"))$wharf_local_mount, "no",
             "the default is no: a host with no config carries by hand, as before")

## --- 5. a DEAD mount: --pack refuses, and writes nothing into the mount point --
P <- pair("wm_dead", dead, "yes")
d <- inR(P$L, "src/pack_transfer.R")
expect(d$status == 0L, paste("the dry run still runs on a dead mount -- seeing the payload needs no mount -", d$out))
expect(grepl("NOTE: wharf_local_mount = yes", d$out, fixed = TRUE) &&
       grepl("--pack will HALT until it is", d$out, fixed = TRUE),
       paste("...and says the mount is down and --pack will refuse -", d$out))
k <- inR(P$L, "src/pack_transfer.R", "--pack")
expect(k$status != 0L, "--pack on a dead mount exits non-zero")
expect(grepl("HALT: wharf_local_mount = yes in sync.conf, but the wharf is not mounted", k$out, fixed = TRUE),
       paste("...with a HALT that names the mount -", k$out))
# NEG-OK: the control is section 6 below -- the same pair with mount = no creates
# exactly this directory, so its absence here is the refusal and not a wrong path.
expect(!dir.exists(file.path(dead, "to_bianca")),
       "and NOTHING was written into the unmounted mount point -- the bundle that would never have reached Bianca")

## --- 6. control: the same pair with mount = no packs into that directory -------
conf(P$L, dead, "no")
c6 <- inR(P$L, "src/pack_transfer.R", "--pack")
expect(c6$status == 0L, paste("CONTROL: with wharf_local_mount = no the same tree packs -", c6$out))
ids <- list.files(file.path(dead, "to_bianca"), all.files = TRUE, no.. = TRUE)
expect_equal(length(ids), 1L, "CONTROL: exactly one entry in to_bianca/")
expect(length(ids) == 1L && !startsWith(ids, ".partial-"),
       paste("...and it is the bundle under its own id, not a .partial- leftover -", paste(ids, collapse = ", ")))
expect(grepl("CARRY IT ACROSS", c6$out, fixed = TRUE),
       "CONTROL: and it tells the operator to carry it, as before")

## --- 7. a leftover .partial- directory is named for what it is ----------------
unlink(file.path(dead, "to_bianca"), recursive = TRUE)
dir.create(file.path(dead, "to_bianca", ".partial-0123456789ab"), recursive = TRUE)
k7 <- inR(P$L, "src/pack_transfer.R", "--pack")
expect(k7$status != 0L, "a pack with an unfinished one in the way refuses")
expect(grepl("an unfinished pack left", k7$out, fixed = TRUE) &&
       grepl(".partial-0123456789ab", k7$out, fixed = TRUE),
       paste("...and names the leftover as an unfinished pack, not as a bundle to place -", k7$out))
unlink(file.path(dead, "to_bianca"), recursive = TRUE)

## --- 8. stage_review on a dead mount refuses with the mount, not "carry" --------
conf(P$L, dead, "yes")
s8 <- inR(P$L, "src/stage_review.R")
expect(s8$status != 0L, "stage_review on a dead mount exits non-zero")
expect(grepl("the wharf is not mounted", s8$out, fixed = TRUE),
       paste("...naming the mount -", s8$out))
expect(!grepl("Bring a review bundle here first", s8$out, fixed = TRUE),
       "...and NOT telling the operator to carry a bundle, which is the wrong fix for a dropped mount")
conf(P$L, dead, "no")
c8 <- inR(P$L, "src/stage_review.R")
expect(c8$status != 0L && grepl("Bring a review bundle here first", c8$out, fixed = TRUE),
       paste("CONTROL: with mount = no, the same empty wharf gets the carry advice, as before -", c8$out))

## --- 9. preflight: a FAIL line only when a mount is declared ------------------
conf(P$L, dead, "yes")
f9 <- inR(P$L, "src/preflight.R")
expect(grepl("FAIL +wharf local mount +NOT mounted", f9$out),
       paste("preflight FAILs a declared mount that is down -", f9$out))
conf(P$L, dead, "no")
n9 <- inR(P$L, "src/preflight.R")
expect(grepl("wharf writable", n9$out, fixed = TRUE),
       "CONTROL: preflight ran its wharf checks with mount = no")
expect(!grepl("wharf local mount", n9$out, fixed = TRUE),
       "...and printed no mount line at all, so every existing screen and count is unchanged")
unlink(dead, recursive = TRUE)

## --- 10. a LIVE mount: the whole exchange with nothing carried ----------------
# Any writable directory on a filesystem other than the fixtures' stands in for
# the sshfs mount: what the tools check is exactly "a different filesystem".
LIVE <- NULL
for (cand in c("/dev/shm")) {
  if (dir.exists(cand) && file.access(cand, 2L) == 0L &&
      identical(M$wharf_mount_state(cand, root = tempdir())$state, "live")) { LIVE <- cand; break }
}
BASH <- find_bash()   # the inbound leg ends in move.sh, which needs bash 4

if (is.null(LIVE) || is.null(BASH)) {
  cat("\n  !! SKIPPED — the live-mount exchange: no writable directory on a second",
      "filesystem here (/dev/shm on Linux), or no bash 4. The dead-mount refusals",
      "above did run.\n")
} else {
  W <- file.path(LIVE, paste0("bt_wharf_mount_test_", Sys.getpid()))
  unlink(W, recursive = TRUE)
  dir.create(W)
  Q <- pair("wm_live", W, "yes")
  B <- Q$B; L <- Q$L

  # inbound: the workstation packs, and the bundle is ALREADY in Bianca's wharf
  k <- inR(L, "src/pack_transfer.R", "--pack")
  expect(k$status == 0L, paste("--pack on a live mount succeeds -", k$out))
  # The source name is the host's: tmpfs natively, shm in a Docker container.
  expect(grepl("wharf mount live: \\S+ mounted on ", k$out),
         paste("...says the mount is live and what it is -", k$out))
  expect(grepl("ALREADY IN BIANCA'S WHARF", k$out, fixed = TRUE),
         "...and that the bundle is already in Bianca's wharf")
  expect(!grepl("CARRY IT ACROSS", k$out, fixed = TRUE),
         "...and does NOT tell the operator to upload it as well")
  ins <- list.files(file.path(W, "to_bianca"), all.files = TRUE, no.. = TRUE)
  expect_equal(length(ins), 1L, "one entry in the shared to_bianca/, and no .partial- beside it")
  expect(length(ins) == 1L && !startsWith(ins, ".partial-"), "it is the bundle, renamed")

  # Bianca places it from the SAME directory -- no copy in between
  m <- sh(BASH, file.path(W, "to_bianca", ins[1], "move.sh"), paste0("--root=", B), "--apply")
  expect(m$status == 0L, paste("Bianca places the bundle straight from the mounted wharf -", m$out))
  expect(identical(rd(file.path(B, "analysis/new.R")), charToRaw("pushed through the wharf\n")),
         "the new file arrived on Bianca with nothing carried")

  # outbound: Bianca packs a review bundle, and the workstation stages it in place
  wr(file.path(B, "results/summary_v2.txt"), "new result\n")
  q <- inR(B, "src/postrun.R", "--pack")
  expect(q$status == 0L, paste("Bianca packs a review bundle into the same wharf -", q$out))
  expect(grepl("Packing it was the release", q$out, fixed = TRUE),
         paste("...and postrun says that, under a mount, packing WAS the release -", q$out))
  s <- inR(L, "src/stage_review.R", "--apply")
  expect(s$status == 0L, paste("the workstation stages it straight out of the mount -", s$out))
  expect(identical(rd(file.path(L, "results/summary_v2.txt")), charToRaw("new result\n")),
         "the result arrived on the workstation with nothing carried")
  unlink(W, recursive = TRUE)
}
