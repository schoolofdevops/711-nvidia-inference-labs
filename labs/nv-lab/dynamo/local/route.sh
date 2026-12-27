#!/usr/bin/env bash
# dynamo/local/route.sh: send one repeated long prefix through the frontend and record which worker served each request.
#
#   bash dynamo/local/route.sh --router-mode kv --predict same-worker|alternate|mixed --out results/m6/routing.json
#   bash dynamo/local/route.sh --control --router-mode round-robin --into results/m6/routing.json
#   bash dynamo/local/route.sh --observe --label loss --n 25 --sleep 1 --out results/m6/loss.json
#
# See route.py for the fields of the result file. Run it from the nv-lab folder.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export NV_LAB="${NV_LAB:-$(cd "$HERE/../.." && pwd)}"
if [[ -n "${NV_PYTHON:-}" ]]; then py=($NV_PYTHON); else py=(uv run --no-project python); fi
"${py[@]}" "$HERE/route.py" "$@"
