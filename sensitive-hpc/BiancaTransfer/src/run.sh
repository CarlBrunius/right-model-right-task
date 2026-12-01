#!/usr/bin/env bash
# =============================================================================
# src/run.sh -- run a BiancaTransfer tool inside its container (D35).
#
# USAGE (from the PROJECT ROOT):
#   bash src/run.sh <tool> [args...]
#   tool: preflight | sync_check | pack_transfer | postrun | stage_review | move | tests
#   tests runs src/tests/run_tests.R, or tests/run_tests.R where there is no src/tests
#
# The engine is the first that works, in this order:
#   1. apptainer or singularity, with BT_SIF (default archive/transfer_log/transfer.sif),
#      pulled and hash-checked on first use
#   2. docker, with the image built from environment.yml
#   3. conda, with an environment named transfer (conda create -n transfer --file conda.lock)
#
# This runs on the host, before any container, so it keeps to plain bash and
# does not read sync.conf.
# shortcut: BT_SIF assumes the shipped log_dir and docker mounts only the project
# root; set BT_SIF, or use apptainer, when log_dir or the wharf live elsewhere.
# =============================================================================
set -eu

IMAGE="community.wave.seqera.io/library/transfer:fdfa0209ceedb536"
SIF="${BT_SIF:-archive/transfer_log/transfer.sif}"
SIF_REF="oras://community.wave.seqera.io/library/transfer:02d5289009f0c05d"
SIF_SHA256="8665f17e8757016aa9bba20718f30ffd6fb47cb42d41de32f8ef37d631e5b830"

usage() { sed -n '5,14p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
[ "$#" -ge 1 ] || usage
tool="$1"; shift
case "$tool" in
  preflight|sync_check|pack_transfer|postrun|stage_review) set -- Rscript "src/$tool.R" "$@" ;;
  move)  set -- bash src/move.sh "$@" ;;
  tests) t=src/tests/run_tests.R; [ -f "$t" ] || t=tests/run_tests.R; set -- Rscript "$t" "$@" ;;
  *)     echo "run.sh: unknown tool '$tool'" >&2; usage ;;
esac

sif_engine=""
for e in apptainer singularity; do
  command -v "$e" >/dev/null 2>&1 && { sif_engine="$e"; break; }
done

if [ -n "$sif_engine" ] && [ ! -f "$SIF" ]; then
  # Kept only if its hash is the pinned one; Bianca has no network and gets it in a bundle (D34).
  mkdir -p "$(dirname "$SIF")"
  rm -f "$SIF.part"
  "$sif_engine" pull "$SIF.part" "$SIF_REF"
  got="$(sha256sum "$SIF.part")"; got="${got%% *}"
  if [ "$got" != "$SIF_SHA256" ]; then
    rm -f "$SIF.part"
    echo "run.sh: HALT: the image pulled from $SIF_REF has sha256 $got, not the pinned $SIF_SHA256." >&2
    exit 1
  fi
  mv "$SIF.part" "$SIF"
fi

if [ -f "$SIF" ] && [ -n "$sif_engine" ]; then
  # Bianca's wharf lives under /proj, outside the project root.
  bind=""
  [ -d /proj ] && bind="-B /proj"
  exec "$sif_engine" exec $bind "$SIF" "$@"
elif command -v docker >/dev/null 2>&1; then
  # Mounted under its own folder name: wd_local is checked against it.
  dir="/work/${PWD##*/}"
  exec docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD:$dir" -w "$dir" "$IMAGE" "$@"
elif command -v conda >/dev/null 2>&1; then
  exec conda run --no-capture-output -n transfer "$@"
fi
echo "run.sh: no container engine found: need apptainer or singularity with $SIF, docker, or conda." >&2
echo "        See README.md, \"Running in a container\"." >&2
exit 1
