#!/usr/bin/env bash
# dynamo/planner/aisim.sh: run the planner's simulator (aisimulate) inside the dynamo-planner image. No GPU, only Docker.
#
#   bash dynamo/planner/aisim.sh init --hardware l40s --no-models
#   bash dynamo/planner/aisim.sh predict --stack dynamo -c dynamo/k8s/planner.yaml --output-dir results/m8/runs/planner --overwrite --capture-per-request
#
# Every argument goes to aisimulate as written. The folder nv-lab is mounted at /work, so paths are relative to it. The image is
# minimal (sh and python3 only) and runs as user dynamo (uid 1000), so the folders it writes to are made writable first.
# NV_DRY_RUN=1 prints the docker command and runs nothing.
set -euo pipefail
NV_LAB="${NV_LAB:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
set -a; source "$NV_LAB/pins.env"; set +a
[[ -n "${DYNAMO_PLANNER_IMAGE:-}" ]] || { echo "aisim.sh: DYNAMO_PLANNER_IMAGE is not set in pins.env" >&2; exit 2; }
mkdir -p "$NV_LAB/.cache/aisim" "$NV_LAB/.cache/hf" "$NV_LAB/results/m8"
chmod -R a+rwX "$NV_LAB/.cache/aisim" "$NV_LAB/.cache/hf" "$NV_LAB/results/m8" 2> /dev/null || true
cmd=(${NV_DOCKER:-docker} run --rm --entrypoint "" -e CUDA_VISIBLE_DEVICES= -e HF_HOME=/home/dynamo/.cache/huggingface
  -v "$NV_LAB:/work" -v "$NV_LAB/.cache/aisim:/home/dynamo/.cache/aisim" -v "$NV_LAB/.cache/hf:/home/dynamo/.cache/huggingface"
  "$DYNAMO_PLANNER_IMAGE" sh -c 'cd /work && exec aisimulate "$@"' sh "$@")
if [[ "${NV_DRY_RUN:-0}" == 1 ]]; then printf '%q ' "${cmd[@]}"; echo; exit 0; fi
"${cmd[@]}" 2>&1 | /usr/bin/grep -v -E 'HTTP Request|NOTICE|HF_TOKEN' || true
exit "${PIPESTATUS[0]}"
