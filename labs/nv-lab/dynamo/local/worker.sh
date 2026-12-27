#!/usr/bin/env bash
# dynamo/local/worker.sh: one real Dynamo worker (an engine plus Dynamo's worker wrapper) for the frontend on port 8300.
#
#   bash dynamo/local/worker.sh vllm|trtllm [--slot 1|2] [--gpu <index>] [--print-settings] [--dry-run]
#
# The worker serves the small model under the name assistant and registers itself with --discovery-backend file: it writes
# an entry into the discovery folder, and the frontend, which watches the same folder, starts routing to it. One language-model
# server holds the GPU at a time, so remove the running worker (bash dynamo/local/stop.sh worker) before starting the other engine.
# --slot 2 and --gpu are for a second real worker on a machine with two GPUs (the instructor's session).
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
engine="${1:-}"; [[ "$engine" == vllm || "$engine" == trtllm ]] || { echo "usage: worker.sh vllm|trtllm [--slot 1|2] [--gpu N] [--print-settings] [--dry-run]" >&2; exit 2; }
shift
slot=1; gpu=all; ask=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --slot) [[ $# -ge 2 ]] || exit 2; slot="$2"; shift 2 ;;
    --gpu) [[ $# -ge 2 ]] || exit 2; gpu="device=$2"; shift 2 ;;
    --print-settings) ask=1; shift ;;
    --dry-run) NV_DRY_RUN=1; shift ;;
    *) echo "unknown argument $1" >&2; exit 2 ;;
  esac
done
dyn_env
name=nv-dynamo-worker; sysport=8081
[[ "$slot" == 2 ]] && { name=nv-dynamo-worker-2; sysport=8082; }

if [[ "$engine" == vllm ]]; then
  image="$DYNAMO_VLLM_IMAGE"
  dyn_print_if_asked "$ask" "engine=vllm" "served_model_name=assistant" "model=$LLM_MODEL" "discovery_backend=file" \
    "context_limit_tokens=$LLM_CTX_small" "gpu_memory_utilization=0.5" "kv_cache_events=off" "image=$image"
  prog=(python3 -m dynamo.vllm --model "$LLM_MODEL" --discovery-backend file --gpu-memory-utilization 0.5
        --max-model-len "$LLM_CTX_small" --served-model-name assistant --kv-events-config '{"enable_kv_cache_events":false}')
else
  image="$DYNAMO_TRTLLM_IMAGE"
  # VERSION-SENSITIVE: the engine settings file ships inside the image; this is the path the probe ran.
  engine_cfg=/workspace/examples/backends/trtllm/engine_configs/qwen3/agg.yaml
  dyn_print_if_asked "$ask" "engine=trtllm" "served_model_name=assistant" "model=$LLM_MODEL" "discovery_backend=file" \
    "engine_settings_file=$engine_cfg" "image=$image"
  prog=(python3 -m dynamo.trtllm --model-path "$LLM_MODEL" --served-model-name assistant --discovery-backend file
        --modality text --extra-engine-args "$engine_cfg")
fi

dyn_run "$name" "$image" "$gpu" -e "DYN_SYSTEM_PORT=$sysport" -- "${prog[@]}" || exit 1
[[ "${NV_DRY_RUN:-0}" == 1 ]] && exit 0
# A removed worker's entries stay in the folder until they expire (about 10 seconds), so "assistant is listed" can be an old
# answer. Count instances instead: this worker has registered when one more instance is in the folder.
running=0; for c in nv-dynamo-worker nv-dynamo-worker-2; do [[ "$(dyn_running $c)" == true ]] && running=$((running + 1)); done
dyn_wait_workers "$running" "${NV_READY_TIMEOUT:-900}" "$name" || { "$NV_DOCKER" rm -f "$name" > /dev/null 2>&1; exit 1; }
echo "$name serves assistant ($engine) behind port $DYN_PORT"
