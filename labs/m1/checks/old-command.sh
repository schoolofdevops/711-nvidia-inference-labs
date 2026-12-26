#!/usr/bin/env bash
# The build command of older TensorRT-LLM tutorials is not in the pinned release: it ends with exit code 127.
ID=m1-old-command-gone
source "$(dirname "$0")/lib.sh"
need docker
[[ -r "$NV_LAB/pins.env" ]] || skip "cannot read pins.env"
# shellcheck disable=SC1091
source "$NV_LAB/pins.env"
docker image inspect "$TRTLLM_IMAGE" > /dev/null 2>&1 || skip "the image TRTLLM_IMAGE is not pulled on this host (it belongs to the one-gpu path)"
docker run --rm --entrypoint bash "$TRTLLM_IMAGE" -c \
  'trtllm-build --checkpoint_dir ./tllm_checkpoint_1gpu_fp16 --output_dir ./trt_engines/fp16/1-gpu --gemm_plugin float16' > /dev/null 2>&1
code=$?
[[ $code -eq 127 ]] || fail "the tutorial command ended with exit code $code on the pinned release; 127 (command not found) was expected"
pass
