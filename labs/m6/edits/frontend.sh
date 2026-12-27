#!/usr/bin/env bash
# dynamo/local/frontend.sh: the Dynamo frontend on port 8300, with discovery and routing chosen on purpose.
#
#   bash dynamo/local/frontend.sh [--image fe|vllm] [--router-mode round-robin|kv] [--print-settings]
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
dyn_env

image=fe; mode=round-robin; ask=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --image) image="$2"; shift 2 ;;
    --router-mode) mode="$2"; shift 2 ;;
    --print-settings) ask=1; shift ;;
    --dry-run) NV_DRY_RUN=1; shift ;;
    *) echo "usage: frontend.sh [--image fe|vllm] [--router-mode round-robin|kv] [--print-settings]" >&2; exit 2 ;;
  esac
done
if [[ "$image" == vllm ]]; then img="$DYNAMO_VLLM_IMAGE"; else img="$DYNAMO_FRONTEND_IMAGE"; fi

dyn_print_if_asked "$ask" "port=8300" "discovery_backend=file" "discovery_folder=/tmp/dynamo_store_kv" "router_mode=$mode" "image=$img"

dyn_run nv-dynamo-frontend "$img" none -- \
  python3 -m dynamo.frontend \
    --http-port 8300 \
    --discovery-backend file \
    --router-mode "$mode" || exit 1
[[ "${NV_DRY_RUN:-0}" == 1 ]] && exit 0
dyn_wait_live 8300 120
