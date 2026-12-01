#!/usr/bin/env bash
# =============================================================================
# src/move.sh -- the INBOUND PLACER.  Spec sec 8 (atomic primitive), sec 9, I9/I10/I13.
#
# Places one wharf bundle (local -> Bianca) into the tracked tree, atomically,
# journaled and resume-aware.  This is the only component in the whole protocol
# that WRITES INTO THE TRACKED TREE, so every step is guarded explicitly and the
# default posture is a dry run.
#
# USAGE (from the PROJECT ROOT on Bianca -- the dir holding analysis/ src/ doc/):
#   bash src/move.sh                                         # DRY RUN: validate + plan
#   bash src/move.sh --apply                                 # place
#
# The installed copy finds the bundle itself: spec sec 4 allows exactly one in
# flight, so there is nothing to name.  The bundle's own copy still works, and is
# what a receiver with no installed placer yet must use:
#   bash wharf/to_bianca/<bundle_id>/move.sh                 # DRY RUN: validate + plan
#   bash wharf/to_bianca/<bundle_id>/move.sh --apply         # place
#
# Either form takes:
#   --apply --force=analysis/x.R                             # discard ONE drifted dest
#   --root=/path/to/project                                  # when cwd is not the root
#   --inbound=<dir>                                          # name the bundle explicitly
#
# Re-running after a crash is safe and is the intended recovery: placement is
# keyed to the content-derived bundle_id, every step is idempotent, and a file
# already correctly in place is ALREADY-PLACED, never DRIFT.
#
# A transfer.sif in the bundle (pack_transfer.R --with-sif) is hash-checked
# against BUNDLE_META and installed as log_dir/transfer.sif, replacing the last.
#
# EXIT STATUS
#   0  full success: everything committed, baseline installed, wharf subdir gone, and
#      the tree check found the tree matching the baseline
#   1  HALT during validation -- NOTHING was changed
#   2  acted, but incomplete (drift/conflict skipped).  The baseline was NOT
#      installed and the bundle stays in the wharf; resolve and re-run.
#   3  HALT during the act phase.  Partial by definition; re-run to converge.
#   4  INTERNAL ERROR -- an unguarded command failed under `set -e`.  This is a
#      bug in move.sh or a broken host tool, never a refusal; the message names
#      the line and the command.
#   5  placed in full and baseline installed, but the tree check after it found the
#      tree does not match the new baseline (DIFFER / fatal MISSING / DENYLIST).
#      Not a HALT; nothing to re-run.
#
# WHY THIS IS BASH AND NOT R
# The bundle routinely CONTAINS src/hash_util.R, src/manifest_io.R and this very
# file.  A placer written in R would have to source the files it is in the middle
# of replacing.  This script therefore depends on nothing from the tree it edits:
# POSIX sh utilities plus a sha256 tool (sha256sum / shasum -a 256 / openssl,
# discovered by config.sh), and bash 4 for associative arrays.
#
# HASHING -- must agree BYTE FOR BYTE with src/hash_util.R (spec sec 5).
# Since 2026-09-02 there is ONE rule for both modes: sha256 of the file's raw
# bytes, tagged "sha256:<hex>". No filter, so there is nothing in the pipeline for
# the two platforms to disagree about -- which they did: GNU sed on Windows strips
# both CRs from "x\r\r\n" because the C runtime translates before the regex runs.
# Line endings are settled on disk instead, by .gitattributes.
# LC_ALL=C is exported below so `tr` is byte-oriented and `sort` is C-locale --
# the same collation R gets from method = "radix".  Without it the two hosts
# order the manifest differently and every content_hash disagrees (I8).
#
# NO NAME GATE HERE, DELIBERATELY.  Spec sec 13's M1/M2 gate stops identifiers
# from being WRITTEN DOWN somewhere they can leak.  This is the inbound leg: the
# receiver is the secure host, so a name arriving here is not a disclosure.  The
# sender already gated the whole bundle (src/name_gate.R, called by
# pack_transfer.R).  Re-implementing those regexes in bash would create a second
# copy of a security rule that can silently drift from the first.
# =============================================================================

set -euo pipefail
export LC_ALL=C

if [ -z "${BASH_VERSINFO:-}" ] || [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
  echo "move.sh needs bash 4+ (associative arrays); this is ${BASH_VERSION:-unknown}" >&2
  exit 1
fi

# Layout comes from sync.conf, via the parser that src/config.R is tested against
# key-for-key. Hardcoding it here would mean a second project edits this file --
# and this file is the one that writes the tracked tree.
#
# The config is looked for beside this script first (the bundle carries neither,
# so this is the project root's copy) and then in the root itself. An absent
# sync.conf is not an error: cfg_load falls back to the built-in defaults, and the
# run prints which of the two is in force. Do not rely on that in a real project --
# the defaults are a starting layout, not your project's.
_SELF_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TOOLDIR_SH=""
for _c in "$_SELF_DIR/config.sh" "$_SELF_DIR/../../../src/config.sh" "src/config.sh" "./config.sh"; do
  if [ -f "$_c" ]; then . "$_c"; TOOLDIR_SH="$(cd -- "$(dirname -- "$_c")" && pwd)"; break; fi
done
if ! declare -F cfg_load >/dev/null 2>&1; then
  echo "move.sh: cannot find src/config.sh (looked beside this script and in src/)" >&2
  exit 1
fi

# PUSH_DIRS: local authors these (spec sec 2). results/ is Bianca-owned and travels
# the OTHER way, through postrun. A bundle claiming to place into a non-push dir is
# a bug or tampering, so it is refused rather than trusted.
CONTROL_FILES="move.sh PLACEMENT.tsv TOMBSTONES.tsv BUNDLE_META.tsv MANIFEST_CANDIDATE.tsv"
MARGIN_BYTES=$((64 * 1024 * 1024))

# --- plumbing ----------------------------------------------------------------

APPLY=0; FORCE_LIST=""; SKIP_QUOTA=0
ROOT=""; INBOUND=""
# Set by retire_bundle() and read by the closing summary. Initialised HERE and not
# there because `set -u` is on: a summary that read an unset variable would abort
# the run after a successful placement, which is the worst possible moment.
TB_RETIRED=0
# T-16: the full-tree check that runs after a completed placement. TV_FATAL is set
# by tree_verify() (0 clean, 1 not) and decides the exit status; TV_DIR is its
# scratch dir, removed by cleanup(). Initialised here, not in the function, for
# the same set -u reason that keeps TB_RETIRED here: the exit trap and the closing
# exit read them, and an unset variable there would abort after a successful run.
TV_FATAL=0
TV_DIR=""
BUNDLE_ID=""; JDIR=""; JOURNAL=""; BACKUP_DIR=""
FSYNC_MODE="none"
PHASE="A"
CLEANED=0
ACCEPT_NEW_PLACER=0
PURGE_MODE=""
LOCK_DIR=""; LOCK_HELD=0
# in-flight promote, for the trap
IF_DEST=""; IF_BACKUP=""; IF_OLD=""; IF_NEW=""; IF_MODE=""

# Length of a possibly-never-assigned array. `${#a[@]}` on one is an unbound
# variable under set -u, and empty is the ordinary case here (no tombstones yet,
# no journal yet) -- so the guard belongs in one place rather than at each site.
alen() { eval "[ -n \"\${$1[*]+x}\" ] && printf '%s' \"\${#$1[@]}\" || printf 0"; }

say()  { printf '%s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }

halt() {
  printf '\nHALT: %s\n' "$*" >&2
  if [ "$PHASE" = "A" ]; then
    printf 'Nothing was changed.\n' >&2
    exit 1
  fi
  printf 'This was during the ACT phase, so the placement is partial.\n' >&2
  printf 'Re-run the same command to converge -- committed files are skipped.\n' >&2
  exit 3
}

# The help IS this file's header, printed as a fixed line range -- so the range
# and the header have to be kept in step by hand. The end of the EXIT STATUS block
# is the boundary: everything an operator needs, nothing about why this is bash.
# test_move_sh.R asserts it, because before that test the range had already come
# to stop one line into the hashing paragraph, mid-sentence, unnoticed.
usage() { sed -n '3,44p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

# --- resolving a configured path ------------------------------------------------
# Measured on Bianca 2026-09-02: the project root and the wharf are on DIFFERENT
# filesystems and neither contains the other --
#   root   /proj/<project>/<user-chosen dir>/
#   wharf  /proj/nobackup/<project>/wharf/<user>/<user>-<project>/
# so wharf_bianca cannot be expressed relative to the root without "..", which the
# containment rule (I13) refuses on purpose. A configured path is therefore either
# absolute, and used as given, or relative, and joined to $ROOT.
#
# Containment is unchanged in substance: the inbound bundle must sit under the
# CONFIGURED wharf. Only the prefix it is checked against moves.
cfg_abs() {
  case "$1" in
    /*)                 printf '%s' "$1" ;;   # POSIX absolute
    [A-Za-z]:/*|[A-Za-z]:\\*) printf '%s' "$1" ;;   # Windows drive, for the test suite
    *)                  printf '%s/%s' "$ROOT" "$1" ;;
  esac
}

# --- mutual exclusion ---------------------------------------------------------
# The documented recovery for an interrupted placement is "re-run it", so a second
# process arriving while the first is still alive is not an exotic case -- it is
# what a dropped ThinLinc session or a sleeping laptop invites. Two placers on one
# tree interleave their journals and can each see the other's temp files.
#
# mkdir(2), not flock: mkdir is atomically exclusive on every POSIX filesystem,
# including the parallel ones an HPC site actually runs (Lustre, GPFS), where
# flock is unreliable or unavailable. The lock is a DIRECTORY whose presence is
# the lock and whose contents say who holds it.
lock_acquire() {
  LOCK_DIR="$LOG_ABS/.placer.lock"
  mkdir -p -- "$(dirname -- "$LOCK_DIR")" 2>/dev/null || true
  if mkdir -- "$LOCK_DIR" 2>/dev/null; then
    LOCK_HELD=1
    printf 'pid\t%s\nhost\t%s\nstarted\t%s\nbundle\t%s\n' \
      "$$" "$(uname -n 2>/dev/null || echo unknown)" \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${BUNDLE_ID:-unknown}" > "$LOCK_DIR/owner" 2>/dev/null || true
    return 0
  fi
  # Held. If the holder was on THIS host and its process is gone, it died without
  # cleaning up; breaking the lock is then correct and is announced. A holder on
  # another host cannot be probed, so it is never broken silently.
  local opid ohost me
  opid="$(awk -F'\t' '$1=="pid"{print $2}'  "$LOCK_DIR/owner" 2>/dev/null || true)"
  ohost="$(awk -F'\t' '$1=="host"{print $2}' "$LOCK_DIR/owner" 2>/dev/null || true)"
  me="$(uname -n 2>/dev/null || echo unknown)"
  if [ -n "$opid" ] && [ "$ohost" = "$me" ] && ! kill -0 "$opid" 2>/dev/null; then
    warn "breaking a stale lock left by pid $opid on this host (the process is gone)"
    rm -rf -- "$LOCK_DIR"
    mkdir -- "$LOCK_DIR" 2>/dev/null || halt "could not take the lock at $LOCK_DIR"
    LOCK_HELD=1
    printf 'pid\t%s\nhost\t%s\nstarted\t%s\nbundle\t%s\n' \
      "$$" "$me" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${BUNDLE_ID:-unknown}" > "$LOCK_DIR/owner" 2>/dev/null || true
    return 0
  fi
  halt "another placer is already running on this tree.
   $(sed 's/^/   /' "$LOCK_DIR/owner" 2>/dev/null || echo "   (no owner file)")
   Wait for it to finish. If you are certain it is dead, remove $LOCK_DIR and re-run."
}

# --- D5: deletion is deferred, and this is the deferral ------------------------
# A tombstone unlinks the live path, but the bytes are copied into the transfer log
# first so a mistaken delete is recoverable. Nothing used to remove them. Purging
# on every run keeps the promise the documentation now makes: the bytes survive for
# at most backup_retention_days, and `--purge-backups=now` is the spill case, for
# when a file was deleted PRECISELY because it held something it should not.
purge_backups() {
  local mode="$1" root days n=0 d
  root="$LOG_ABS"
  [ -d "$root" ] || return 0
  days="$CFG_backup_retention_days"
  if [ "$mode" = "now" ]; then days=0
  elif [ "${days:-0}" -eq 0 ]; then return 0
  fi
  # The backup dir's own mtime, not the files': cp -p preserves the ORIGINAL file's
  # timestamp, which says when someone last edited it, not when it was backed up.
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    rm -rf -- "$d" && n=$((n + 1))
  done <<EOF
$(find "$root" -mindepth 2 -maxdepth 2 -type d -name backup $( [ "$days" -gt 0 ] && printf '%s %s' -mtime "+$days" ) 2>/dev/null || true)
EOF
  if [ "$n" -gt 0 ]; then
    say "   purged $n deletion-backup dir(s) $([ "$days" -gt 0 ] && echo "older than $days days" || echo "-- ALL of them")"
  fi
}

cleanup() {
  local rc=$?
  if [ "$#" -gt 0 ]; then rc="$1"; fi
  [ "$CLEANED" -eq 1 ] && return
  CLEANED=1
  # Stale temps are removed on EVERY exit, clean or not (spec sec 8): a leftover
  # .sync_tmp is untracked clutter that a later `verify --strict` would report.
  if [ -n "$BUNDLE_ID" ] && [ -n "$ROOT" ] && [ -d "$ROOT" ]; then
    local d
    for d in $PUSH_DIRS; do
      [ -d "$ROOT/$d" ] || continue
      find "$ROOT/$d" -type f -name ".sync_tmp.$BUNDLE_ID.*" -exec rm -f {} + 2>/dev/null || true
    done
    # ...and the container image's, staged beside its final place in log_dir.
    rm -f -- "$LOG_ABS/.sync_tmp.$BUNDLE_ID.sif"
  fi
  # A rename() is atomic, so dest holds either its old bytes or its new bytes and
  # never a mixture -- a resumed run classifies it correctly either way.  This
  # branch is for the case that atomicity did NOT hold (a filesystem that lies, a
  # concurrent writer): dest is in a state nobody asked for, and only then is
  # restoring from the verified backup the right move rather than a clobber.
  if [ -n "$IF_DEST" ] && [ -f "$IF_DEST" ]; then
    local now; now="$(hash_of "$IF_DEST" "$IF_MODE" 2>/dev/null || echo "")"
    if [ -n "$now" ] && [ "$now" != "$IF_NEW" ] && [ "$now" != "$IF_OLD" ]; then
      if [ -n "$IF_BACKUP" ] && [ -f "$IF_BACKUP" ]; then
        cp -p -- "$IF_BACKUP" "$IF_DEST" 2>/dev/null &&
          warn "interrupted mid-promote: $IF_DEST was in an unintended state and was restored from $IF_BACKUP"
      else
        warn "interrupted mid-promote: $IF_DEST is in an unintended state and there is NO backup -- inspect it by hand"
      fi
    fi
  fi
  if [ -n "$JOURNAL" ] && [ -f "$JOURNAL" ] && [ "$rc" -ne 0 ]; then
    if [ "$PHASE" = "C" ]; then
      # Phase C means the placement had finished: a non-zero rc here is the TREE
      # CHECK dying, not the placement, so ABORTED would be a false statement.
      # rc 5 is the check's own verdict, already journaled as MISMATCH by
      # tree_verify; add nothing for it.
      if [ "$rc" -ne 5 ]; then
        printf 'TREE_VERIFY\tINTERRUPTED\trc=%s\n' "$rc" >> "$JOURNAL" 2>/dev/null || true
      fi
    else
      printf 'ABORTED\t%s\trc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$rc" >> "$JOURNAL" 2>/dev/null || true
    fi
  fi
  if [ -n "$TV_DIR" ]; then
    rm -rf -- "$TV_DIR" 2>/dev/null || true
  fi
  # The wharf source is NEVER touched here.  It is the only pristine copy until a
  # placement is verified, and its survival is what makes a re-run possible.
  if [ "$LOCK_HELD" -eq 1 ] && [ -n "$LOCK_DIR" ]; then
    rm -rf -- "$LOCK_DIR" 2>/dev/null || true
    LOCK_HELD=0
  fi
}
# INT/TERM/HUP must NOT be handled by a trap that merely returns.  bash resumes
# the interrupted command list where it left off, so a Ctrl-C during placement
# would go on to place the remaining files, install the new baseline and print
# SUCCESS -- an interrupt that is reported as a completed transfer.  Worse, the
# handler has by then spent cleanup's CLEANED flag, so a genuine failure later in
# that same run finds the mid-promote restore disarmed and the temp sweep already
# marked done.  So: clean up once, remove the handler, and re-raise, letting the
# shell die of the signal it was actually sent (status 128+n, which is what every
# wrapper and CI runner already reads as "killed by a signal").
on_signal() {
  local sig="$1" num="$2"
  printf '\nINTERRUPTED by SIG%s.\n' "$sig" >&2
  if [ "$PHASE" = "A" ]; then
    printf 'Nothing was changed.\n' >&2
  elif [ "$PHASE" = "C" ]; then
    printf 'The placement is complete and the new baseline is installed; only the tree check after it did not finish. Check by hand: Rscript src/sync_check.R verify\n' >&2
  else
    printf 'This was during the ACT phase, so the placement is partial.\n' >&2
    printf 'Re-run the same command to converge -- committed files are skipped.\n' >&2
  fi
  cleanup "$((128 + num))"
  trap - INT TERM HUP EXIT
  kill -s "$sig" "$$"
  # Reached only where the platform will not deliver the signal to its own
  # process (seen on some MSYS/Cygwin builds).  Exiting is still correct;
  # resuming into the rest of a placement never is.
  exit "$((128 + num))"
}
# `set -e` (line 53) kills this script the instant any unguarded command returns
# non-zero -- and bash prints NOTHING when it does. For a tool whose whole posture
# is that a failure must be visible, an unexplained exit is the worst outcome
# available: the operator sees a banner, then a prompt, and cannot tell a refusal
# from a crash from a success.
#
# Found on Bianca's first real placement (2026-09-02): move.sh printed its banner
# and stopped, no message, no indication of which line ended it. Every deliberate
# refusal in this file goes through halt() and says so; only a BUG can exit
# quietly, which is exactly the case that most needs a line number.
#
# set -E propagates the trap into functions, command substitutions and subshells,
# where most of the work happens. The ERR trap obeys the same suspension rules as
# set -e -- it does not fire for a command in an if-condition, in a && or ||
# list (other than the last), or under `!` -- so the many deliberate `... || halt`
# and `... || true` idioms are untouched. Nothing about WHEN the script dies
# changes here; only whether it says why.
on_err() {
  local rc="$1" line="$2" cmd="$3"
  trap - ERR                      # never let the reporter re-enter itself
  printf '\nINTERNAL ERROR: move.sh stopped at line %s with status %s.\n' "$line" "$rc" >&2
  printf '  the command that failed: %s\n' "$cmd" >&2
  if [ "$PHASE" = "A" ]; then
    printf 'This was during validation, so nothing was changed.\n' >&2
  elif [ "$PHASE" = "C" ]; then
    printf 'The placement is complete and the new baseline is installed; only the tree check after it did not finish. Check by hand: Rscript src/sync_check.R verify\n' >&2
  else
    printf 'This was during the ACT phase, so the placement is partial.\n' >&2
    printf 'Re-run the same command to converge -- committed files are skipped.\n' >&2
  fi
  printf 'This is a bug or a broken host tool, not a refusal -- a refusal says HALT.\n' >&2
  printf 'Re-run with `bash -x` and send the last 30 lines.\n' >&2
  exit 4
}
set -E
trap 'on_err "$?" "$LINENO" "$BASH_COMMAND"' ERR

trap 'on_signal INT 2'   INT
trap 'on_signal TERM 15' TERM
trap 'on_signal HUP 1'   HUP
trap cleanup EXIT

# --- durability ---------------------------------------------------------------
# Neither bash nor base R has fsync().  GNU coreutils `sync FILE` does fsync(2) on
# an operand, but it is not universal (and on Windows/MSYS it fails on files while
# still working on directories).  Degrade in a stated order and PRINT which one is
# in force -- a silent downgrade from "durable" to "best effort" is exactly the
# kind of thing that only shows up after a power cut.
detect_fsync() {
  local probe="$JDIR/.fsync_probe"
  : > "$probe" 2>/dev/null || { FSYNC_MODE="none"; return; }
  if sync -- "$probe" 2>/dev/null;   then FSYNC_MODE="file"
  elif sync -- "$JDIR" 2>/dev/null;  then FSYNC_MODE="dir"
  elif sync 2>/dev/null;             then FSYNC_MODE="global"
  else                                    FSYNC_MODE="none"; fi
  rm -f "$probe" 2>/dev/null || true
}
fsync_file() {
  case "$FSYNC_MODE" in
    file)   sync -- "$1" 2>/dev/null || true ;;
    dir)    sync -- "$(dirname -- "$1")" 2>/dev/null || true ;;
    global) sync 2>/dev/null || true ;;
  esac
}
fsync_dir() {
  case "$FSYNC_MODE" in
    file|dir) sync -- "$1" 2>/dev/null || true ;;
    global)   sync 2>/dev/null || true ;;
  esac
}

# --- content identity (mirrors src/hash_util.R exactly) -----------------------
hash_of() {  # $1 = path, $2 = mode (kept for call-site clarity; identity is
             #             raw bytes now, so the mode does not select a branch)
  hash_tagged_stdin < "$1"
}

# text/binary classification of a file NAME, in bash. The rule is copied from
# hash_mode()/hash_ext() in src/hash_util.R, whose TEXT_EXT is the OTHER copy of
# the extension list below. test_move_sh.R (T-16a) extracts the marked block,
# sources it in a private bash, and pins both the per-name answer and the list
# itself against R on every run -- that is what keeps the two copies equal, so a
# drift in either direction fails the suite.
#
# It is in THIS file and not in src/config.sh on purpose: move.sh sources the
# INSTALLED config.sh at start-up, before a bundle can replace it, so on the
# first exchange that ships this check the new placer would run against an old
# config.sh without the function and die after placement.
# >>> hash_mode_sh (extracted by test_move_sh.R T-16a)
TEXT_EXT_SH="r rmd md txt tsv csv json sh yml yaml"
hash_mode_sh() {  # $1 = a path or a bare name; prints text|binary. Pure string
                  # work -- it never opens the file, as in R's hash_mode.
   local n x
   n="${1##*/}"
   while [ -n "$n" ] && [ "${n#.}" != "$n" ]; do n="${n#.}"; done  # leading dots are not separators
   case "$n" in
     *.*) x="${n##*.}" ;;
     *)   x="" ;;
   esac
   x="${x,,}"
   case " $TEXT_EXT_SH " in
     *" $x "*) printf 'text\n' ;;
     *)        printf 'binary\n' ;;
   esac
   return 0
}
# <<< hash_mode_sh

# manifest_body_hash() from src/manifest_io.R, in shell: rows in C-locale path
# order, "path<TAB>mode<TAB>hash" per row, LF-joined with NO trailing newline,
# sha256 of that.  size is deliberately absent -- it is never authoritative (sec 5).
manifest_body_hash() {  # $1 = manifest path
  local body
  body="$(tr -d '\r' < "$1" \
          | awk -F'\t' '/^#/ {next} NF==0 {next} !h {h=1; next} {print $1 "\t" $2 "\t" $3}' \
          | sort)"
  printf '%s' "$body" | hash_tagged_stdin
}
# NO PIPE HERE, DELIBERATELY -- awk strips the CRs itself. `tr -d '\r' < f | awk`
# was a SIGPIPE trap: awk finds the field on the header line and exits, tr is
# still writing the rest of the manifest, tr dies of SIGPIPE (141), pipefail
# promotes that to the pipeline's status and set -e kills the script -- silently,
# because 141 is not an error anyone printed.
#
# It is a RACE, which is why it survived every local test: it fires only when the
# file is larger than the pipe buffer (64 KiB on Linux) or the reader is slow.
# A 70-row manifest on Windows/MSYS is written into the buffer before awk can
# exit, so tr never notices; the SAME file on Bianca's Lustre took the script out
# on its first real run (2026-09-02, exit 141 at L_EPOCH -- the value was even
# correct, only the status was fatal).
#
# The fix is structural, not a `|| true`: one process reading the file directly
# cannot be sent SIGPIPE by its own reader, so `exit` stays both safe and cheap.
# gsub(/\r/,"") per record is exactly what tr -d '\r' did to a line-oriented file,
# and it re-splits the record, so NF and $i below still see the stripped text.
manifest_header_field() {  # $1 = manifest, $2 = epoch|content_hash
  awk -v k="$2" '
    { gsub(/\r/, "") }
    /^# epoch=/ { for (i = 1; i <= NF; i++) { split($i, a, "="); if (a[1] == k) { print a[2]; exit } } }' "$1"
}

journal() { printf '%s\t%s\t%s\n' "$1" "$2" "${3:-}" >> "$JOURNAL"; fsync_file "$JOURNAL"; }

# --- T-16: the full-tree check (the rules of sc_verify in src/sync_check.R) ----
# Runs after a completed placement, checking the whole tracked tree against the
# baseline just installed. It is bash and calls no R: the bundle it verifies
# with routinely replaces the R files, so R may be gone by the time it runs.
#
# Known, deliberate divergences from R (no test possible on the suite host):
# * Symlinks. Both start points are searched with find -H, so a start point that
#   is itself a symlink to a directory is followed, as R's list.files follows it.
#   Below the start point find does not follow a symlinked directory; R is
#   believed to. Effect: its files show as MISSING -- a loud false alarm (exit 5),
#   never a silent pass. A symlink to a file is listed and hashed through, as in R.
# * A non-portable name (control character or non-ASCII byte) is listed as
#   UNTRACKED here; R's verify stops with an error. No manifest can hold such a
#   row, and pack_transfer and postrun still refuse it, so it cannot travel.
# * The mode comparison (a recorded mode differing from hash_mode_sh) has no
#   end-to-end test, as in R: with the extension list pinned equal by T-16a it
#   arises only from a hand-edited manifest.
#
# All lists live in NUL-separated files under TV_DIR, sorted with sort -z and
# read back with `read -r -d ''`: a name may legally hold a newline, and a
# line-based list would split it into two entries (bash then reports both as
# UNTRACKED, the documented divergence, instead of corrupting the verdict). The
# bash 4.2 floor forbids expanding an empty array with "[@]", which on a clean
# tree every result list is; files sidestep that. Associative arrays are for
# lookup only, never expanded.
#
# It prints the heading, the verdict block (line-for-line what sync_check.R
# verify prints) and, when not clean, the PLACED block; journals the verdict;
# sets TV_FATAL (0 clean, 1 not) and returns 0. It never halts: by the time it
# runs the placement is complete, and the caller decides exit 5 vs 0.
tv_join() {  # $1 = a NUL-separated list file; prints its entries joined with ", "
   local out="" x
   while IFS= read -r -d '' x; do out="${out:+$out, }$x"; done < "$1"
   printf '%s' "$out"
   return 0
}

tree_verify() {  # $1 = the epoch of the installed baseline
   local epoch="$1" p m s sub d b h rc under
   local K=0 nuntr=0 nmiss=0 nfatal=0 nd=0 ndeny=0 sens_holds=0
   local cur cur2 uniqraw base both untr miss diff deny absent misssub misssub2 forex
   local tvf="$JDIR/.tree_verify"
   TV_DIR="$tvf"
   rm -rf -- "$TV_DIR"
   mkdir -- "$TV_DIR"
   cur="$tvf/cur"; cur2="$tvf/cur2"; uniqraw="$tvf/uniqraw"
   base="$tvf/base"; both="$tvf/both"; untr="$tvf/untr"
   miss="$tvf/miss"; diff="$tvf/diff"; deny="$tvf/deny"
   absent="$tvf/absent"; misssub="$tvf/misssub"; misssub2="$tvf/misssub2"
   forex="$tvf/forex"
   declare -A TV_SEEN TV_HASH TV_MODE TV_FOREIGN TV_UNREAD
   # --- the current set: every non-hidden file under each existing tracked dir --
   # Hidden entries are pruned at every depth, as in R's list.files: editor and
   # host state must never enter the tracked set.
   : > "$cur"
   for p in $CFG_track_dirs; do
     [ -d "$p" ] || continue
     rc=0
     find -H "$p" -name '.*' -prune -o ! -type d -print0 >> "$cur" 2>/dev/null || rc=$?
     if [ "$rc" -ne 0 ]; then
       warn "listing $p/ failed (find exit $rc)"
       TV_FATAL=1
     fi
   done
   # The manifest and its archive history never track themselves, as in R's
   # EXCLUDE/EXCLUDE_DIRS. Deduplicate: track dirs may overlap.
   : > "$uniqraw"
   while IFS= read -r -d '' p; do
     if [ -n "${TV_SEEN[$p]+x}" ]; then continue; fi
     TV_SEEN["$p"]=1
     if [ "$p" = "$MANIFEST_REL" ]; then continue; fi
     case "$p" in "$ARCHIVE_REL"/*) continue ;; esac
     printf '%s\0' "$p" >> "$uniqraw"
   done < "$cur"
   sort -z -- "$uniqraw" > "$cur2"
   # --- the baseline set: rows of the installed manifest -----------------------
   # Copied to a file by a command of its own, whose failure is caught here. Read
   # through a process substitution instead, an unreadable manifest is invisible
   # to set -e and the ERR trap: the loop sees EOF, the baseline is empty, every
   # file is UNTRACKED (never fatal), and the check prints OK without having
   # compared anything.
   rc=0
   tr -d '\r' < "$MANIFEST" > "$tvf/manifest" 2>/dev/null || rc=$?
   if [ "$rc" -ne 0 ]; then
     warn "the installed manifest $MANIFEST_REL could not be read (exit $rc); the tree was NOT compared with it"
     TV_FATAL=1
     : > "$tvf/manifest"   # the loop below then reads nothing, and the verdict is already fatal
   fi
   : > "$tvf/baseraw"
   while IFS=$'\t' read -r p m h s; do
     [ -n "${p:-}" ] || continue
     case "$p" in '#'*) continue ;; esac
     if [ "$p" = "path" ]; then continue; fi
     TV_HASH["$p"]="$h"
     TV_MODE["$p"]="$m"
     printf '%s\0' "$p" >> "$tvf/baseraw"
   done < "$tvf/manifest"
   sort -z -- "$tvf/baseraw" > "$base"
   # --- the set difference, in C order per category -----------------------------
   : > "$both"
   : > "$untr"
   while IFS= read -r -d '' p; do
     if [ -n "${TV_HASH[$p]+x}" ]; then
       printf '%s\0' "$p" >> "$both"
       K=$((K + 1))
     else
       printf '%s\0' "$p" >> "$untr"
       nuntr=$((nuntr + 1))
     fi
   done < "$cur2"
   : > "$miss"
   while IFS= read -r -d '' p; do
     if [ -n "${TV_SEEN[$p]+x}" ]; then continue; fi
     printf '%s\0' "$p" >> "$miss"
     nmiss=$((nmiss + 1))
   done < "$base"
   # --- DENYLIST: a current path or a baseline path, deduplicated ---------------
   : > "$tvf/denyraw"
   while IFS= read -r -d '' p; do
     b="${p##*/}"
     if LC_ALL=C grep -Eqi -- "$DENY_RE" <<< "$b"; then
       printf '%s\0' "$p" >> "$tvf/denyraw"
     fi
   done < "$cur2"
   while IFS= read -r -d '' p; do
     b="${p##*/}"
     if LC_ALL=C grep -Eqi -- "$DENY_RE" <<< "$b"; then
       printf '%s\0' "$p" >> "$tvf/denyraw"
     fi
   done < "$base"
   sort -z -u -- "$tvf/denyraw" > "$deny"
   # --- MISSING classification: absent subtree, or a foreign one ----------------
   # Absent means the DIRECTORY is not here, not merely that it holds no tracked
   # file -- keyed on rows, a destroyed analysis/ would look absent and every row
   # in it would turn non-fatal (sync_check.R, the same rule).
   : > "$misssub"
   while IFS= read -r -d '' p; do
     sub="${p%%/*}"
     printf '%s\0' "$sub" >> "$misssub"
   done < "$miss"
   sort -z -u -- "$misssub" > "$misssub2"
   : > "$absent"
   while IFS= read -r -d '' sub; do
     if [ ! -d "$sub" ]; then
       printf '%s\0' "$sub" >> "$absent"
     fi
   done < "$misssub2"
   # Foreign: a tracked subtree this host does not push, on a host that does not
   # hold the sensitive tree. Such a subtree is authored by the OTHER host, and on
   # a consumer a subset is the legitimate state (D21). Scoped as in R: only on a
   # non-owner, so an emptied results/ on the owner stays fatal.
   : > "$forex"
   for d in $CFG_sensitive_dir; do
     d="$(cfg_abs "$d")"
     if [ -d "$d" ]; then
       if [ -n "$(find -H "$d" -mindepth 1 ! -type d -print -quit 2>/dev/null || true)" ]; then
         sens_holds=1
       fi
     fi
   done
   if [ "$sens_holds" -eq 0 ]; then
     for d in $CFG_track_dirs; do
       case " $PUSH_DIRS " in
         *" $d "*) : ;;
         *) printf '%s\0' "$d" >> "$forex" ;;
       esac
     done
     # In C order, as R's c_sort() puts them, so the INFO line agrees when two or
     # more subtrees are foreign.
     LC_ALL=C sort -z -- "$forex" > "$forex.sorted"
     mv -f -- "$forex.sorted" "$forex"
   fi
   while IFS= read -r -d '' d; do
     if [ -n "$d" ]; then TV_FOREIGN["$d"]=1; fi
   done < "$forex"
   # --- announce, then hash ------------------------------------------------------
   under=""
   for d in $CFG_track_dirs; do
     if [ -d "$d" ]; then under="${under:+$under }$d"; fi
   done
   say "TREE CHECK -- every tracked file against baseline epoch $epoch (the rules of sync_check.R verify)"
   say "   hashing $K tracked file(s) under: $under"
   : > "$diff"
   while IFS= read -r -d '' p; do
     h="$(hash_of "$p" "${TV_MODE[$p]}" 2>/dev/null || echo UNREADABLE)"
     if [ "$h" = "UNREADABLE" ]; then
       TV_UNREAD["$p"]=1
     fi
     # A mode disagreement makes the two hashes incomparable (different util
     # versions), so it is a DIFFER too, as in R.
     if [ "$h" != "${TV_HASH[$p]}" ] || [ "$(hash_mode_sh "$p")" != "${TV_MODE[$p]}" ]; then
       printf '%s\0' "$p" >> "$diff"
       TV_FATAL=1
     fi
   done < "$both"
   while IFS= read -r -d '' p; do
     sub="${p%%/*}"
     if [ ! -d "$sub" ]; then continue; fi
     if [ -n "${TV_FOREIGN[$sub]+x}" ]; then continue; fi
     nfatal=$((nfatal + 1))
     TV_FATAL=1
   done < "$miss"
   if [ -s "$deny" ]; then
     TV_FATAL=1
   fi
   nd=0
   while IFS= read -r -d '' p; do nd=$((nd + 1)); done < "$diff"
   ndeny=0
   while IFS= read -r -d '' p; do ndeny=$((ndeny + 1)); done < "$deny"
   # --- the verdict, line-for-line what sync_check.R verify's .report prints -----
   say "DIFFER: $nd   MISSING: $nmiss ($nfatal fatal)   UNTRACKED: $nuntr   DENYLIST: $ndeny"
   if [ -s "$absent" ]; then
     say "INFO: tracked subtree(s) wholly absent here (not a failure): $(tv_join "$absent")"
   fi
   if [ -s "$forex" ]; then
     say "INFO: subtree(s) the other host authors, so this one may hold a subset: $(tv_join "$forex")"
     say "      (a file withheld by the outbound gate is a baseline row that never arrives here)"
   fi
   while IFS= read -r -d '' p; do
     say "  ! DENYLIST  $p   (spec sec 3: must not be tracked)"
   done < "$deny"
   while IFS= read -r -d '' p; do
     if [ -n "${TV_UNREAD[$p]+x}" ]; then
       say "  ~ DIFFER    $p   (could not be read)"
     else
       say "  ~ DIFFER    $p"
     fi
   done < "$diff"
   while IFS= read -r -d '' p; do
     sub="${p%%/*}"
     if [ ! -d "$sub" ] || [ -n "${TV_FOREIGN[$sub]+x}" ]; then
       say "  - MISSING   $p  (not this host's to hold, INFO)"
     else
       say "  - MISSING   $p"
     fi
   done < "$miss"
   while IFS= read -r -d '' p; do
     say "  + UNTRACKED $p"
   done < "$untr"
   if [ "$TV_FATAL" -eq 0 ]; then
     say "OK: every tracked file matches the manifest."
   fi
   if [ "$TV_FATAL" -eq 0 ]; then
     journal "TREE_VERIFY" "OK" "differ=$nd missing_fatal=$nfatal untracked=$nuntr deny=$ndeny"
   else
     journal "TREE_VERIFY" "MISMATCH" "differ=$nd missing_fatal=$nfatal untracked=$nuntr deny=$ndeny"
     say "PLACED, BUT THE TREE DOES NOT MATCH THE NEW BASELINE (exit 5)."
     say "  The bundle was placed in full and baseline epoch $epoch is installed. This is not a HALT,"
     say "  and re-running move.sh changes nothing: the bundle is retired."
     say "  A DIFFER on a file this bundle did not touch is usually work done on this host since the"
     say "  last baseline; postrun lists it as AHEAD. A fatal MISSING or a DENYLIST needs a look by hand."
   fi
   return 0
}

# Archive the control files into the transfer log and clear the wharf subdir.
# Idempotent -- every step skips what is already done -- because it is reached both
# on the normal path and on a resume that found the placement already complete.
#
# move.sh goes LAST. bash reads a script lazily as it executes, and this script is
# retiring its own file. POSIX keeps the inode alive through the open fd, so
# unlinking it here is safe, but there is no reason to spend that guarantee earlier
# than the final step needs it.
retire_bundle() {
  local f REMAIN tmp
  # The container image is not archived per bundle: one copy at a fixed path,
  # replaced by the next, so images do not pile up and the path never changes.
  # Phase A checked its hash; the copy is checked against it like the archive below.
  if [ -n "$M_SIF" ] && [ -f "$INBOUND/$SIF" ]; then
    tmp="$LOG_ABS/.sync_tmp.$BUNDLE_ID.sif"
    mkdir -p -- "$LOG_ABS"
    { cp -- "$INBOUND/$SIF" "$tmp" && cmp -s -- "$INBOUND/$SIF" "$tmp"; } ||
      { rm -f -- "$tmp"; halt "could not copy a verified $SIF into $LOG_REL/"; }
    mv -f -- "$tmp" "$LOG_ABS/$SIF" || { rm -f -- "$tmp"; halt "could not install $LOG_REL/$SIF"; }
    rm -f -- "$INBOUND/$SIF"
  fi
  for f in $(printf '%s\n' $CONTROL_FILES | grep -v '^move.sh$') move.sh; do
    [ -f "$INBOUND/$f" ] || continue
    if [ ! -f "$JDIR/$f" ] || ! cmp -s -- "$INBOUND/$f" "$JDIR/$f"; then
      cp -p -- "$INBOUND/$f" "$JDIR/$f" || halt "could not archive $f into $LOG_REL/$BUNDLE_ID/"
      cmp -s -- "$INBOUND/$f" "$JDIR/$f" || halt "archived copy of $f does not match the original"
    fi
    rm -f -- "$INBOUND/$f"
  done
  fsync_dir "$JDIR"
  REMAIN="$(ls -A -- "$INBOUND" 2>/dev/null || true)"
  [ -z "$REMAIN" ] || halt "wharf bundle dir is not empty after retiring it: $REMAIN"
  [ -d "$INBOUND" ] && { rmdir -- "$INBOUND" || halt "could not remove the empty bundle dir $INBOUND"; }
  # to_bianca/ goes too, when that bundle was the last thing in it.
  #
  # rmdir and NOT rm -r, deliberately: the kernel refuses a non-empty directory,
  # so a second bundle that has not been placed yet can never be taken out by
  # this. The safety is the syscall's, not this function's judgement, which is
  # the only way to write it that stays safe if the one-bundle-in-flight rule is
  # ever relaxed. Failure is silent for the same reason -- "something else was in
  # there" is not an error here, it is the case rmdir exists to refuse.
  #
  # The next pack recreates it locally (both senders use dir.create(recursive =
  # TRUE)), but ACROSS HOSTS that falls to the SFTP client's mkdir, and clients
  # differ on whether they will create a missing remote parent. So the summary
  # says the directory went, rather than leaving the operator to meet an upload
  # error later and not know why.
  if [ -d "$WHARF_ABS/to_bianca" ] && rmdir -- "$WHARF_ABS/to_bianca" 2>/dev/null; then
    TB_RETIRED=1
  fi
  journal "DONE" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "placed=${PLACED:-0} deleted=${N_DEL:-0}"
}

# --- arguments ----------------------------------------------------------------
for a in "$@"; do
  case "$a" in
    --apply)             APPLY=1 ;;
    --dry-run)           APPLY=0 ;;
    --force=*)           FORCE_LIST="$FORCE_LIST${FORCE_LIST:+$'\n'}${a#--force=}" ;;
    --skip-quota-check)  SKIP_QUOTA=1 ;;
    --accept-new-placer) ACCEPT_NEW_PLACER=1 ;;
    --purge-backups)     PURGE_MODE="retention" ;;
    --purge-backups=*)   PURGE_MODE="${a#--purge-backups=}" ;;
    --root=*)            ROOT="${a#--root=}" ;;
    --inbound=*)         INBOUND="${a#--inbound=}" ;;
    -h|--help)           usage ;;
    *) echo "unknown argument: $a  (try --help)" >&2; exit 1 ;;
  esac
done

# INBOUND defaults to this script's own directory: the placer travels inside the
# bundle it places, so "where am I" is the correct answer and there is no way to
# point a bundle's placer at a different bundle by accident.
#
# That answer is only correct for the copy INSIDE a bundle. The installed copy in
# src/ is an equally legitimate way to run this -- the placer-identity check below
# says so explicitly -- and there "where am I" is src/, which is not a bundle.
# Resolving that case needs WHARF_ABS, which needs the config, so the search is
# deferred to just after cfg_load and recorded here only as an intention.
INBOUND_AUTO=0
[ -n "$INBOUND" ] || { INBOUND_AUTO=1
                       INBOUND="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"; }
[ -n "$ROOT" ]    || ROOT="$PWD"
[ -d "$INBOUND" ] || halt "inbound dir not found: $INBOUND"
[ -d "$ROOT" ]    || halt "project root not found: $ROOT"
INBOUND="$(cd -- "$INBOUND" && pwd -P)"
ROOT="$(cd -- "$ROOT" && pwd -P)"

# Config first: everything below -- the root check, containment, the wharf paths,
# the denylist -- is derived from it. An absent sync.conf is not an error; cfg_load
# falls back to the built-in defaults and CFG_SOURCE says which is in force.
# The two wharf variables are cleared first: the pre-T-02 parser never assigns
# CFG_wharf_bianca, so one inherited from the caller's environment would win the
# fallback below and become the wharf the containment check trusts.
unset CFG_wharf_bianca CFG_wharf_dir  # RETIRED-OK: clears the pre-T-02 key's variable too
cfg_load "$ROOT/sync.conf" || halt "sync.conf is unusable -- see the message above"
PUSH_DIRS="$CFG_push_dirs"
# T-02 (2026-11-27): one wharf key per host; THIS placer is the receiving side,
# so its key is wharf_bianca. Except during the one migration exchange, when the
# installed src/config.sh is still the pre-T-02 file: that parser sets
# CFG_wharf_dir and never CFG_wharf_bianca, and it is the bundle's copy of THIS  # RETIRED-OK: names the pre-T-02 parser the fallback talks to
# script that has to run on that host. The fallback therefore lives only here,
# and it goes with T-47, which removes this block once both hosts run the new
# layout. The last branch is defensive and untested: with either known
# config.sh one of the two variables is set, but a bare read under set -u would
# die without a HALT, which the repo's rule 4 forbids.
if [ -n "${CFG_wharf_bianca+x}" ]; then
  WHARF_DIR="$CFG_wharf_bianca"
  WHARF_KEY="wharf_bianca"
elif [ -n "${CFG_wharf_dir+x}" ]; then  # RETIRED-OK: the pre-T-02 key, read only through this fallback
  WHARF_DIR="$CFG_wharf_dir"  # RETIRED-OK: the pre-T-02 key, read only through this fallback
  WHARF_KEY="wharf_dir"  # RETIRED-OK: the pre-T-02 key, read only through this fallback
else
  halt "config.sh set neither wharf_bianca nor wharf_dir -- the installed src/config.sh is not one this placer knows"  # RETIRED-OK: names the pre-T-02 key in the HALT
fi
MANIFEST_REL="$CFG_manifest"
ARCHIVE_REL="$CFG_archive_dir"
LOG_REL="$CFG_log_dir"
WHARF_ABS="$(cfg_abs "$WHARF_DIR")"
LOG_ABS="$(cfg_abs "$LOG_REL")"

# --- finding the bundle when the INSTALLED placer was run ---------------------
# Two conditions, and both matter. INBOUND must not have been given, or an
# explicit --inbound would be silently overridden. And this script must not
# already be sitting in a bundle, or the copy that travels inside one would stop
# answering "where am I" -- which is the property that stops a bundle being placed
# by aiming a different bundle's placer at it. BUNDLE_META.tsv is the test because
# every bundle has one and no source directory does.
#
# Spec sec 4 leaves exactly one answer to find: one bundle in flight at a time.
# Zero and many are therefore both refusals, and the many-case reuses the wording
# of the one-in-flight rule rather than giving one rule a second name.
#
# Containment (I13) still runs below on whatever this resolves to, so discovery
# widens what an operator may TYPE, never what the placer will ACCEPT.
if [ "$INBOUND_AUTO" -eq 1 ] && [ ! -f "$INBOUND/BUNDLE_META.tsv" ]; then
  _FOUND=""; _NAMES=""; _NFOUND=0
  for _d in "$WHARF_ABS"/to_bianca/*/; do
    [ -d "$_d" ] || continue
    _FOUND="$_d"
    _NAMES="$_NAMES $(basename -- "$_d")"
    _NFOUND=$((_NFOUND + 1))
  done
  if [ "$_NFOUND" -eq 0 ]; then
    halt "no bundle to place: $WHARF_DIR/to_bianca/ holds none.
   Upload one there, or name a directory with --inbound=<dir>."
  elif [ "$_NFOUND" -gt 1 ]; then
    halt "$_NFOUND bundles in $WHARF_DIR/to_bianca/ -- cannot choose between them:$_NAMES
   Spec sec 4: place the OLDEST first, one at a time (--inbound=<dir>)."
  fi
  INBOUND="$(cd -- "$_FOUND" && pwd -P)"
  printf 'Bundle found in the wharf: %s\n' "$(basename -- "$INBOUND")"
fi
# spec sec 3 -- model fits and raw/derived data must never enter a tracked dir.
# config.R/config.sh require every extension to be alphanumeric, so pasting them
# into this alternation cannot introduce a regex metacharacter.
DENY_RE="\\.($(printf '%s' "$CFG_deny_ext" | tr ' ' '|'))(\\.(gz|bz2|xz|zip))?$"

for d in $PUSH_DIRS; do
  [ -d "$ROOT/$d" ] || halt "not a project root (missing $d/): $ROOT"
done

# --purge-backups is a MODE, not a modifier: it does the one job and stops, so it
# can be run on a tree with no bundle in flight -- which is exactly when someone
# who has just realised a deleted file should never have existed will reach for it.
if [ -n "$PURGE_MODE" ]; then
  case "$PURGE_MODE" in
    now|retention) : ;;
    *) halt "--purge-backups takes no value or =now, got '$PURGE_MODE'" ;;
  esac
  if [ "$PURGE_MODE" = "now" ] && [ "$APPLY" -eq 0 ]; then
    halt "--purge-backups=now destroys the only copy of every deleted file.
   Re-run with --apply if that is what you mean."
  fi
  [ "$APPLY" -eq 1 ] && lock_acquire
  say "purging deletion backups under $LOG_REL/"
  if [ "$APPLY" -eq 1 ]; then
    purge_backups "$PURGE_MODE"
  else
    say "   (dry run -- nothing removed; add --apply)"
    find "$LOG_ABS" -mindepth 2 -maxdepth 2 -type d -name backup \
         -mtime "+$CFG_backup_retention_days" 2>/dev/null |
      sed "s|^$ROOT/|   would purge: |" || true
  fi
  exit 0
fi

# --- the placer that is about to run is the one that ARRIVED --------------------
# This script executes from the bundle, so whatever move.sh was on the sending host
# at pack time is what runs here, with this operator's permissions, writing this
# tree. And bundle_id is derived from PLACEMENT.tsv alone, so swapping move.sh does
# not even change the bundle's name. Carrying the placer is deliberate -- it is how
# the receiver is not required to have the newer tool first -- but adopting a
# different one should be a decision somebody makes, not the default.
#
# Found 2026-09-02 by two independent cross-model reviewers. The threat model here
# is a trusted-but-fallible sender (see doc/THREAT_MODEL.md), so this is a guard
# against a bad merge or a half-finished edit travelling, not against an attacker.
INSTALLED_PLACER=""
if [ -n "$TOOLDIR_SH" ] && [ -f "$TOOLDIR_SH/move.sh" ]; then
  INSTALLED_PLACER="$TOOLDIR_SH/move.sh"
fi
if [ -z "$INSTALLED_PLACER" ]; then
  warn "no installed placer to compare against (looked for move.sh beside config.sh).
         The bundle's own placer is running unchecked."
elif [ "$INSTALLED_PLACER" -ef "${BASH_SOURCE[0]}" ] 2>/dev/null; then
  : # running the installed copy directly, e.g. from the test suite
elif ! cmp -s -- "${BASH_SOURCE[0]}" "$INSTALLED_PLACER"; then
  if [ "$ACCEPT_NEW_PLACER" -eq 1 ]; then
    warn "this bundle's placer differs from $INSTALLED_PLACER -- accepted because
         --accept-new-placer was given. It is the bundle's copy that is running."
  else
    halt "this bundle carries a DIFFERENT placer than the one installed here.
   bundle:    ${BASH_SOURCE[0]}
   installed: $INSTALLED_PLACER
   That is normal when the sender has a newer tool, and it is also what a bad merge
   or an unfinished edit looks like. Compare them, then re-run with
   --accept-new-placer if the bundle's version is the one you want to run.
   Nothing was changed."
  fi
fi

[ "$APPLY" -eq 1 ] && lock_acquire

# Containment (I13).  The inbound dir must be a bundle subdir of THIS project's
# CONFIGURED wharf -- not the opposite direction, not another project, not the
# tree itself.
#
# Compared by FILESYSTEM IDENTITY, not by string. Two things make a string
# comparison wrong here, and Bianca exhibits both (measured 2026-09-02):
#
#   * the same storage is reachable by more than one path --
#     /proj/<project>/nobackup/wharf and /proj/nobackup/<project>/wharf list
#     identical content. Configure one, cd through the other, and a string
#     comparison refuses a perfectly valid bundle.
#   * `pwd` returns the platform's own idea of a path: MSYS reports /tmp/... for a
#     directory a config names as C:/Users/...
#
# `[ a -ef b ]` is a bash builtin testing same-device-and-same-inode, so it sees
# through symlinks, bind mounts and path spelling alike. It is also STRICTER than
# the glob it replaces: the bundle must be a direct child of to_bianca, not merely
# somewhere beneath it.
_IN_PARENT="$(cd -- "$INBOUND/.." 2>/dev/null && pwd -P)" || _IN_PARENT=""
_WANT_TB="$WHARF_ABS/to_bianca"
if [ -z "$_IN_PARENT" ] || [ ! -d "$_WANT_TB" ] || ! [ "$_IN_PARENT" -ef "$_WANT_TB" ]; then
  halt "inbound dir is not a bundle in this project's configured wharf.
   inbound:    $INBOUND
   its parent: ${_IN_PARENT:-<unreadable>}
   configured: $_WANT_TB   $([ -d "$_WANT_TB" ] || echo '(does not exist)')
   (root = $ROOT).  move.sh only ever reads one inbound bundle of this project.
   If those two paths look like the same directory, they are not the same
   filesystem object -- check $WHARF_KEY in sync.conf against where you actually are."
fi
[ "$INBOUND" != "$ROOT" ] || halt "inbound dir and project root are the same path"
BUNDLE_ID="$(basename -- "$INBOUND")"
case "$BUNDLE_ID" in
  [0-9a-f]*) : ;;
  *) halt "bundle dir name is not a bundle_id (expected 12 hex chars): $BUNDLE_ID" ;;
esac

# Spec sec 4: one bundle in flight at a time.  Two unprocessed bundles means an
# earlier one was never placed, and placing the newer first would classify against
# a baseline that the older one was going to move.
NOTHER=0; OTHERS=""
for d in "$WHARF_ABS"/to_bianca/*/; do
  [ -d "$d" ] || continue
  b="$(basename -- "$d")"
  [ "$b" = "$BUNDLE_ID" ] && continue
  NOTHER=$((NOTHER + 1)); OTHERS="$OTHERS $b"
done
[ "$NOTHER" -eq 0 ] || halt "$NOTHER other unprocessed bundle(s) in $WHARF_DIR/to_bianca/:$OTHERS
   Spec sec 4: place the OLDEST first, one at a time."
# A loose file at the wharf root is always a hard stray.
LOOSE=""
for f in "$WHARF_ABS"/*; do
  [ -f "$f" ] || continue
  LOOSE="$LOOSE $(basename -- "$f")"
done
[ -z "$LOOSE" ] || halt "loose file(s) at the wharf root (always a stray, spec sec 4):$LOOSE"

cd -- "$ROOT"

MANIFEST="$ROOT/$MANIFEST_REL"
JDIR="$LOG_ABS/$BUNDLE_ID"
JOURNAL="$JDIR/journal.tsv"
BACKUP_DIR="$JDIR/backup"

say "move.sh -- inbound placer (spec sec 8/9)"
say "  project root : $ROOT"
say "  bundle       : $BUNDLE_ID"
say "  inbound dir  : ${INBOUND#$ROOT/}"
say "  mode         : $([ "$APPLY" -eq 1 ] && echo APPLY || echo 'DRY RUN (nothing will be written)')"
say "  config       : $CFG_SOURCE   (push: $PUSH_DIRS)"
WHARF_NOTE="   (from $WHARF_KEY)"
if [ "$WHARF_KEY" = "wharf_dir" ]; then  # RETIRED-OK: the pre-T-02 key, names the fallback on the wharf line
  WHARF_NOTE="$WHARF_NOTE -- the installed config.sh predates T-02; this fallback goes with T-47"
fi
say "  wharf        : $WHARF_ABS$WHARF_NOTE"
say ""

# =============================================================================
# PHASE A -- validate.  No filesystem change of any kind below this line until
# the "PHASE B" banner.
# =============================================================================

# --- A0  bundle self-consistency and the stale-baseline guard -----------------
for f in $CONTROL_FILES; do
  [ -f "$INBOUND/$f" ] || halt "bundle is missing its control file: $f"
done

# bundle_id is the first 12 hex of sha256(PLACEMENT.tsv).  The packer builds those
# bytes in memory with LF separators, so the CR-stripping read here reproduces
# them even if the transfer converted the file to CRLF.  This catches a renamed
# bundle dir and a hand-edited PLACEMENT in one check.
PLACE_ID="$(hash_hex "$(tr -d '\r' < "$INBOUND/PLACEMENT.tsv" | hash_tagged_stdin)" | cut -c1-12)"
[ "$PLACE_ID" = "$BUNDLE_ID" ] || halt "bundle_id does not match its PLACEMENT.tsv
   dir says   : $BUNDLE_ID
   content is : $PLACE_ID
   The bundle was renamed or PLACEMENT.tsv was edited.  Re-pack rather than rename."

# Same early-exiting reader, same fix. BUNDLE_META.tsv is a few hundred bytes, so
# this one has always won the race -- which is precisely why it must not be left
# as it was: the next bundle format with a longer META would lose it, intermittently.
meta() { awk -F'\t' -v k="$1" '{ gsub(/\r/, "") } $1 == k { print $2; exit }' "$INBOUND/BUNDLE_META.tsv"; }
M_BUNDLE="$(meta bundle_id)"
M_BASE_EPOCH="$(meta base_epoch)"
M_BASE_HASH="$(meta base_content_hash)"
M_CAND_EPOCH="$(meta candidate_epoch)"
M_CAND_HASH="$(meta candidate_content_hash)"
[ "$M_BUNDLE" = "$BUNDLE_ID" ] || halt "BUNDLE_META bundle_id ($M_BUNDLE) != bundle dir ($BUNDLE_ID)"

# --- an optional container image (pack_transfer.R --with-sif) ------------------
# Not a payload: retire_bundle installs it in log_dir/, never in the tracked tree.
# Both halves or neither: META vouches for the bytes, and a transfer.sif it does
# not vouch for is a stray.
SIF="transfer.sif"
M_SIF="$(meta sif_hash)"
if [ -n "$M_SIF" ]; then
  [ -f "$INBOUND/$SIF" ] || halt "BUNDLE_META records a $SIF but the bundle has none"
  H_SIF="$(hash_of "$INBOUND/$SIF" binary)"
  [ "$H_SIF" = "$M_SIF" ] || halt "$SIF does not match BUNDLE_META
   META says : $M_SIF
   file is   : $H_SIF
   Re-carry the bundle in binary mode."
  say "  container    : $SIF, hash checked; installed as $LOG_REL/$SIF once placed"
fi

# May this file sit in the bundle beside the payload? The control files, and the
# image when META vouches for it.
is_control() {
  case " $CONTROL_FILES " in *" $1 "*) return 0 ;; esac
  [ -n "$M_SIF" ] && [ "$1" = "$SIF" ]
}

# --- T-02 config drift: the two hosts are meant to hold the same sync.conf -----
# A difference is a WARN, never a halt, and it carries no direction ("copy theirs
# over yours"): on the T-02 exchange, obeying one would be the early swap that
# spec 5.5 step 0 forbids, and on Bianca it would replace the gate settings with
# the workstation's. An empty value means an older sender, whose bundle simply
# cannot say what it packed from. The check never halts: even an unreadable file
# only makes the warning say so.
S_CONF="$(meta sync_conf_hash)"
if [ -f "$ROOT/sync.conf" ]; then
  H_CONF="$(hash_tagged_stdin < "$ROOT/sync.conf")" || H_CONF="unreadable"
else
  H_CONF="absent"
fi
if [ -z "$S_CONF" ]; then
  warn "the sender recorded no config hash (a bundle from an older pack_transfer.R or postrun.R), so sync.conf drift was not checked."
elif [ "$S_CONF" != "$H_CONF" ]; then
  warn "sync.conf differs from the sender's -- sender $S_CONF, here $H_CONF. Carrying on; the two hosts are meant to hold the same file, so compare them before the next exchange."
fi

[ -f "$MANIFEST" ] || halt "no local baseline at $MANIFEST_REL.
   A0 cannot run without one.  Bootstrap it here first: Rscript src/sync_check.R write"
L_EPOCH="$(manifest_header_field "$MANIFEST" epoch)"
L_HASH="$(manifest_header_field "$MANIFEST" content_hash)"
[ -n "$L_EPOCH" ] && [ -n "$L_HASH" ] || halt "local baseline has no usable '# epoch=' header: $MANIFEST_REL"

# The local baseline must first describe its own body.  Without this, a truncated
# manifest parses fine, A0 compares two header fields that describe nothing, and
# every classification below is against a fiction.
L_BODY="$(manifest_body_hash "$MANIFEST")"
[ "$L_BODY" = "$L_HASH" ] || halt "the LOCAL baseline is corrupt -- its header does not cover its body.
   header content_hash : $L_HASH
   body hashes to      : $L_BODY
   Re-issue it on the host that owns the baseline before placing anything."

# --- already fully applied? (checked BEFORE A0) --------------------------------
# The baseline is installed before the bundle is retired, so a kill in that window
# leaves: tree correct, baseline at the CANDIDATE epoch, bundle still in the wharf.
# A0 would then fire -- the bundle was packed against the previous epoch -- and
# tell the operator to re-pack, which is wrong, while the leftover wharf dir blocks
# every later bundle. The journal already records BASELINE_INSTALLED; this reads it.
#
# The evidence required is deliberately narrow: the journal must say this exact
# bundle installed a baseline, AND the local baseline must be byte-for-byte the
# candidate this bundle carries. Neither alone is enough -- the journal could be
# from an interrupted install, and a matching baseline could have arrived by
# another route. Together they mean the placement finished and only the
# housekeeping is outstanding.
ALREADY_APPLIED=0
if [ -f "$JOURNAL" ] && grep -q "^BASELINE_INSTALLED" "$JOURNAL" 2>/dev/null &&
   [ "$L_EPOCH" = "$M_CAND_EPOCH" ] && [ "$L_HASH" = "$M_CAND_HASH" ]; then
  ALREADY_APPLIED=1
fi

if [ "$ALREADY_APPLIED" -eq 1 ]; then
  say "ALREADY APPLIED -- this bundle's placement completed on an earlier run and the"
  say "baseline is installed at epoch $L_EPOCH. Only the wharf retirement is outstanding."
  if [ "$APPLY" -ne 1 ]; then
    say ""
    say "DRY RUN -- re-run with --apply to finish retiring the bundle."
    exit 0
  fi
  PHASE="B"
  retire_bundle
  say ""
  say "SUCCESS -- retirement completed. The tree and the baseline were already correct."
  say ""
  # The check runs on this path too: it used to exit 0 without looking, and a
  # kill in the install window is exactly when the tree may have moved on.
  PHASE="C"
  tree_verify "$L_EPOCH"
  if [ "$TV_FATAL" -eq 1 ]; then
    exit 5
  fi
  exit 0
fi

# A0 proper (spec sec 6).  Classifying against a stale baseline silently mislabels
# a newer edit as drift, which is the one error class this whole protocol exists
# to prevent -- so it is a HALT with no override.
if [ "$M_BASE_EPOCH" != "$L_EPOCH" ] || [ "$M_BASE_HASH" != "$L_HASH" ]; then
  halt "STALE BASELINE (A0).  The sender packed against a different baseline.
   sender packed against : epoch $M_BASE_EPOCH  $M_BASE_HASH
   this host holds       : epoch $L_EPOCH  $L_HASH
   Exchange manifests first, then re-pack.  There is deliberately no override:
   a classification made against the wrong baseline is wrong silently."
fi

# The candidate must be the successor of what we hold, and must describe itself.
C_EPOCH="$(manifest_header_field "$INBOUND/MANIFEST_CANDIDATE.tsv" epoch)"
C_HASH="$(manifest_header_field "$INBOUND/MANIFEST_CANDIDATE.tsv" content_hash)"
C_BODY="$(manifest_body_hash "$INBOUND/MANIFEST_CANDIDATE.tsv")"
[ "$C_BODY" = "$C_HASH" ] || halt "MANIFEST_CANDIDATE.tsv is corrupt (header $C_HASH, body $C_BODY)"
[ "$C_HASH" = "$M_CAND_HASH" ] || halt "MANIFEST_CANDIDATE content_hash ($C_HASH) != BUNDLE_META candidate_content_hash ($M_CAND_HASH)"
[ "$C_EPOCH" = "$M_CAND_EPOCH" ] || halt "MANIFEST_CANDIDATE epoch ($C_EPOCH) != BUNDLE_META candidate_epoch ($M_CAND_EPOCH)"
[ "$C_EPOCH" = "$((L_EPOCH + 1))" ] || halt "candidate epoch is $C_EPOCH but this host is at $L_EPOCH -- expected $((L_EPOCH + 1))"

# --- load the baseline and the candidate --------------------------------------
declare -A B_HASH B_MODE C_HASH_OF C_MODE_OF
while IFS=$'\t' read -r p m h s; do
  [ -n "${p:-}" ] || continue
  case "$p" in '#'*) continue ;; esac
  [ "$p" = "path" ] && continue
  B_HASH["$p"]="$h"; B_MODE["$p"]="$m"
done < <(tr -d '\r' < "$MANIFEST")

while IFS=$'\t' read -r p m h s; do
  [ -n "${p:-}" ] || continue
  case "$p" in '#'*) continue ;; esac
  [ "$p" = "path" ] && continue
  C_HASH_OF["$p"]="$h"; C_MODE_OF["$p"]="$m"
done < <(tr -d '\r' < "$INBOUND/MANIFEST_CANDIDATE.tsv")

# --- read PLACEMENT and TOMBSTONES --------------------------------------------
P_FLAT=(); P_DEST=(); P_HASH=(); P_MODE=()
declare -A IS_FLAT
while IFS=$'\t' read -r flat dest h m; do
  [ -n "${flat:-}" ] || continue
  [ "$flat" = "flat_name" ] && continue
  [ -n "${dest:-}" ] && [ -n "${h:-}" ] && [ -n "${m:-}" ] ||
    halt "malformed PLACEMENT row (need 4 tab-separated fields): '$flat'"
  P_FLAT+=("$flat"); P_DEST+=("$dest"); P_HASH+=("$h"); P_MODE+=("$m")
  IS_FLAT["$flat"]=1
done < <(tr -d '\r' < "$INBOUND/PLACEMENT.tsv")
NPAY="$(alen P_DEST)"

T_PATH=(); T_HASH=(); T_MODE=()
while IFS=$'\t' read -r p h m; do
  [ -n "${p:-}" ] || continue
  [ "$p" = "path" ] && continue
  T_PATH+=("$p"); T_HASH+=("$h"); T_MODE+=("$m")
done < <(tr -d '\r' < "$INBOUND/TOMBSTONES.tsv")
NTOMB="$(alen T_PATH)"

[ "$NPAY" = "$(meta n_payload)" ] || halt "PLACEMENT has $NPAY row(s) but BUNDLE_META says $(meta n_payload)"
[ "$NTOMB" = "$(meta n_tombstones)" ] || halt "TOMBSTONES has $NTOMB row(s) but BUNDLE_META says $(meta n_tombstones)"

# --- A-containment: every destination is a legal, in-scope, tracked path ------
declare -A SEEN_DEST
check_dest_path() {  # $1 = dest_path
  local p="$1" sub
  case "$p" in
    /*)      halt "absolute destination path in PLACEMENT (I13): $p" ;;
    *..*)    case "/$p/" in */../*) halt "'..' component in destination path (I13): $p" ;; esac ;;
  esac
  case "$p" in *'\'*) halt "backslash in destination path: $p" ;; esac
  LC_ALL=C grep -q '^[ -~]*$' <<< "$p" || halt "non-printable-ASCII destination path: $p"
  sub="${p%%/*}"
  case " $PUSH_DIRS " in
    *" $sub "*) : ;;
    *) halt "destination outside the push scope ($PUSH_DIRS): $p
   results/ is Bianca-owned and comes back through postrun; it is never placed by a push." ;;
  esac
  [ "$p" != "$MANIFEST_REL" ] || halt "the baseline may not travel as payload: $p (it is installed as the last step)"
  case "$p" in "$ARCHIVE_REL"/*) halt "manifest archive may not travel as payload: $p" ;; esac
  if LC_ALL=C grep -Eqi "$DENY_RE" <<< "$(basename -- "$p")"; then
    halt "denylisted extension in the bundle (spec sec 3): $p
   Model fits and data belong under a sensitive tree (sensitive_dir = $CFG_sensitive_dir), never inside a bundle."
  fi
  [ -z "${SEEN_DEST[$p]+x}" ] || halt "PLACEMENT lists the same destination twice: $p"
  SEEN_DEST["$p"]=1
}
for ((i = 0; i < NPAY; i++)); do
  check_dest_path "${P_DEST[i]}"
  case "${P_MODE[i]}" in text|binary) : ;; *) halt "unknown hash mode '${P_MODE[i]}' for ${P_DEST[i]}" ;; esac
  grep -Eq '^sha256:[0-9a-f]{64}$' <<< "${P_HASH[i]}" ||
    halt "not a sha256:<hex> hash in PLACEMENT: ${P_HASH[i]} (${P_DEST[i]}).
   A bundle written under a different hash algorithm cannot be placed against this
   baseline. Re-pack it with the current tooling."
  # The bundle must be internally consistent: what it places has to be what its
  # own candidate manifest claims the tree will then contain.  Without this the
  # baseline installed at the end can describe a tree that was never created.
  [ "${C_HASH_OF[${P_DEST[i]}]:-}" = "${P_HASH[i]}" ] ||
    halt "PLACEMENT and MANIFEST_CANDIDATE disagree about ${P_DEST[i]}
   PLACEMENT hash : ${P_HASH[i]}
   candidate hash : ${C_HASH_OF[${P_DEST[i]}]:-<absent from the candidate manifest>}"
  [ "${C_MODE_OF[${P_DEST[i]}]:-}" = "${P_MODE[i]}" ] ||
    halt "PLACEMENT and MANIFEST_CANDIDATE disagree about the hash mode of ${P_DEST[i]}"
done
for ((j = 0; j < NTOMB; j++)); do
  check_dest_path "${T_PATH[j]}"
  [ -z "${C_HASH_OF[${T_PATH[j]}]+x}" ] ||
    halt "${T_PATH[j]} is a tombstone but is still a row in MANIFEST_CANDIDATE -- inconsistent bundle"
done

# --- A3  strays: anything in the bundle that is neither control nor payload ----
# Named only, never opened and never hashed: a stray may be exactly the sensitive
# file that should not have travelled, and reading it here would be the second
# mistake after the one that put it in the wharf.
STRAY=""
for f in "$INBOUND"/* "$INBOUND"/.[!.]*; do
  [ -e "$f" ] || continue
  b="$(basename -- "$f")"
  if [ -d "$f" ]; then STRAY="$STRAY
   (dir) $b"; continue; fi
  is_control "$b" && continue
  [ -n "${IS_FLAT[$b]:-}" ] && continue
  STRAY="$STRAY
   $b"
done
[ -z "$STRAY" ] || halt "stray file(s) in the bundle -- not listed in PLACEMENT and not a control file:$STRAY
   Nothing was read or hashed.  Inspect them where they are; a stray in an inbound
   bundle means the packer was bypassed, and it may be sensitive."

# --- resume state --------------------------------------------------------------
declare -A DONE
if [ -f "$JOURNAL" ]; then
  while IFS=$'\t' read -r ev p rest; do
    [ "$ev" = "COMMITTED" ] && DONE["$p"]=1
  done < "$JOURNAL"
fi
NDONE="$(alen DONE)"
RESUMING=0
[ "$NDONE" -gt 0 ] && RESUMING=1

# --- A1/A2/A4  presence, integrity, classification ----------------------------
# Order matters: hash(dest) == expected is tested FIRST, so a file already placed
# by an interrupted run is ALWAYS ALREADY-PLACED and can never be reported as
# drift against itself.
CLASS=(); SRCOK=(); DESTHASH=()
N_NEW=0; N_ALREADY=0; N_UPDATE=0; N_DRIFT=0; N_FORCED=0

is_forced() {  # $1 = dest path
  [ -n "$FORCE_LIST" ] || return 1
  grep -Fxq -- "$1" <<< "$FORCE_LIST"
}

for ((i = 0; i < NPAY; i++)); do
  dest="${P_DEST[i]}"; want="${P_HASH[i]}"; mode="${P_MODE[i]}"
  src="$INBOUND/${P_FLAT[i]}"

  # dest must be a regular file or absent.  A directory or a symlink at the
  # destination is never something to overwrite silently: a symlink would make the
  # atomic rename replace the LINK, and a dir cannot be renamed over at all.
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    [ -L "$dest" ] && halt "destination is a symlink, refusing to place over it: $dest"
    [ -d "$dest" ] && halt "destination is a directory: $dest"
    [ -f "$dest" ] || halt "destination exists but is not a regular file: $dest"
  fi

  dh=""
  [ -f "$dest" ] && dh="$(hash_of "$dest" "$mode")"
  DESTHASH+=("$dh")

  if [ -f "$src" ]; then SRCOK+=("1"); else SRCOK+=("0"); fi

  # A1: the payload must be here, unless it is already correctly in place.
  if [ ! -f "$src" ] && [ "$dh" != "$want" ]; then
    halt "payload file missing from the bundle and not already placed: ${P_FLAT[i]}
   destination : $dest
   expected    : $want
   found       : ${dh:-<destination absent>}
   This is a partial transfer.  Re-copy the bundle; nothing was changed."
  fi

  # A2: whatever we are going to trust must hash to the recorded value.
  if [ -f "$src" ]; then
    sh_="$(hash_of "$src" "$mode")"
    [ "$sh_" = "$want" ] || halt "CORRUPT PAYLOAD: ${P_FLAT[i]}
   expected $want ($mode)
   got      $sh_
   Nothing was placed and the bundle is untouched.  Re-transfer it."
  fi

  # A4, hash-first.
  if [ "$dh" = "$want" ]; then
    CLASS+=("ALREADY"); N_ALREADY=$((N_ALREADY + 1))
  elif [ ! -f "$dest" ]; then
    if [ -n "${B_HASH[$dest]+x}" ]; then
      # The baseline says this file existed here and it does not.  The receiver
      # deleted a file the sender is updating: one-sided drift, not a fresh add.
      if is_forced "$dest"; then CLASS+=("FORCED"); N_FORCED=$((N_FORCED + 1))
      else CLASS+=("DRIFT_GONE"); N_DRIFT=$((N_DRIFT + 1)); fi
    else
      CLASS+=("NEW"); N_NEW=$((N_NEW + 1))
    fi
  elif [ -n "${B_HASH[$dest]+x}" ] && [ "$dh" = "${B_HASH[$dest]}" ]; then
    CLASS+=("UPDATE"); N_UPDATE=$((N_UPDATE + 1))
  else
    if is_forced "$dest"; then CLASS+=("FORCED"); N_FORCED=$((N_FORCED + 1))
    else CLASS+=("DRIFT"); N_DRIFT=$((N_DRIFT + 1)); fi
  fi
done

# Tombstones (spec sec 7).  Deleting a file whose content the sender never saw
# would destroy unreviewed work, so a changed target is a CONFLICT -- and unlike
# drift on a payload file it has no --force, because there is no second copy of
# those bytes anywhere in this bundle to fall back on.
TCLASS=(); N_DEL=0; N_TGONE=0; N_CONFLICT=0
for ((j = 0; j < NTOMB; j++)); do
  p="${T_PATH[j]}"
  if [ ! -e "$p" ]; then TCLASS+=("GONE"); N_TGONE=$((N_TGONE + 1)); continue; fi
  [ -f "$p" ] || { TCLASS+=("CONFLICT"); N_CONFLICT=$((N_CONFLICT + 1)); continue; }
  th="$(hash_of "$p" "${T_MODE[j]}")"
  if [ "$th" = "${T_HASH[j]}" ]; then TCLASS+=("DELETE"); N_DEL=$((N_DEL + 1))
  else TCLASS+=("CONFLICT"); N_CONFLICT=$((N_CONFLICT + 1)); fi
done

# --- A5  capacity ---------------------------------------------------------------
size_of() { wc -c < "$1" | tr -d ' '; }
NEED=0
for ((i = 0; i < NPAY; i++)); do
  case "${CLASS[i]}" in ALREADY|DRIFT|DRIFT_GONE) continue ;; esac
  [ "${SRCOK[i]}" = "1" ] && NEED=$((NEED + $(size_of "$INBOUND/${P_FLAT[i]}")))
  [ -f "${P_DEST[i]}" ] && NEED=$((NEED + $(size_of "${P_DEST[i]}")))   # its backup
done
for ((j = 0; j < NTOMB; j++)); do
  [ "${TCLASS[j]}" = "DELETE" ] && NEED=$((NEED + $(size_of "${T_PATH[j]}")))
done
[ -n "$M_SIF" ] && NEED=$((NEED + $(size_of "$INBOUND/$SIF")))   # its installed copy
NEED_TOTAL=$((NEED + MARGIN_BYTES))

AVAIL_KB="$(df -Pk "$ROOT" 2>/dev/null | awk 'NR == 2 { print $4 }')"
grep -Eq '^[0-9]+$' <<< "${AVAIL_KB:-}" ||
  halt "could not read free space for $ROOT (df -Pk gave '${AVAIL_KB:-}').
   A5 will not guess: an unknown headroom turns a validation halt into a mid-write ENOSPC."
AVAIL=$((AVAIL_KB * 1024))
[ "$AVAIL" -ge "$NEED_TOTAL" ] ||
  halt "not enough free space: need $NEED_TOTAL bytes (payload + backups + 64 MiB margin), have $AVAIL"

# Quota.  Genuinely site-specific, and an unknown quota headroom is not the same
# as a generous one -- an ENOSPC halfway through the act phase is the failure this
# gate exists to convert into a no-change halt.  So: no quota system at all is
# fine; a quota tool whose output we cannot read is a HALT with a named override.
QUOTA_NOTE=""
if [ "$SKIP_QUOTA" -eq 1 ]; then
  QUOTA_NOTE="skipped (--skip-quota-check)"
elif command -v lfs >/dev/null 2>&1 && lfs quota -q -u "$(id -un)" "$ROOT" >/dev/null 2>&1; then
  qused=""; qlimit=""
  read -r qused qlimit < <(awk 'NF >= 3 && $2 ~ /^[0-9]+\*?$/ { gsub(/\*/, "", $2); print $2, $3; exit }' \
                           <<< "$(lfs quota -q -u "$(id -un)" "$ROOT" 2>/dev/null)") || true
  if grep -Eq '^[0-9]+$' <<< "${qused:-}${qlimit:-}"; then
    if [ "${qlimit:-0}" -eq 0 ]; then QUOTA_NOTE="lfs: no block limit set"
    else
      QHEAD=$(((qlimit - qused) * 1024))
      [ "$QHEAD" -ge "$NEED_TOTAL" ] || halt "quota headroom $QHEAD bytes < needed $NEED_TOTAL (lfs quota)"
      QUOTA_NOTE="lfs: $QHEAD bytes of headroom"
    fi
  else
    halt "lfs quota answered but its output could not be parsed.  A5 refuses to assume headroom.
   Show me the output of: lfs quota -u \$(id -un) $ROOT
   To proceed anyway on your own judgement: --skip-quota-check"
  fi
elif command -v quota >/dev/null 2>&1; then
  QOUT="$(quota -u "$(id -un)" 2>/dev/null || true)"
  if [ -z "$QOUT" ] || grep -qi 'none' <<< "$QOUT"; then
    QUOTA_NOTE="quota(1): no quotas for this user"
  else
    qused=""; qlimit=""
    read -r qused qlimit < <(awk 'NF >= 3 && $2 ~ /^[0-9]+\*?$/ { gsub(/\*/, "", $2); print $2, $3; exit }' \
                             <<< "$QOUT") || true
    if grep -Eq '^[0-9]+$' <<< "${qused:-}${qlimit:-}" && [ "${qlimit:-0}" -gt 0 ]; then
      QHEAD=$(((qlimit - qused) * 1024))
      [ "$QHEAD" -ge "$NEED_TOTAL" ] || halt "quota headroom $QHEAD bytes < needed $NEED_TOTAL (quota)"
      QUOTA_NOTE="quota(1): $QHEAD bytes of headroom"
    elif [ "${qlimit:-0}" = "0" ]; then
      QUOTA_NOTE="quota(1): no block limit set"
    else
      halt "quota(1) answered but its output could not be parsed.  A5 refuses to assume headroom.
   Show me the output of: quota -u \$(id -un)
   To proceed anyway on your own judgement: --skip-quota-check"
    fi
  fi
else
  QUOTA_NOTE="no quota tool on this host (neither lfs nor quota)"
fi

# --- the plan -------------------------------------------------------------------
say "BASELINE   epoch $L_EPOCH  $L_HASH"
say "CANDIDATE  epoch $C_EPOCH  $C_HASH   (installed only on full success)"
[ "$RESUMING" -eq 1 ] && say "RESUME     journal has $NDONE committed entr(y/ies) from an earlier run"
say ""
say "PAYLOAD ($NPAY)"
for ((i = 0; i < NPAY; i++)); do
  extra=""
  bh="${B_HASH[${P_DEST[i]}]:-<not in the baseline>}"
  case "${CLASS[i]}" in
    DRIFT)      extra="   dest=${DESTHASH[i]:0:8} baseline=${bh:0:8} want=${P_HASH[i]:0:8}" ;;
    DRIFT_GONE) extra="   deleted here; baseline had ${bh:0:8}" ;;
    FORCED)     extra="   --force: discarding ${DESTHASH[i]:0:8}" ;;
  esac
  printf '   %-11s %-46s %-7s%s\n' "${CLASS[i]}" "${P_DEST[i]}" "${P_MODE[i]}" "$extra"
done
if [ "$NTOMB" -gt 0 ]; then
  say ""
  say "TOMBSTONES ($NTOMB)"
  for ((j = 0; j < NTOMB; j++)); do
    printf '   %-11s %s\n' "${TCLASS[j]}" "${T_PATH[j]}"
  done
fi
say ""
say "  new $N_NEW   update $N_UPDATE   already-placed $N_ALREADY   forced $N_FORCED   drift $N_DRIFT"
say "  delete $N_DEL   already-deleted $N_TGONE   conflict $N_CONFLICT"
say "  space: need $NEED_TOTAL bytes (incl. 64 MiB margin), have $AVAIL;  quota: $QUOTA_NOTE"

if [ "$N_DRIFT" -gt 0 ]; then
  say ""
  say "DRIFT -- these destinations differ from the agreed baseline on THIS host."
  say "Model B does not merge and does not clobber: they are SKIPPED and the baseline"
  say "will not be installed.  Pull them back through review-back first, or, if the"
  say "local version is deliberately the winner, discard one at a time and on purpose:"
  for ((i = 0; i < NPAY; i++)); do
    case "${CLASS[i]}" in DRIFT|DRIFT_GONE) say "   --force=${P_DEST[i]}" ;; esac
  done
fi
if [ "$N_CONFLICT" -gt 0 ]; then
  say ""
  say "CONFLICT -- these files are marked for deletion but hold content the sender"
  say "never saw.  There is no --force for this: the bytes exist in no bundle and in"
  say "no backup yet, so deleting them on a flag would be unrecoverable.  Copy them"
  say "out for review, then either restore the recorded version or re-pack."
fi

if [ "$APPLY" -ne 1 ]; then
  say ""
  say "DRY RUN -- nothing was written.  Re-run with --apply."
  exit 0
fi

# =============================================================================
# PHASE B -- act.
# =============================================================================
PHASE="B"
say ""
say "=== ACT ==="

mkdir -p -- "$JDIR" "$BACKUP_DIR" || halt "cannot create the journal dir $LOG_REL/$BUNDLE_ID"
[ -w "$JDIR" ] && [ -w "$BACKUP_DIR" ] || halt "journal or backup dir is not writable: $JDIR"   # A6
detect_fsync
say "durability: fsync mode = $FSYNC_MODE"
[ "$FSYNC_MODE" = "none" ] &&
  warn "no working sync(1) -- writes are atomic but NOT crash-durable on this host"
touch -- "$JOURNAL" || halt "cannot write the journal at $LOG_REL/$BUNDLE_ID/journal.tsv"
hash_detect || halt "no sha256 tool on this host (looked for sha256sum, shasum, openssl)"
journal "RUN" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        "base=$L_EPOCH cand=$C_EPOCH fsync=$FSYNC_MODE hash=$HASH_TOOL"
# Expired deletion backups go now, at the start of the acting phase, so the
# retention promise is kept by the ordinary run rather than by anyone remembering.
purge_backups retention

PLACED=0; SKIPPED=0
for ((i = 0; i < NPAY; i++)); do
  dest="${P_DEST[i]}"; want="${P_HASH[i]}"; mode="${P_MODE[i]}"
  src="$INBOUND/${P_FLAT[i]}"
  cls="${CLASS[i]}"

  case "$cls" in
    DRIFT|DRIFT_GONE) SKIPPED=$((SKIPPED + 1)); say "   SKIP    $dest  (drift)"; continue ;;
  esac

  # A-recheck (closes the TOCTOU between validation and this instant).  Re-stat and
  # re-hash rather than trusting the classification computed minutes ago.
  now=""
  if [ -L "$dest" ] || { [ -e "$dest" ] && [ ! -f "$dest" ]; }; then
    halt "$dest changed type between validation and now"
  fi
  [ -f "$dest" ] && now="$(hash_of "$dest" "$mode")"
  if [ "$now" = "$want" ]; then
    # Already correct.  If the wharf still holds the source, the previous run died
    # between the rename and the unlink; finishing that unlink is the convergence.
    if [ -f "$src" ]; then
      s2="$(hash_of "$src" "$mode")"
      [ "$s2" = "$want" ] || halt "wharf source for an already-placed file does not match: $dest"
      rm -f -- "$src" || halt "could not remove the placed source from the wharf: $src"
    fi
    [ -n "${DONE[$dest]:-}" ] || journal "COMMITTED" "$dest" "$want"
    PLACED=$((PLACED + 1)); say "   OK      $dest  (already placed)"
    continue
  fi
  if [ "$now" != "${DESTHASH[i]}" ]; then
    halt "$dest changed on disk between validation and now
   validated as : ${DESTHASH[i]:-<absent>}
   now          : ${now:-<absent>}
   Something is writing to the tracked tree while a placement is running.  Re-run
   once it is quiet; nothing further was changed."
  fi
  [ -f "$src" ] || halt "wharf source vanished: $src"

  journal "INTENT" "$dest" "$want"

  ddir="$(dirname -- "$dest")"
  mkdir -p -- "$ddir" || halt "could not create $ddir"
  n=0; tmp="$ddir/.sync_tmp.$BUNDLE_ID.$n"
  while [ -e "$tmp" ]; do n=$((n + 1)); tmp="$ddir/.sync_tmp.$BUNDLE_ID.$n"; done

  # (1) copy onto the destination's OWN filesystem, so (5) can be an atomic rename.
  cp -- "$src" "$tmp" || { rm -f -- "$tmp"; halt "copy failed: $src -> $tmp"; }
  # (2) flush, then (3) verify what actually landed, by the row's mode.
  fsync_file "$tmp"; fsync_dir "$ddir"
  got="$(hash_of "$tmp" "$mode")"
  if [ "$got" != "$want" ]; then
    rm -f -- "$tmp"
    # (4) the wharf source and any existing dest are untouched, so this is fully
    # re-runnable once the cause is found.
    halt "verify failed after copy: $dest (want $want, got $got).  Destination untouched."
  fi

  # (5) verified backup FIRST for every overwrite class, then the atomic rename.
  bk=""
  if [ -f "$dest" ]; then
    bk="$BACKUP_DIR/${P_FLAT[i]}"
    # A backup left by an earlier attempt at THIS bundle holds the state before any
    # of it was applied. If the destination has moved on since, overwriting that
    # backup would quietly replace the only copy of the pre-transfer state with a
    # later one. Keep the first -- the same rule archive_manifest() uses in
    # src/sync_check.R.
    if [ -e "$bk" ] && ! cmp -s -- "$dest" "$bk"; then
      rm -f -- "$tmp"
      halt "a backup for $dest already exists from an earlier attempt at this bundle
   and holds DIFFERENT bytes: $LOG_REL/$BUNDLE_ID/backup/${P_FLAT[i]}
   That file is the pre-transfer state and is not being overwritten. Move it aside
   deliberately if you really mean to overwrite $dest again."
    fi
    cp -p -- "$dest" "$bk" || { rm -f -- "$tmp"; halt "could not back up $dest"; }
    fsync_file "$bk"
    bh="$(hash_of "$bk" "$mode")"
    if [ "$bh" != "$now" ]; then
      rm -f -- "$tmp"
      halt "backup of $dest does not match the file it backs up (got $bh, want $now).
   Nothing was overwritten -- an unverified backup is not a backup."
    fi
  fi

  IF_DEST="$dest"; IF_BACKUP="$bk"; IF_OLD="$now"; IF_NEW="$want"; IF_MODE="$mode"
  mv -f -- "$tmp" "$dest" || { rm -f -- "$tmp"; IF_DEST=""; halt "atomic rename failed: $tmp -> $dest"; }
  fsync_dir "$ddir"
  final="$(hash_of "$dest" "$mode")"
  [ "$final" = "$want" ] || halt "post-rename verify failed for $dest (got $final)"
  IF_DEST=""; IF_BACKUP=""; IF_OLD=""; IF_NEW=""; IF_MODE=""

  # (6) only now is the wharf copy redundant.
  rm -f -- "$src" || halt "placed $dest but could not remove $src from the wharf"
  journal "COMMITTED" "$dest" "$want"
  PLACED=$((PLACED + 1))
  say "   $(printf '%-7s' "$cls") $dest"
done

# --- tombstones -----------------------------------------------------------------
for ((j = 0; j < NTOMB; j++)); do
  p="${T_PATH[j]}"
  case "${TCLASS[j]}" in
    GONE)
      [ -n "${DONE[$p]:-}" ] || journal "COMMITTED" "$p" "deleted"
      say "   GONE    $p  (already absent)" ;;
    CONFLICT)
      SKIPPED=$((SKIPPED + 1)); say "   SKIP    $p  (conflict: content differs from the recorded old_hash)" ;;
    DELETE)
      now="$(hash_of "$p" "${T_MODE[j]}")"
      [ "$now" = "${T_HASH[j]}" ] || halt "$p changed between validation and now -- not deleting it"
      journal "INTENT" "$p" "delete"
      bk="$BACKUP_DIR/${p//\//__}"
      if [ -e "$bk" ] && ! cmp -s -- "$p" "$bk"; then
        halt "backup name collision: $bk already holds bytes other than $p"
      fi
      cp -p -- "$p" "$bk" || halt "could not back up $p before deleting it"
      fsync_file "$bk"
      [ "$(hash_of "$bk" "${T_MODE[j]}")" = "$now" ] ||
        halt "backup of $p does not match it -- refusing to delete without a verified backup"
      rm -f -- "$p" || halt "could not delete $p"
      fsync_dir "$(dirname -- "$p")"
      journal "COMMITTED" "$p" "deleted"
      say "   DELETE  $p  (backup in ${LOG_REL}/${BUNDLE_ID}/backup/)" ;;
  esac
done

# --- close out --------------------------------------------------------------------
if [ "$SKIPPED" -gt 0 ]; then
  say ""
  say "INCOMPLETE: $PLACED placed, $SKIPPED skipped."
  say "The baseline was NOT installed and the bundle stays in the wharf -- the tree"
  say "does not match the candidate manifest, so publishing it would make the two"
  say "hosts disagree about what they agreed on.  Resolve the items above and re-run;"
  say "everything already committed is skipped."
  exit 2
fi

# Nothing but control files may be left: a payload file still here means a
# placement silently did not happen.
LEFT=""
for f in "$INBOUND"/*; do
  [ -f "$f" ] || continue
  b="$(basename -- "$f")"
  is_control "$b" && continue
  LEFT="$LEFT $b"
done
[ -z "$LEFT" ] || halt "payload still in the wharf after a clean run:$LEFT"

# Scoped verify: every destination this bundle touched, against the state the
# candidate manifest is about to assert.  Cheap, and it is the last chance to
# notice that the tree and the baseline disagree BEFORE the baseline is published.
BAD=""
for ((i = 0; i < NPAY; i++)); do
  h="$(hash_of "${P_DEST[i]}" "${P_MODE[i]}" 2>/dev/null || echo MISSING)"
  [ "$h" = "${P_HASH[i]}" ] || BAD="$BAD
   ${P_DEST[i]}  (want ${P_HASH[i]}, got $h)"
done
for ((j = 0; j < NTOMB; j++)); do
  [ -e "${T_PATH[j]}" ] && BAD="$BAD
   ${T_PATH[j]}  (tombstoned but still present)"
done
[ -z "$BAD" ] || halt "scoped verify failed after placement:$BAD"

# --- install the baseline (the last atomic step, spec sec 6/9) -------------------
mkdir -p -- "$ROOT/$ARCHIVE_REL"
ARCH="$ROOT/$ARCHIVE_REL/FILE_MANIFEST_epoch${L_EPOCH}.tsv"
if [ -e "$ARCH" ]; then
  # Two manifests claiming one epoch means the counter was reset or a file was
  # hand-edited.  Keep the first -- that is the one other hosts may have synced
  # against.  Same rule as archive_manifest() in src/sync_check.R.
  cmp -s -- "$ARCH" "$MANIFEST" || warn "archive for epoch $L_EPOCH exists and differs from the manifest being replaced; kept the existing archive"
else
  cp -p -- "$MANIFEST" "$ARCH" || halt "could not archive the outgoing baseline to $ARCH"
  [ "$(hash_of "$ARCH" text)" = "$(hash_of "$MANIFEST" text)" ] ||
    { rm -f -- "$ARCH"; halt "archive copy of the outgoing baseline does not verify"; }
  fsync_file "$ARCH"
fi

# Beside the manifest, not in a fixed doc/: same filesystem is what makes the
# rename below atomic (spec sec 8), and the manifest path is configurable.
MDIR="$(dirname -- "$MANIFEST")"
MTMP="$MDIR/.sync_tmp.$BUNDLE_ID.manifest"
cp -- "$INBOUND/MANIFEST_CANDIDATE.tsv" "$MTMP" || { rm -f -- "$MTMP"; halt "could not stage the new baseline"; }
fsync_file "$MTMP"
[ "$(manifest_body_hash "$MTMP")" = "$C_HASH" ] ||
  { rm -f -- "$MTMP"; halt "staged baseline does not verify -- the old one is untouched"; }
mv -f -- "$MTMP" "$MANIFEST" || { rm -f -- "$MTMP"; halt "could not install the new baseline"; }
fsync_dir "$MDIR"
journal "BASELINE_INSTALLED" "$MANIFEST_REL" "epoch=$C_EPOCH $C_HASH"

# --- retire the bundle ------------------------------------------------------------
retire_bundle

say ""
say "SUCCESS"
say "  placed          $PLACED"
say "  deleted         $N_DEL"
say "  baseline        epoch $C_EPOCH  $C_HASH   ($MANIFEST_REL)"
say "  previous kept   $ARCHIVE_REL/FILE_MANIFEST_epoch${L_EPOCH}.tsv"
say "  journal+backups $LOG_REL/$BUNDLE_ID/"
if [ -n "$M_SIF" ]; then
  say "  container       $LOG_REL/$SIF"
fi
if [ "$TB_RETIRED" -eq 1 ]; then
  say "  wharf           bundle dir removed, and to_bianca/ with it -- it was the last"
  say "                  thing in there. Your next upload has to recreate it; most SFTP"
  say "                  clients will, some refuse to make a missing remote parent."
else
  say "  wharf           bundle dir removed (to_bianca/ kept -- something else is in it)"
fi
say ""
# The placement is complete: from here on an error is the CHECK's, not the
# placement's, so phase C makes the messages and the journal say that.
PHASE="C"
tree_verify "$C_EPOCH"
say "Next: the workstation needs epoch $C_EPOCH before its next push. A review bundle carries"
say "      it home; if none is going anyway, run  Rscript src/postrun.R --pack  here, carry"
say "      that bundle home and run  Rscript src/stage_review.R --apply  there (D27)."
if [ "$TV_FATAL" -eq 1 ]; then
  exit 5
fi
exit 0
