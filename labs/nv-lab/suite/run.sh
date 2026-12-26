#!/usr/bin/env bash
# suite/run.sh: the behaviour suite for the support assistant, against one endpoint.
#
#   bash suite/run.sh --endpoint http://localhost:8200/v1 [--model assistant] [--track small|real] [--label trtllm]
#                     [--path one-gpu] [--strict] --out results/m5/suite-trtllm.json
#
# Prints one line a case (PASS or FAIL, then the case id) and a summary line, and writes the result file with the
# envelope every result carries (origin, path, track, gpu, pins_sha, seed, started_at, sample_size, errors).
# Exit 0: the suite ran (a failed case is a result, not an error). 1: a case failed and --strict was given.
# 2: the endpoint could not be reached, or the arguments are wrong. NV_ORIGIN=instructor-trace marks an instructor's run.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"

args=("$@")
have() { local x; for x in "${args[@]}"; do [[ "$x" == "$1" ]] && return 0; done; return 1; }
if [[ $# -eq 0 ]] || ! have --endpoint || ! have --out; then
  echo "usage: bash suite/run.sh --endpoint URL [--model assistant] [--track small|real] [--label NAME] [--path P] [--strict] --out FILE" >&2
  exit 2
fi
if [[ -n "${NV_PYTHON:-}" ]]; then py=($NV_PYTHON); else py=(uv run --no-project python); fi
"${py[@]}" "$HERE/behave.py" "$@"
rc=$?
[[ $rc -eq 2 ]] && exit 2
exit $rc
