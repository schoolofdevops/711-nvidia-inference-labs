#!/usr/bin/env bash
# llm/trtllm/start.sh: TensorRT-LLM (trtllm-serve) for the model served as assistant, on port 8200.
#
#   bash llm/trtllm/start.sh [--track small|real] [--print-settings] [--dry-run]
source "$(dirname "$0")/../lib.sh"
llm_init "$@"

llm_print_settings_if_asked \
  "served_model_name=assistant" \
  "model=$LLM_TRACK_MODEL" \
  "port=8200" \
  "context_limit_tokens=$LLM_CTX" \
  "kv_cache_free_gpu_memory_fraction=$TRTLLM_KV" \
  "max_batch_size=$TRTLLM_BATCH" \
  "max_num_tokens=$TRTLLM_TOKENS"

# trtllm-serve takes the model id as its first argument and starts it directly: there is no build step before it.
llm_run nv-trtllm 8200 "$TRTLLM_IMAGE" --ulimit memlock=-1 --ulimit stack=67108864 -- \
  trtllm-serve "$LLM_TRACK_MODEL" \
  --host 0.0.0.0 --port 8200 \
  --served_model_name assistant \
  --max_seq_len "$LLM_CTX" \
  --max_batch_size "$TRTLLM_BATCH" \
  --max_num_tokens "$TRTLLM_TOKENS" \
  --kv_cache_free_gpu_memory_fraction "$TRTLLM_KV"
