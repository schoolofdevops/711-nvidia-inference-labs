#!/usr/bin/env bash
# dynamo/local/stop.sh: remove the Dynamo containers of this machine.
#
#   bash dynamo/local/stop.sh worker|mocks|frontend|all
#
#   worker    the real worker; waits until the GPU is free and until the frontend stops listing the model
#   mocks     both mock workers
#   frontend  the frontend
#   all       every nv-dynamo container, then the discovery folder is emptied (a fresh start has no old entries)
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
what="${1:-}"
dyn_env
case "$what" in
  worker)
    dyn_stop nv-dynamo-worker nv-dynamo-worker-2
    if curl -fsS -o /dev/null --max-time 3 "http://localhost:$DYN_PORT/live" 2> /dev/null; then dyn_wait_unlisted 60 || exit 1; fi
    if command -v nvidia-smi > /dev/null 2>&1; then
      t0=$SECONDS
      while true; do
        used="$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2> /dev/null | head -n 1 | tr -d ' ')"
        if [[ -n "$used" && "$used" -lt 600 ]]; then echo "GPU free: $used MiB used"; break; fi
        (( SECONDS - t0 >= 40 )) && { echo "GPU not free after 40s: ${used:-unknown} MiB used"; exit 1; }
        sleep 1
      done
    fi ;;
  mocks) dyn_stop nv-dynamo-mock-a nv-dynamo-mock-b ;;
  frontend) dyn_stop nv-dynamo-frontend ;;
  all)
    names="$("$NV_DOCKER" ps -a --filter 'name=^nv-dynamo-' --format '{{.Names}}' 2> /dev/null)"
    # shellcheck disable=SC2086
    [[ -n "$names" ]] && dyn_stop $names
    dyn_clean_state ;;
  *) echo "usage: stop.sh worker|mocks|frontend|all" >&2; exit 2 ;;
esac
