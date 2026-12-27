#!/usr/bin/env bash
# No Dynamo container is left, so the GPU and port 8300 are free for module 7.
ID=m6-containers-stopped
source "$(dirname "$0")/lib.sh"
need docker
left="$(docker ps -a --filter 'name=^nv-dynamo-' --format '{{.Names}}' 2> /dev/null)" || skip "the Docker daemon does not answer"
[[ -z "$left" ]] || fail "the container $(echo "$left" | tr '\n' ' ')still exists; run: bash dynamo/local/stop.sh all"
pass
