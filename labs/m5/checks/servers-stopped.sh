#!/usr/bin/env bash
# No engine container of this module is left, so the GPU and ports 8100 and 8200 are free for module 6.
ID=m5-servers-stopped
source "$(dirname "$0")/lib.sh"
need docker
left="$(docker ps -a --filter 'name=^nv-vllm$' --filter 'name=^nv-trtllm$' --format '{{.Names}}' 2> /dev/null)" || skip "the Docker daemon does not answer"
[[ -z "$left" ]] || fail "the container $(echo "$left" | tr '\n' ' ')still exists; run: scripts/reset.sh"
pass
