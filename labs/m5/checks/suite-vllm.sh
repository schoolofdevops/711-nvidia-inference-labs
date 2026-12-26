#!/usr/bin/env bash
# The behaviour suite ran against vLLM and left a complete result file.
ID=m5-suite-vllm
source "$(dirname "$0")/lib.sh"
need jq
source "$(dirname "$0")/suite-lib.sh"
suite_ok vllm
pass
