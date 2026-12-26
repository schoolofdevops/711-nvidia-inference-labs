#!/usr/bin/env bash
# llm/vllm/start.sh: the prepared vLLM baseline for the model served as assistant, on port 8100.
#
#   bash llm/vllm/start.sh [--track small|real] [--print-settings] [--dry-run]
#
# One engine holds the GPU at a time: stop the other one first (bash llm/trtllm/stop.sh), or run scripts/reset.sh.
source "$(dirname "$0")/../lib.sh"
llm_init "$@"                      # reads pins.env and tracks.env; sets LLM_TRACK_MODEL, LLM_CTX, VLLM_MEM

# Every setting this file chooses, so the paired comparison can record it (bash llm/vllm/start.sh --print-settings).
llm_print_settings_if_asked \
  "served_model_name=assistant" \
  "model=$LLM_TRACK_MODEL" \
  "port=8100" \
  "context_limit_tokens=$LLM_CTX" \
  "gpu_memory_utilization=$VLLM_MEM"

# The server is told the same name as every other engine in this course, so a client never changes when the engine does.
llm_run nv-vllm 8100 "$VLLM_IMAGE" -- \
  --model "$LLM_TRACK_MODEL" \
  --served-model-name assistant \
  --max-model-len "$LLM_CTX" \
  --gpu-memory-utilization "$VLLM_MEM" \
  --port 8100
