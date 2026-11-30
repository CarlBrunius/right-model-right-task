# =============================================================================
# src/bundle_util.R — the bits both bundlers need. Spec §4 (wharf layout), §5.
#
# REQUIRES src/hash_util.R (c_order) to be sourced first.
#
# pack_transfer.R (outbound to Bianca) and postrun.R (outbound to local) build
# structurally identical bundles in opposite directions. The flat-name encoding
# and the LF writer were duplicated between them for exactly one commit; both are
# small enough to copy and subtle enough to diverge, and a collision rule that
# differs between the two ends is the kind of defect that only shows up on the
# one tree that happens to trigger it.
# =============================================================================

if (!exists("c_order")) {
  stop("src/bundle_util.R requires src/hash_util.R — source('src/hash_util.R') first")
}

# Every control file in every bundle is written with EXPLICIT LF bytes, never
# through a text connection. On Windows "wt" translates \n to CRLF, and these
# files are parsed on the other host — by move.sh's shell parser or by R on Linux.
# (src/manifest_io.R learned this the expensive way; see its header.)
write_lf <- function(lines, path) {
  writeBin(charToRaw(paste0(paste(lines, collapse = "\n"), "\n")), path)
  invisible(path)
}

# A TSV control file: header row, then rows, LF-terminated.
write_tsv_lf <- function(df, path) {
  write_lf(c(paste(names(df), collapse = "\t"),
             if (nrow(df)) apply(df, 1L, paste, collapse = "\t") else character(0)),
           path)
}

# Flat, path-encoded payload names.
#
# Flat names are LABELS ONLY — the receiver resolves the real destination from the
# bundle's control file, never by decoding the name. The encoding is still done
# properly because a listing of the wharf shows these, and an unreadable bundle is
# an unauditable one.
#
# "/" -> "__" is not injective: a/b__c.R and a__b/c.R both encode to a__b__c.R.
# Collisions get a short content-hash suffix, resolved in C-locale order so the
# same tree always produces the same bundle.
flat_names <- function(paths, hashes, halt = stop) {
  enc <- gsub("/", "__", paths, fixed = TRUE)
  dup <- enc %in% enc[duplicated(enc)]
  # hash_hex() and NOT a plain substr(): the hashes arrive TAGGED, so substr(h,1,8)
  # was "sha256:" plus ONE hex digit -- it disambiguated on 1/16 rather than
  # 1/16^8, and it put a COLON into a filename, which is illegal on Windows and
  # ugly in the wharf listing this encoding exists to keep readable. This is an
  # IDENTITY, not prose, so it takes hash_hex()'s halt on a foreign algorithm
  # rather than hash_short()'s graceful degradation.
  if (any(dup)) enc[dup] <- paste0(enc[dup], "__h", substr(hash_hex(hashes[dup]), 1L, 8L))
  if (anyDuplicated(enc))    # two identical paths, or an 8-hex collision
    halt("could not make payload names unique: ", paste(enc[duplicated(enc)], collapse = ", "))
  enc
}

# bundle_id = first 12 hex of the sha256 of the bundle's own index file, as written.
# hash_hex() strips the algorithm tag and REFUSES an untagged or foreign-algorithm
# value, so a hash from another algorithm cannot be truncated into a plausible id.
# Content-derived and clock-free, so a re-pack of the same change set produces the
# same id and a resumed placement is idempotent (spec §4).
bundle_id_of <- function(index_lines) {
  substr(hash_hex(hash_of_raw(charToRaw(paste0(paste(index_lines, collapse = "\n"), "\n")))),
         1L, 12L)
}

# T-02: the hash of the sync.conf the sender packed from, recorded in BUNDLE_META
# so the receiver can WARN when the two hosts' copies have drifted apart. The two
# hosts are meant to hold the same file; a difference is a sign, never a halt, and
# the WARN carries no direction (spec 5.5). A sender without a sync.conf records
# the literal "absent" (not an error): the shared file is a recent one, and the
# receiver may legitimately have none too, in which case the two sides agree.
config_file_hash <- function(path = CONFIG_FILE) {
  if (file.exists(path)) content_hash(path, "text") else "absent"
}
