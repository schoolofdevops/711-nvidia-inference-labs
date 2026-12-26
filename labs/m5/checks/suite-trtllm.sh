#!/usr/bin/env bash
# The behaviour suite ran against TensorRT-LLM and left a complete result file.
ID=m5-suite-trtllm
source "$(dirname "$0")/lib.sh"
need jq
source "$(dirname "$0")/suite-lib.sh"
suite_ok trtllm
pass
