#!/usr/bin/env bash
# The Triton container of this module is gone, so ports 8000 to 8002 are free for the next module.
ID=m4-server-stopped
source "$(dirname "$0")/lib.sh"
need docker
left="$(docker ps -a --filter 'name=^nv-triton$' --format '{{.Names}}' 2> /dev/null)" || skip "the Docker daemon does not answer"
[[ -z "$left" ]] || fail "the container nv-triton still exists; remove it with: docker rm -f nv-triton"
pass
