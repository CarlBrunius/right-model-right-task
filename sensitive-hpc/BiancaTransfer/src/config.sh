# =============================================================================
# src/config.sh — the shared bash module: sync.conf parsing (the bash half of a
# two-language parser pair) plus the shell-portability shims both hosts need.
#
# Sourced by move.sh. The R half is src/config.R, and the two MUST agree about
# every line of every config file -- src/tests/test_config.R parses one file with
# both and compares, key for key. That test is the ONLY thing checking it:
# preflight.R reads the config with R alone and does not re-parse it with bash.
# It claimed to until 2026-09-07; see src/config.R's header for why per-host
# re-checking is right for hashes and unnecessary here.
#
# NOT `source sync.conf`, and not `eval`. A config file that is executed is a
# config file that can run commands, and this one is copied between hosts by hand.
# It is parsed a line at a time, and the only thing a line can do is set one of a
# fixed list of names.
#
# Values land in shell variables named CFG_<key>, e.g. CFG_track_dirs. Lists are
# left as whitespace-separated strings, which is what `for x in $CFG_track_dirs`
# wants anyway.
# =============================================================================

# The recognised keys, and their defaults. Must list exactly the same names as
# .CFG_SPEC in src/config.R; test_config.R fails if the two lists diverge.
# --- shell portability ----------------------------------------------------------
# There is no one portable name for a SHA-256 command. Linux and Git-for-Windows
# have GNU `sha256sum`; macOS has neither that nor `md5sum`, but does ship
# `shasum -a 256`; `openssl dgst -sha256` is the last resort. All three print the
# digest in a different shape, so the tool is discovered ONCE and its output
# normalised in one place, rather than each call site guessing.
#
# Normalised form: 64 lowercase hex characters, no filename, no trailing space.
# The protocol's whole notion of content identity is this digest.
HASH_TOOL=""
hash_detect() {
  [ -n "$HASH_TOOL" ] && return 0
  if   command -v sha256sum >/dev/null 2>&1; then HASH_TOOL="sha256sum"
  elif command -v shasum    >/dev/null 2>&1; then HASH_TOOL="shasum"
  elif command -v openssl   >/dev/null 2>&1; then HASH_TOOL="openssl"
  else return 1
  fi
  return 0
}

# Reads stdin, prints the bare hex digest. Fails loudly rather than printing
# nothing: an empty hash would make every file compare equal to every other.
hash_stdin() {
  hash_detect || {
    echo "no sha256 tool on this host (looked for sha256sum, shasum, openssl)" >&2
    return 1; }
  case "$HASH_TOOL" in
    sha256sum) sha256sum | cut -d' ' -f1 ;;
    shasum)    shasum -a 256 | cut -d' ' -f1 ;;
    openssl)   openssl dgst -sha256 | sed 's/^.*= *//' ;;  # "SHA2-256(stdin)= <hex>"
  esac
}

# Tagged form, which is what every hash the protocol WRITES DOWN looks like. Keeping
# the tag next to the digest means a manifest is self-describing and a host handed
# one written under a different algorithm fails closed instead of concluding that
# every file differs. See src/hash_util.R for the R-side definition.
HASH_ALGO="sha256"
hash_tagged_stdin() {
  local h
  h="$(hash_stdin)" || return 1
  [ -n "$h" ] || { echo "hash_tagged_stdin: empty digest" >&2; return 1; }
  printf '%s:%s' "$HASH_ALGO" "$h"
}

# Tagged -> bare hex, refusing anything that is not THIS algorithm. Used where raw
# hex is needed (a bundle_id), so a foreign-algorithm value cannot be truncated
# into something that looks plausible.
hash_hex() {
  case "$1" in
    "$HASH_ALGO":*) printf '%s' "${1#*:}" ;;
    *) echo "not a $HASH_ALGO hash: $1 -- a baseline or bundle written under a different algorithm cannot be compared with this one" >&2
       return 1 ;;
  esac
}

SYNC_KEYS="project uppmax_user naiss_project wd_local wd_bianca
           track_dirs push_dirs sensitive_dir wharf_local wharf_bianca wharf_local_mount manifest archive_dir
           log_dir incoming_dir overrides identifiers allowlist gate_mode small_cell content_scan_max
           backup_retention_days deny_ext"
# T-02 (2026-11-27): the keys of the old per-host layout. A file that still sets
# any of them is refused as a whole, naming every retired line in file order
# (spec 5.2). The R side holds the same list in .CFG_RETIRED in src/config.R,
# and test_config.R checks that the two agree.
CFG_RETIRED="supr_user wd_name wharf_dir"  # RETIRED-OK: the refusal list itself

cfg_defaults() {
  CFG_project="unnamed"
  CFG_uppmax_user=""
  CFG_naiss_project=""
  CFG_wd_local=""
  CFG_wd_bianca=""
  CFG_track_dirs="analysis src doc results"
  CFG_push_dirs="analysis src doc"
  # A LIST, default data_raw. See the long note on sensitive_dir in src/config.R:
  # the host role keys on this, and keying it on one conventional directory name
  # was the bug. Not in CFG_SCALARS, so no {name} substitution -- same as
  # track_dirs and push_dirs.
  CFG_sensitive_dir="data_raw"
  # One wharf key per host; both default to the same word, so a host with no
  # config behaves exactly as it did under the single key (see src/config.R).
  CFG_wharf_local="wharf"
  CFG_wharf_bianca="wharf"
  # T-50: is wharf_local a mount of Bianca's wharf? See src/config.R. move.sh
  # never reads it; it is here because an unknown key is an error in both parsers.
  CFG_wharf_local_mount="no"
  CFG_manifest="doc/FILE_MANIFEST.tsv"
  CFG_archive_dir="doc/manifest_archive"
  CFG_log_dir="archive/transfer_log"
  CFG_incoming_dir="archive/review_incoming"
  CFG_overrides="doc/sensitivity_overrides.tsv"
  CFG_identifiers="doc/identifiers.tsv"
  CFG_allowlist="doc/allowlist.tsv"
  CFG_gate_mode="allowlist"
  CFG_small_cell="5"
  CFG_content_scan_max="5000000"
  CFG_backup_retention_days="90"
  CFG_deny_ext="rds rdata rda qs qza biom fastq fq bam sam cram h5 hdf5 feather parquet xlsx xls xlsm"
  CFG_SOURCE="built-in defaults"
}

# cfg_load [path]  -- returns non-zero and prints to stderr on a bad file, so the
# caller decides whether that is fatal. It always is, in move.sh.
# The scalar (text) settings -- the same set as the chr entries of .CFG_SPEC in
# src/config.R. Only these are subject to {name} substitution.
CFG_SCALARS="project uppmax_user naiss_project wd_local wd_bianca wharf_local wharf_bianca wharf_local_mount manifest
             archive_dir log_dir incoming_dir overrides identifiers allowlist gate_mode"

# {name} in any scalar setting is replaced by that setting's value. ONE pass, so a
# substituted value is not re-expanded and a reference cycle cannot exist -- it is
# impossible by construction rather than caught by detection. Order in the file
# does not matter: every key is read before any is expanded.
#
# The point is that the UPPMAX layout is written once, in a template, and a new
# project changes three lines:
#   uppmax_user   = <your UPPMAX username>
#   naiss_project = <your NAISS allocation>
#   wharf_bianca  = /proj/nobackup/{naiss_project}/wharf/{uppmax_user}/{uppmax_user}-{naiss_project}
#
# Must behave IDENTICALLY to .cfg_expand() in src/config.R. test_config.R fails if
# the two parsers disagree about any file, which is the only thing keeping a
# hand-written parser pair honest.
cfg_expand() {
  local path="$1" k v nm out rest before rv
  for k in $CFG_SCALARS; do
    eval "v=\$CFG_$k"
    case "$v" in *"{"*) ;; *) continue ;; esac
    out=""; rest="$v"
    while :; do
      case "$rest" in
        *"{"*) before="${rest%%\{*}"; rest="${rest#*\{}" ;;
        *)     out="$out$rest"; break ;;
      esac
      case "$rest" in
        *"}"*) nm="${rest%%\}*}"; rest="${rest#*\}}" ;;
        *) echo "$path: $k has an unclosed { in '$v'" >&2; return 1 ;;
      esac
      case " $CFG_SCALARS " in
        *" $nm "*) : ;;
        *) echo "$path: $k refers to {$nm}, which is not a settable text value. Available: $CFG_SCALARS" >&2
           return 1 ;;
      esac
      if [ "$nm" = "$k" ]; then
        echo "$path: $k refers to itself ({$nm})" >&2; return 1
      fi
      eval "rv=\$CFG_$nm"
      if [ -z "$rv" ]; then
        echo "$path: $k refers to {$nm} but $nm is empty. Set it, or write the value out in full -- a path with a hole in it is how a bundle ends up somewhere nobody looks." >&2
        return 1
      fi
      out="$out$before$rv"
    done
    case "$out" in
      *"{"*|*"}"*)
        echo "$path: $k still contains a brace after expansion ('$out') -- a placeholder is {lower_case_name}" >&2
        return 1 ;;
    esac
    printf -v "CFG_$k" '%s' "$out"
  done
  return 0
}

cfg_load() {
  local path="${1:-sync.conf}" lineno=0 line key val known
  cfg_defaults
  [ -f "$path" ] || return 0

  # T-02 pre-pass (spec 5.2): a file in the old per-host layout is refused as a
  # whole, naming every retired line in file order, BEFORE the main loop runs --
  # a retired line before an otherwise-fatal line must give this refusal, not
  # the later error. Comment lines are comments, not keys, and membership is the
  # test on $CFG_RETIRED, the list test_config.R pins against R's.
  # Must produce the same lines, in the same order, as read_config() in
  # src/config.R.
  local retired_rows=() rn=0 rline rkey row
  rn=0
  while IFS= read -r rline || [ -n "$rline" ]; do
    rn=$((rn + 1))
    rline="${rline%$'\r'}"
    rline="${rline#"${rline%%[![:space:]]*}"}"
    rline="${rline%"${rline##*[![:space:]]}"}"
    [ -z "$rline" ] && continue
    case "$rline" in '#'*) continue ;; esac
    case "$rline" in *=*) ;; *) continue ;; esac
    rkey="${rline%%=*}"
    rkey="${rkey%"${rkey##*[![:space:]]}"}"
    # A string holding any character outside [a-z0-9_] is not a key: it is the
    # main loop's "not a valid key name" error, not a retired line. R checks the
    # whole name with [a-z_][a-z0-9_]*; without this, "wd_name wharf_dir" would  # RETIRED-OK: names the case that matched across list elements
    # match ACROSS two elements of the list below and trip the refusal.
    case "$rkey" in
      *[!a-z0-9_]*) continue ;;
    esac
    case "$rkey" in
      [a-z_]*) : ;;
      *) continue ;;
    esac
    case " $CFG_RETIRED " in
      *" $rkey "*)
        row="  line $rn: '$rkey'"
        if [ "$rkey" = "supr_user" ]; then row="$row (now uppmax_user)"; fi  # RETIRED-OK: the renamed-key hint
        retired_rows+=("$row")
        ;;
    esac
  done < "$path"
  if [ "${#retired_rows[@]}" -gt 0 ]; then
    { echo "$path: this sync.conf uses the old per-host layout. Retired settings:"
      printf '%s\n' "${retired_rows[@]}"
      echo "Replace the whole file with the shared copy (during the migration it waits in the project root as sync.conf.new). Do not fix these lines by hand: wharf_dir and wd_name each became two keys, one per host, and only the shared copy says which value is which host's."  # RETIRED-OK: the refusal names the retired keys by design
    } >&2
    return 1
  fi

  # Read as bytes and strip CR: this file crosses hosts, and one of them writes
  # CRLF. A trailing 0x0D would end up inside a directory name.
  while IFS= read -r line || [ -n "$line" ]; do
    lineno=$((lineno + 1))
    line="${line%$'\r'}"
    # trim leading and trailing blanks
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [ -z "$line" ] && continue
    case "$line" in '#'*) continue ;; esac
    case "$line" in
      *=*) : ;;
      *) echo "$path:$lineno: not a comment and not 'key = value': '$line'" >&2; return 1 ;;
    esac
    key="${line%%=*}"; val="${line#*=}"
    key="${key%"${key##*[![:space:]]}"}"
    val="${val#"${val%%[![:space:]]*}"}"
    val="${val%"${val##*[![:space:]]}"}"
    case "$key" in
      [a-z_]*) : ;;
      *) echo "$path:$lineno: '$key' is not a valid key name" >&2; return 1 ;;
    esac
    known=0
    for k in $SYNC_KEYS; do [ "$k" = "$key" ] && known=1; done
    if [ "$known" -ne 1 ]; then
      echo "$path:$lineno: unknown setting '$key' (known: $(echo $SYNC_KEYS))" >&2
      return 1
    fi
    # List-valued settings are canonicalised to single-space separation, so that
    # the two parsers STORE the same bytes and not merely the same meaning. R
    # splits a list into a vector and rejoins it; bash would otherwise keep the
    # tabs and runs of spaces exactly as typed. Both behave identically on use --
    # `for d in $CFG_track_dirs` word-splits either form -- but the raw strings
    # end up in BUNDLE_META and in the fingerprint the receiver compares, and two
    # hosts disagreeing there would look like a configuration mismatch when it is
    # only whitespace. Caught by src/tests/test_config.R, which compares the
    # stored values rather than trusting that they mean the same thing.
    # THE LIST-TYPED KEYS, and this is the THIRD hand-maintained key list in this
    # file (SYNC_KEYS and CFG_SCALARS are the others). It must hold exactly the
    # `type = "list"` entries of .CFG_SPEC in src/config.R. sensitive_dir was
    # added on 2026-09-04 when it became a list -- and was missed here first,
    # which the agreement test caught: bash stored "a  b\tc" where R stored
    # "a b c", so the dumped values differed even though word-splitting made them
    # behave identically at every use site.
    case "$key" in
      track_dirs|push_dirs|sensitive_dir|deny_ext)
        val="$(printf '%s' "$val" | tr -s '[:space:]' ' ')"
        val="${val#"${val%%[![:space:]]*}"}"
        val="${val%"${val##*[![:space:]]}"}"
        ;;
    esac
    # printf -v assigns to a computed NAME without evaluating the VALUE, so a
    # value can contain anything at all and it is still only ever data.
    printf -v "CFG_$key" '%s' "$val"
  done < "$path"
  CFG_SOURCE="$path"
  cfg_expand "$path" || return 1

  case "$CFG_gate_mode" in review|allowlist) : ;;
    *) echo "$path: gate_mode must be 'review' or 'allowlist', got '$CFG_gate_mode'" >&2; return 1 ;;
  esac
  case "$CFG_wharf_local_mount" in no|yes) : ;;
    *) echo "$path: wharf_local_mount must be 'no' or 'yes', got '$CFG_wharf_local_mount'" >&2; return 1 ;;
  esac
  case "$CFG_small_cell" in ''|*[!0-9]*)
    echo "$path: small_cell must be an integer, got '$CFG_small_cell'" >&2; return 1 ;;
  esac
  case "$CFG_content_scan_max" in ''|*[!0-9]*)
    echo "$path: content_scan_max must be an integer" >&2; return 1 ;;
  esac
  # Omitting a key falls back to its default; setting it to nothing sets it to the
  # empty string, which is different and almost always wrong. Same rule as
  # src/config.R -- only the four identity labels may be empty.
  local k kv
  for k in $CFG_SCALARS; do
    case " uppmax_user naiss_project wd_local wd_bianca " in *" $k "*) continue ;; esac
    eval "kv=\$CFG_$k"
    if [ -z "$kv" ]; then
      echo "$path: $k is set to nothing. To take the built-in default, REMOVE the line -- an empty value is a value, and for a path it is one that silently matches nothing." >&2
      return 1
    fi
  done

  # manifest and archive_dir must be RELATIVE to the project root: they are
  # excluded from the tracked set by relative path (src/sync_check.R), so an
  # absolute value would stop matching that exclusion. The wharf keys and the rest
  # MAY be absolute -- on Bianca wharf_bianca has to be. Same rule as src/config.R.
  local p
  for p in "$CFG_manifest" "$CFG_archive_dir"; do
    case "$p" in
      /*|[A-Za-z]:/*|[A-Za-z]:\\*)
        echo "$path: manifest and archive_dir must be relative to the project root, got '$p'" >&2
        return 1 ;;
    esac
  done

  # push_dirs must be a subset of track_dirs -- see src/config.R for why.
  for d in $CFG_push_dirs; do
    local ok=0
    for t in $CFG_track_dirs; do [ "$d" = "$t" ] && ok=1; done
    if [ "$ok" -ne 1 ]; then
      echo "$path: push_dirs contains '$d', which is not in track_dirs" >&2; return 1
    fi
  done
  for d in $CFG_track_dirs $CFG_push_dirs; do
    case "$d" in */*)
      echo "$path: track_dirs/push_dirs must be top-level names, got '$d'" >&2; return 1 ;;
    esac
  done
  # sensitive_dir is a LIST: every entry must sit outside the tracked tree, not
  # just the first. Checking one element would look configured and validate
  # nothing -- see src/config.R for the matching check.
  if [ -z "$CFG_sensitive_dir" ]; then
    echo "$path: sensitive_dir is empty -- no tree would be treated as sensitive, and this host would silently demote itself to a consumer. To take the built-in default, remove the line" >&2
    return 1
  fi
  for s in $CFG_sensitive_dir; do
    for t in $CFG_track_dirs; do
      if [ "$t" = "$s" ]; then
        echo "$path: sensitive_dir names a tracked directory '$s' -- a sensitive tree must sit outside the tracked tree" >&2
        return 1
      fi
    done
  done
  return 0
}

# The settings both hosts must agree on. Byte-identical to config_fingerprint()
# in src/config.R -- a bundle carries the sender's, the receiver compares.
cfg_fingerprint() {
  printf 'track_dirs=%s push_dirs=%s small_cell=%s' \
    "$(echo $CFG_track_dirs | tr ' ' ',')" \
    "$(echo $CFG_push_dirs  | tr ' ' ',')" \
    "$CFG_small_cell"
}
