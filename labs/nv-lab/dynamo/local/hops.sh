#!/usr/bin/env bash
# dynamo/local/hops.sh: the frontend's log lines for one request, one hop a line.
#
#   bash dynamo/local/hops.sh <request-id> [--save results/m6] [--container nv-dynamo-frontend]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/../.." && pwd)}"
NV_DOCKER="${NV_DOCKER:-docker}"
rid="${1:-}"; [[ -n "$rid" && "$rid" != --* ]] || { echo "usage: hops.sh <request-id> [--save DIR] [--container NAME]" >&2; exit 2; }
shift
c=nv-dynamo-frontend; args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --container) c="$2"; shift 2 ;;
    --save) args+=(--save "$2"); shift 2 ;;
    *) echo "unknown argument $1" >&2; exit 2 ;;
  esac
done
if [[ -n "${NV_PYTHON:-}" ]]; then py=($NV_PYTHON); else py=(uv run --no-project python); fi
export NV_LAB
"$NV_DOCKER" logs "$c" 2>&1 | "${py[@]}" "$HERE/hops.py" "$rid" ${args[@]+"${args[@]}"}
exit "${PIPESTATUS[1]}"
