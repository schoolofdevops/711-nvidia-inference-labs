#!/usr/bin/env bash
# llm/vllm/stop.sh: remove the vLLM container and wait until the GPU is free.
source "$(dirname "$0")/../lib.sh"
llm_stop nv-vllm
