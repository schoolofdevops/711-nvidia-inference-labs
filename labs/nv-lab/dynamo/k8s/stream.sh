#!/usr/bin/env bash
# dynamo/k8s/stream.sh: the streaming client of module 7. One long streamed answer (1500 tokens) from the frontend on
# localhost:8300, every chunk logged with the time it arrived and the worker that sent it. Runs until the stream ends.
#
#   bash dynamo/k8s/stream.sh <off|on|structured>
#
# Writes results/m7/client-migration-<mode>.log (structured: client-structured-output.log), the marker file
# results/m7/first-chunk-<mode>.json that lose-worker.sh waits for, and a sidecar <log>.meta.json with the result envelope.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/../.." && pwd)}"
mode="${1:-}"
case "$mode" in
  off | on) log="client-migration-$mode.log"; extra=() ;;
  structured) log="client-structured-output.log"; extra=(--structured) ;;
  *) echo "usage: stream.sh <off|on|structured>" >&2; exit 2 ;;
esac
mkdir -p "$NV_LAB/results/m7"; rm -f "$NV_LAB/results/m7/first-chunk-$mode.json"
cd "$NV_LAB" || exit 2
exec "${NV_PYTHON:-python3}" dynamo/k8s/stream.py --mode "$mode" --max-tokens 1500 --timeout 180 \
  --log "results/m7/$log" --marker "results/m7/first-chunk-$mode.json" "${extra[@]}"
