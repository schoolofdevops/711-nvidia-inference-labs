#!/usr/bin/env bash
# No container of this module is left: the server, the reference service and the analyzer. Ports 8000 to 8002 and 8400 are free.
ID=m3-servers-stopped
source "$(dirname "$0")/lib.sh"
need docker
all="$(docker ps -a --format '{{.Names}}' 2> /dev/null)" || skip "the Docker daemon does not answer"
left="$(grep -E '^(nv-triton|nv-reference|nv-pa)$' <<<"$all" | tr '\n' ' ')"
[[ -z "$left" ]] || fail "the container ${left% } still exists; remove it with: docker rm -f nv-triton nv-reference nv-pa"
pass
