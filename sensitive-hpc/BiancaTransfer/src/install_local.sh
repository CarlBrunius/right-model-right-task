#!/usr/bin/env bash
# =============================================================================
# src/install_local.sh -- T-01, the workstation half: set up a new project root.
#
#   bash src/install_local.sh --user=<uppmax-user> --project=<naiss-project> \
#                             --local-dir=<new folder> --bianca-dir=<workdir on Bianca>
#
# Replaces step 0's workstation commands and its hand edits with one call:
#
#   1. creates <new folder> with the four tracked dirs (analysis src doc results);
#   2. COPIES the tool into it -- src/ (without tests/ and without this script),
#      sync.conf, and the three policy files. A copy, not a clone: the new root has
#      no .git and no remote, so a filled doc/identifiers.tsv is never one
#      `git push` away from a shared repository ("Using this for real work");
#   3. installs the policy files EMPTY (comment block and header row only), even
#      when the tree it copies from has rows in them -- a shape copied from
#      another study looks configured and protects nothing (D9);
#   4. writes the four identity labels into sync.conf and leaves wharf_bianca in
#      its {placeholder} form;
#   5. stages src/install_bianca.sh at the new root, for the first upload;
#   6. runs src/preflight.R in the new root and prints the resolved wharf.
#
# It refuses (HALT, nothing written) on a missing value, a value that could not
# sit safely in a path, or a target folder that already holds anything. A
# project id or username that LOOKS wrong is a WARN, not a refusal: an unusual
# id may be real, and the operator decides.
#
# Runs under the bash macOS ships (3.2): it is the first thing run, before a
# newer bash can be assumed. So: no associative arrays, no ${x,,}, no arrays
# expanded under set -u, and no pipe into a reader that can exit early.
#
# Exit: 0 installed and preflight 0 FAIL; 2 refused (nothing written);
#       3 installed, but preflight could not run or reported a FAIL.
# Rscript is taken from $RSCRIPT if set, otherwise from PATH.
# =============================================================================
set -u

halt() { printf 'HALT: %s\n' "$*" >&2; exit 2; }
warn() { printf '  WARN  %s\n' "$*"; }

usage() {
  echo "usage: bash src/install_local.sh --user=<uppmax-user> --project=<naiss-project> \\"
  echo "                                 --local-dir=<new folder> [--bianca-dir=<workdir on Bianca>]"
  echo
  echo "  --user        your plain UPPMAX username (the one you ssh with)"
  echo "  --project     your allocation, e.g. naiss2026-1-123"
  echo "  --local-dir   the new project folder on this computer; must be absent or empty"
  echo "  --bianca-dir  the folder you will work in on Bianca: a name (created as"
  echo "                /proj/<project>/<name>) or a full path (e.g. /proj/<project>/sub/<name>)."
  echo "                Optional: wd_bianca may stay empty until you know it."
}

# --- arguments: --key=value or --key value ----------------------------------------
U=""; P=""; WB=""; LOCAL_DIR=""
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --user=*)       U="${1#*=}" ;;
    --project=*)    P="${1#*=}" ;;
    --bianca-dir=*) WB="${1#*=}" ;;
    --local-dir=*)       LOCAL_DIR="${1#*=}" ;;
    --user|--project|--bianca-dir|--local-dir)
      [ $# -ge 2 ] || halt "$1 needs a value"
      case "$1" in
        --user) U="$2" ;; --project) P="$2" ;; --bianca-dir) WB="$2" ;; --local-dir) LOCAL_DIR="$2" ;;
      esac
      shift ;;
    *) usage >&2; halt "unknown argument: $1" ;;
  esac
  shift
done

[ -n "$U" ]    || { usage >&2; halt "--user is required (your plain UPPMAX username)"; }
[ -n "$P" ]    || { usage >&2; halt "--project is required (e.g. naiss2026-1-123)"; }
[ -n "$LOCAL_DIR" ] || { usage >&2; halt "--local-dir is required (the new project folder)"; }

# The shell expands ~ only at the start of a word, so `--local-dir=~/x` arrives
# with a literal ~ and would create a folder named "~" here. Expand it ourselves.
case "$LOCAL_DIR" in
  "~")   LOCAL_DIR="$HOME" ;;
  "~/"*) LOCAL_DIR="$HOME/${LOCAL_DIR#"~/"}" ;;
  "~"*)  halt "--local-dir '$LOCAL_DIR': only ~/ (your own home) is understood -- give the full path" ;;
esac

# Each value lands in a path (the wharf is built from two of them) and in
# sync.conf, which has no quoting. So: one plain token, nothing else.
safe_token() {
  case "$2" in
    *[!A-Za-z0-9._-]*) halt "$1 '$2' may hold only letters, digits, '.', '_' and '-'" ;;
    .*) halt "$1 '$2' may not start with '.'" ;;
  esac
}
safe_token --user "$U"
safe_token --project "$P"

# --bianca-dir: a name, or a full path on Bianca. wd_bianca in sync.conf is only a
# LABEL compared with the folder you stand in (preflight), so it gets the last
# component; a full path travels to install_bianca.sh as --target instead.
WB_PATH=""
case "$WB" in
  "") : ;;
  "~"*) halt "--bianca-dir '$WB': ~ would mean this computer's home, not Bianca's -- give the full path, e.g. /proj/$P/<folder>" ;;
  /*)
    case "$WB" in
      *[!A-Za-z0-9._/-]*) halt "--bianca-dir '$WB' may hold only letters, digits, '.', '_', '-' and '/'" ;;
      */../*|*/..|*/./*|*/.|*//*) halt "--bianca-dir '$WB': no '..', '.' or '//' in the path" ;;
    esac
    WB_PATH="${WB%/}"
    WB="$(basename "$WB_PATH")"
    safe_token "--bianca-dir's last folder" "$WB"
    case "$WB_PATH" in
      "/proj/$P/"*) : ;;
      *) warn "--bianca-dir '$WB_PATH' is not under /proj/$P/ -- project files on Bianca normally live there." ;;
    esac ;;
  *) safe_token --bianca-dir "$WB" ;;
esac

# --- where the tool is copied FROM: the tree this script sits in --------------------
SELF_DIR="$(cd "$(dirname "$0")" && pwd -P)" || halt "cannot resolve this script's folder"
SRC_ROOT="$(dirname "$SELF_DIR")"
[ -f "$SRC_ROOT/sync.conf" ] && [ -f "$SELF_DIR/preflight.R" ] && [ -f "$SELF_DIR/move.sh" ] ||
  halt "$SRC_ROOT does not look like a BiancaTransfer tree (sync.conf, src/preflight.R, src/move.sh)"
POLICY="identifiers.tsv allowlist.tsv sensitivity_overrides.tsv"
for f in $POLICY; do
  [ -f "$SRC_ROOT/doc/$f" ] || halt "the source tree has no doc/$f to copy the template from"
done

# --- where it goes ----------------------------------------------------------------
if [ -e "$LOCAL_DIR" ]; then
  [ -d "$LOCAL_DIR" ] || halt "$LOCAL_DIR exists and is not a folder"
  for x in "$LOCAL_DIR"/* "$LOCAL_DIR"/.[!.]* "$LOCAL_DIR"/..?*; do
    [ -e "$x" ] && halt "$LOCAL_DIR is not empty -- the installer only creates a NEW project root. Choose a new folder."
  done
fi

# --- plausibility: warn, never refuse -------------------------------------------------
echo "install_local -- a new BiancaTransfer project root"
case "$P" in
  naiss[0-9][0-9][0-9][0-9]-[0-9]*-[0-9]*|sens[0-9]*) : ;;
  naiss-[0-9][0-9][0-9][0-9]-*)
    warn "project '$P' does not look like a NAISS id -- did you mean naiss${P#naiss-}? The wharf path is built from it." ;;
  *) warn "project '$P' does not look like naissYYYY-N-NNN (or an older sensYYYYNNN). The wharf path is built from it -- check it in SUPR." ;;
esac
case "$U" in
  *-naiss*|*-sens[0-9]*)
    warn "user '$U' looks like the <user>-<project> SFTP login. sync.conf wants your plain UPPMAX username, the one you ssh with." ;;
esac
case "$LOCAL_DIR" in
  *" "*) warn "'$LOCAL_DIR' has a space in its path. The tool is tested from paths without one; prefer such a folder." ;;
esac

# --- build it --------------------------------------------------------------------------
mkdir -p "$LOCAL_DIR" || halt "cannot create $LOCAL_DIR"
DEST="$(cd "$LOCAL_DIR" && pwd -P)" || halt "cannot enter $LOCAL_DIR"
WL="$(basename "$DEST")"
for d in analysis src doc results; do
  mkdir -p "$DEST/$d" || halt "cannot create $DEST/$d"
done

n=0
for f in "$SELF_DIR"/*.R "$SELF_DIR"/*.sh; do
  [ -f "$f" ] || continue
  case "$(basename "$f")" in install_*.sh) continue ;; esac
  cp -p "$f" "$DEST/src/" || halt "could not copy $f"
  n=$((n + 1))
done
# The Bianca half travels with the first upload. It sits at the root, outside every
# tracked dir, so it never enters a baseline; delete it once Bianca is set up.
[ -f "$SELF_DIR/install_bianca.sh" ] || halt "the source tree has no src/install_bianca.sh to stage for Bianca"
cp -p "$SELF_DIR/install_bianca.sh" "$DEST/install_bianca.sh" || halt "could not copy install_bianca.sh"

# Policy templates: the comment block and the FIRST non-comment line (the header),
# nothing after it. Rows in the source are reported, never carried.
for f in $POLICY; do
  awk 'BEGIN { hdr = 0 }
       /^[[:space:]]*(#|$)/ { print; next }
       hdr == 0 { print; hdr = 1; next }' "$SRC_ROOT/doc/$f" > "$DEST/doc/$f" ||
    halt "could not write doc/$f"
  rows=$(awk '!/^[[:space:]]*(#|$)/ { c++ } END { print (c > 0 ? c - 1 : 0) }' "$SRC_ROOT/doc/$f")
  if [ "$rows" -gt 0 ]; then
    echo "  NOTE  doc/$f: $rows row(s) in the source tree were not copied -- policy is per project; fill in your own."
  fi
done

# sync.conf: the four identity labels, and wharf_bianca back to its template.
WHARF_T='/proj/nobackup/{naiss_project}/wharf/{uppmax_user}/{uppmax_user}-{naiss_project}'
awk -v u="$U" -v p="$P" -v wl="$WL" -v wb="$WB" -v wt="$WHARF_T" '
  function put(k, v) { printf "%-13s = %s\n", k, v }
  /^[[:space:]]*uppmax_user[[:space:]]*=/   { put("uppmax_user", u);   next }
  /^[[:space:]]*naiss_project[[:space:]]*=/ { put("naiss_project", p); next }
  /^[[:space:]]*wd_local[[:space:]]*=/      { put("wd_local", wl);     next }
  /^[[:space:]]*wd_bianca[[:space:]]*=/     { if (wb == "") print "wd_bianca     ="; else put("wd_bianca", wb); next }
  /^[[:space:]]*wharf_bianca[[:space:]]*=/  { put("wharf_bianca", wt); next }
  { print }' "$SRC_ROOT/sync.conf" > "$DEST/sync.conf" || halt "could not write sync.conf"
for k in uppmax_user naiss_project wd_local wd_bianca wharf_bianca; do
  grep "^$k[[:space:]]*=" "$DEST/sync.conf" > /dev/null ||
    halt "the source sync.conf has no '$k' line, so it was not set -- add it and re-run"
done

echo "  created  $DEST"
echo "           analysis/ src/ ($n tool files) doc/ (3 empty policy files) results/ sync.conf"
echo "           uppmax_user = $U, naiss_project = $P, wd_local = $WL, wd_bianca = ${WB:-(empty)}"
[ -z "$WB_PATH" ] || echo "           Bianca folder: $WB_PATH (passed to install_bianca.sh as --target)"

# --- preflight, in the new root ----------------------------------------------------------
RS="${RSCRIPT:-}"
[ -n "$RS" ] || RS="$(command -v Rscript 2>/dev/null || true)"
if [ -z "$RS" ]; then
  echo
  echo "Installed, but NOT checked: Rscript was not found (set RSCRIPT=/path/to/Rscript)."
  echo "Run it yourself:  cd $DEST && Rscript src/preflight.R"
  exit 3
fi
LOG="$(mktemp "${TMPDIR:-/tmp}/install_local.XXXXXX")" || halt "cannot create a temp file"
echo
echo "preflight (in $DEST):"
( cd "$DEST" && "$RS" src/preflight.R ) > "$LOG" 2>&1
PF=$?
cat "$LOG"
WHARF_LINE="$(grep 'wharf bianca:' "$LOG")"
SUMMARY="$(grep -E '^[0-9]+ pass, [0-9]+ warn, [0-9]+ FAIL' "$LOG")"
rm -f "$LOG"

echo
if [ "$PF" -ne 0 ]; then
  echo "Installed, but preflight reported a FAIL (exit $PF) -- read the screen above."
  exit 3
fi
echo "Installed: $SUMMARY. Three WARNs are expected here (no baseline yet, empty identifiers.tsv, no archive/)."
echo "Check the resolved wharf before you upload anything:"
echo "  $WHARF_LINE"
echo
echo "Next: upload to your Bianca wharf (command-line sftp is binary; set a GUI client to binary)"
echo "  cd $DEST"
echo "  sftp $U@bianca-sftp.uppmax.uu.se"
echo "  sftp> put -r src"
echo "  sftp> put -r doc"
echo "  sftp> put sync.conf"
echo "  sftp> put install_bianca.sh"
TGT=""; [ -z "$WB_PATH" ] || TGT=" --target=$WB_PATH"
echo "then on Bianca:"
echo "  bash ${WHARF_LINE#*wharf bianca: }/install_bianca.sh$TGT            # dry run"
echo "  bash ${WHARF_LINE#*wharf bianca: }/install_bianca.sh$TGT --apply"
echo "After that, install_bianca.sh in this folder can be deleted."
exit 0
