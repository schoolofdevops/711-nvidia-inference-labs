#!/usr/bin/env bash
# The Triton container of section 1 is gone, so module 2 can use ports 8000 to 8002.
ID=m1-server-stopped
source "$(dirname "$0")/lib.sh"
need docker
left="$(docker ps -a --filter 'name=^nv-triton$' --format '{{.Names}}' 2> /dev/null)" || skip "the Docker daemon does not answer"
[[ -z "$left" ]] || fail "the container nv-triton still exists; remove it with: docker rm -f nv-triton"
pass
