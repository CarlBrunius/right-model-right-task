#!/usr/bin/env bash
# =============================================================================
# src/install_bianca.sh -- T-01, the Bianca half: install the uploaded tool into a
# new project folder and author the first baseline.
#
#   bash <wharf>/install_bianca.sh            # dry run: checks, prints the plan
#   bash <wharf>/install_bianca.sh --apply    # does it
#
# Run it from the wharf it was uploaded to, next to the src/, doc/ and sync.conf
# that src/install_local.sh prepared on the workstation. It replaces step 0's
# "On Bianca" commands:
#
#   1. reads sync.conf with the tool's own bash parser (src/config.sh) and checks
#      that wharf_bianca resolves to THIS folder -- a wrong project id or username
#      shows up here, before anything is written, not at move.sh's containment
#      check two steps later;
#   2. creates /proj/<naiss_project>/<wd_bianca>/ (or the full path given with
#      --target=, whose last folder must be wd_bianca) with the four tracked dirs and
#      COPIES (never mv: the wharf is another filesystem) src/, doc/, sync.conf in,
#      verifying each copy byte for byte;
#   3. removes what it uploaded from the wharf root, itself included -- the wharf
#      root may hold nothing but bundle directories;
#   4. runs src/preflight.R there, and only on 0 FAIL authors epoch 1
#      (sync_check.R write --bootstrap --allow-empty=analysis,results);
#   5. copies FILE_MANIFEST.tsv to the wharf root for the workstation to download.
#
# It refuses (HALT, nothing written) when wharf_bianca does not resolve here, when
# wd_bianca is empty, when the target folder already holds anything, or when the
# wharf root holds anything it did not bring (to_bianca/ and from_bianca/ aside):
# those are someone's files, and preflight would FAIL on them anyway.
#
# Floor: bash 4.2 (Bianca's). R is needed only from step 4, and Bianca's default
# R 3.6.0 serves -- no module load. Rscript is $RSCRIPT if set, otherwise PATH.
# --proj-root=<dir> replaces /proj/<naiss_project>, for a rehearsal on one laptop.
#
# Exit: 0 done (or a clean dry run); 2 refused, nothing written;
#       3 installed, but preflight or the bootstrap failed -- the screen says
#         what to run once it is fixed.
# =============================================================================
set -u

halt() { printf 'HALT: %s\n' "$*" >&2; exit 2; }

APPLY=0; PROJ_ROOT=""; TARGET_ARG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --proj-root=*) PROJ_ROOT="${1#*=}" ;;
    --target=*) TARGET_ARG="${1#*=}" ;;
    -h|--help)
      echo "usage: bash <wharf>/install_bianca.sh [--apply] [--target=<full path>] [--proj-root=<dir>]"
      echo "  no flag      dry run: check everything, print the plan, write nothing"
      echo "  --apply      install, clear the wharf, run preflight, author epoch 1"
      echo "  --target     install into this full path instead of /proj/<naiss_project>/<wd_bianca>;"
      echo "               its last folder must be wd_bianca, and its parent must exist"
      echo "  --proj-root  use <dir> instead of /proj/<naiss_project> (laptop rehearsal)"
      exit 0 ;;
    *) halt "unknown argument: $1 (see --help)" ;;
  esac
  shift
done

# --- 1. what was uploaded, and what sync.conf says -------------------------------------
WHARF="$(cd "$(dirname "$0")" && pwd -P)" || halt "cannot resolve this script's folder"
for x in src doc sync.conf; do
  [ -e "$WHARF/$x" ] || halt "$WHARF has no $x -- upload src/, doc/ and sync.conf from the folder install_local.sh made, next to this script"
done
[ -f "$WHARF/src/config.sh" ] && [ -f "$WHARF/src/preflight.R" ] && [ -f "$WHARF/src/sync_check.R" ] ||
  halt "$WHARF/src is incomplete (config.sh, preflight.R, sync_check.R) -- upload src/ again"

# The tool's own parser, so this reads sync.conf exactly as move.sh will.
# shellcheck source=/dev/null
. "$WHARF/src/config.sh" || halt "could not load src/config.sh"
unset CFG_wharf_bianca
cfg_load "$WHARF/sync.conf" || halt "sync.conf is unusable -- see the message above"
P="${CFG_naiss_project:-}"; WB="${CFG_wd_bianca:-}"; WH="${CFG_wharf_bianca:-}"
[ -n "$P" ]  || halt "sync.conf has no naiss_project"
[ -n "$WB" ] || halt "sync.conf has no wd_bianca -- set it to the folder you want under /proj/$P/ (or re-run install_local.sh with --bianca-dir)"
case "$WH" in
  /*) : ;;
  *) halt "wharf_bianca is '$WH', not an absolute path -- leave it as install_local.sh wrote it" ;;
esac
WH_ABS="$(cd "$WH" 2>/dev/null && pwd -P)" ||
  halt "wharf_bianca resolves to $WH, which does not exist on this host. Check uppmax_user and naiss_project in sync.conf."
[ "$WH_ABS" = "$WHARF" ] ||
  halt "this script is in $WHARF, but sync.conf's wharf_bianca resolves to $WH_ABS. Check uppmax_user and naiss_project, or upload to the right wharf."

# --- the target ---------------------------------------------------------------------------
# `--x=~/y` arrives with a literal ~ (see install_local.sh), so expand it here.
tilde() {
  case "$2" in
    "~")   printf '%s' "$HOME" ;;
    "~/"*) printf '%s' "$HOME/${2#"~/"}" ;;
    "~"*)  halt "$1 '$2': only ~/ (your own home) is understood -- give the full path" ;;
    *)     printf '%s' "$2" ;;
  esac
}
if [ -n "$TARGET_ARG" ]; then
  # A full path. wd_bianca stays the label preflight compares with the folder you
  # stand in, so the path must END in it; and the parent must already exist, so a
  # typo cannot quietly build a tree of new folders.
  [ -z "$PROJ_ROOT" ] || halt "give --target or --proj-root, not both"
  TARGET_ARG="$(tilde --target "$TARGET_ARG")" || exit 2
  case "$TARGET_ARG" in
    /*) : ;;
    *) halt "--target '$TARGET_ARG' must be a full path, starting with /" ;;
  esac
  TARGET_ARG="${TARGET_ARG%/}"
  [ "$(basename "$TARGET_ARG")" = "$WB" ] ||
    halt "--target ends in '$(basename "$TARGET_ARG")' but sync.conf's wd_bianca is '$WB' -- they must match (re-run install_local.sh with --bianca-dir=$TARGET_ARG)"
  TPARENT="$(dirname "$TARGET_ARG")"
  [ -d "$TPARENT" ] || halt "$TPARENT does not exist -- create it first, or check the path"
  TARGET="$(cd "$TPARENT" && pwd -P)/$WB"
  case "$TARGET/" in
    "/proj/$P/"*) : ;;
    *) echo "  WARN  $TARGET is not under /proj/$P/ -- project files on Bianca normally live there." ;;
  esac
else
  [ -n "$PROJ_ROOT" ] || PROJ_ROOT="/proj/$P"
  PROJ_ROOT="$(tilde --proj-root "$PROJ_ROOT")" || exit 2
  [ -d "$PROJ_ROOT" ] || halt "$PROJ_ROOT does not exist -- is naiss_project right?"
  TARGET="$(cd "$PROJ_ROOT" && pwd -P)/$WB"
fi
case "$TARGET/" in "$WHARF"/*) halt "the target $TARGET is inside the wharf" ;; esac
if [ -e "$TARGET" ]; then
  [ -d "$TARGET" ] || halt "$TARGET exists and is not a folder"
  for x in "$TARGET"/* "$TARGET"/.[!.]* "$TARGET"/..?*; do
    [ -e "$x" ] && halt "$TARGET is not empty -- the installer only sets up a NEW project folder"
  done
fi

# --- the wharf root holds only what we brought ----------------------------------------
STRAY=""
for x in "$WHARF"/* "$WHARF"/.[!.]* "$WHARF"/..?*; do
  [ -e "$x" ] || continue
  case "$(basename "$x")" in
    src|doc|sync.conf|install_bianca.sh) : ;;
    to_bianca|from_bianca) [ -d "$x" ] || STRAY="$STRAY $(basename "$x")" ;;
    *) STRAY="$STRAY $(basename "$x")" ;;
  esac
done
[ -z "$STRAY" ] ||
  halt "the wharf root also holds:$STRAY -- not this installer's, so it will not touch them, and preflight FAILs on loose items there. Move them out first (cp, then rm), then re-run."

# --- the plan ------------------------------------------------------------------------------
NSRC=0; for f in "$WHARF"/src/*; do [ -f "$f" ] && NSRC=$((NSRC + 1)); done
NDOC=0; for f in "$WHARF"/doc/*; do [ -f "$f" ] && NDOC=$((NDOC + 1)); done
echo "install_bianca -- the Bianca side of a new BiancaTransfer project"
echo "  wharf     $WHARF   (matches wharf_bianca)"
echo "  target    $TARGET   (wd_bianca = $WB)"
echo "  copy      src/ ($NSRC files), doc/ ($NDOC files), sync.conf; create analysis/ results/"
echo "  then      clear src/ doc/ sync.conf install_bianca.sh from the wharf root"
echo "  then      preflight, and on 0 FAIL: sync_check.R write --bootstrap --allow-empty=analysis,results"
echo "  then      copy doc/FILE_MANIFEST.tsv to the wharf root for you to download"
if [ "$APPLY" -ne 1 ]; then
  echo
  echo "DRY RUN -- nothing written. Re-run with --apply."
  exit 0
fi

# --- 2. install ------------------------------------------------------------------------------
for d in analysis src doc results; do
  mkdir -p "$TARGET/$d" || halt "cannot create $TARGET/$d"
done
for f in "$WHARF"/src/* "$WHARF"/doc/*; do
  [ -f "$f" ] || continue
  sub="$(basename "$(dirname "$f")")"
  cp -p "$f" "$TARGET/$sub/" && cmp -s "$f" "$TARGET/$sub/$(basename "$f")" ||
    halt "copying $sub/$(basename "$f") failed or does not match -- the wharf is untouched; remove $TARGET and re-run"
done
cp -p "$WHARF/sync.conf" "$TARGET/sync.conf" && cmp -s "$WHARF/sync.conf" "$TARGET/sync.conf" ||
  halt "copying sync.conf failed -- the wharf is untouched; remove $TARGET and re-run"
echo
echo "  installed into $TARGET"

# --- 3. clear the wharf root (every copy was verified above) ------------------------------
rm -r "$WHARF/src" "$WHARF/doc" "$WHARF/sync.conf" ||
  halt "could not clear the wharf root -- remove src/ doc/ sync.conf there by hand"
rm -f "$WHARF/install_bianca.sh"
echo "  cleared src/ doc/ sync.conf install_bianca.sh from the wharf root"

# --- 4. preflight, then the first baseline ---------------------------------------------------
RS="${RSCRIPT:-}"
[ -n "$RS" ] || RS="$(command -v Rscript 2>/dev/null || true)"
BOOT="Rscript src/sync_check.R write --bootstrap --allow-empty=analysis,results"
if [ -z "$RS" ]; then
  echo
  echo "Installed, but Rscript was not found. Then, in $TARGET:"
  echo "  Rscript src/preflight.R      # want 0 FAIL"
  echo "  $BOOT"
  exit 3
fi
cd "$TARGET" || halt "cannot enter $TARGET"
echo
echo "preflight (in $TARGET):"
"$RS" src/preflight.R
if [ $? -ne 0 ]; then
  echo
  echo "Installed, but preflight reported a FAIL -- read the screen above. Once fixed, in $TARGET:"
  echo "  $BOOT"
  exit 3
fi
echo
echo "first baseline:"
"$RS" src/sync_check.R write --bootstrap --allow-empty=analysis,results
if [ $? -ne 0 ] || [ ! -f doc/FILE_MANIFEST.tsv ]; then
  echo
  echo "Installed, but the baseline was not written -- read the screen above."
  exit 3
fi

# --- 5. hand the manifest to the workstation ---------------------------------------------------
cp -p doc/FILE_MANIFEST.tsv "$WHARF/FILE_MANIFEST.tsv" ||
  halt "could not copy doc/FILE_MANIFEST.tsv to the wharf -- copy it there by hand"
echo
echo "Done. Bianca holds epoch 1 in $TARGET."
echo "Now, on the workstation, from the project folder install_local.sh made:"
echo "  cd doc"
echo "  sftp ${CFG_uppmax_user:-<uppmax-user>}@bianca-sftp.uppmax.uu.se"
echo "  sftp> get FILE_MANIFEST.tsv"
echo "  sftp> rm FILE_MANIFEST.tsv      # the wharf root must be empty again"
echo "then run  Rscript src/preflight.R  there: want 0 FAIL, 2 WARN."
exit 0
