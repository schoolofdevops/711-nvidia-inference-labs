#!/usr/bin/env bash
# llm/trtllm-noreuse/start.sh: the TensorRT-LLM server with KV cache reuse turned OFF, on port 8200.
#   bash llm/trtllm-noreuse/start.sh [--track small|real] [--print-settings] [--dry-run]
source "$(dirname "$0")/../lib.sh"
llm_init "$@"

llm_print_settings_if_asked \
  "served_model_name=assistant" \
  "model=$LLM_TRACK_MODEL" \
  "port=8200" \
  "context_limit_tokens=$LLM_CTX" \
  "kv_cache_free_gpu_memory_fraction=$TRTLLM_KV" \
  "max_batch_size=$TRTLLM_BATCH" \
  "max_num_tokens=$TRTLLM_TOKENS" \
  "kv_cache_reuse=off"

llm_run nv-trtllm 8200 "$TRTLLM_IMAGE" --ulimit memlock=-1 --ulimit stack=67108864 \
  -v "$NV_LAB/llm/trtllm-noreuse/reuse-off.yaml:/opt/reuse-off.yaml:ro" -- \
  trtllm-serve "$LLM_TRACK_MODEL" \
  --host 0.0.0.0 --port 8200 \
  --served_model_name assistant \
  --max_seq_len "$LLM_CTX" \
  --max_batch_size "$TRTLLM_BATCH" \
  --max_num_tokens "$TRTLLM_TOKENS" \
  --kv_cache_free_gpu_memory_fraction "$TRTLLM_KV" \
  --extra_llm_api_options /opt/reuse-off.yaml
