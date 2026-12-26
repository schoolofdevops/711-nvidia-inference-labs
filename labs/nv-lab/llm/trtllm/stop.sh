#!/usr/bin/env bash
# llm/trtllm/stop.sh: remove the TensorRT-LLM container and wait until the GPU is free.
source "$(dirname "$0")/../lib.sh"
llm_stop nv-trtllm
