#!/usr/bin/env bash
# dynamo/local/mock.sh: a mock Dynamo worker. It speaks the worker protocol, registers in the discovery folder and publishes
# KV cache events like a real worker, but it generates random text and needs no GPU.
#
#   bash dynamo/local/mock.sh a|b [--speedup <ratio>] [--print-settings] [--dry-run]
#
# Worker a and worker b get their own system port and event port so that both run on one machine.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
w="${1:-}"; [[ "$w" == a || "$w" == b ]] || { echo "usage: mock.sh a|b [--speedup N] [--print-settings] [--dry-run]" >&2; exit 2; }
shift
speed=10; ask=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --speedup) [[ $# -ge 2 ]] || exit 2; speed="$2"; shift 2 ;;
    --print-settings) ask=1; shift ;;
    --dry-run) NV_DRY_RUN=1; shift ;;
    *) echo "unknown argument $1" >&2; exit 2 ;;
  esac
done
dyn_env
if [[ "$w" == a ]]; then sysport=8081; zmq=20080; else sysport=8082; zmq=20081; fi
dyn_print_if_asked "$ask" "worker=mock-$w" "served_model_name=assistant" "model=$LLM_MODEL" "discovery_backend=file" \
  "speedup_ratio=$speed" "system_port=$sysport" "kv_events_port=$zmq" "image=$DYNAMO_PLANNER_IMAGE"
dyn_run "nv-dynamo-mock-$w" "$DYNAMO_PLANNER_IMAGE" none -e "DYN_SYSTEM_PORT=$sysport" -- \
  python3 -m dynamo.mocker --model-path "$LLM_MODEL" --model-name assistant --discovery-backend file \
  --speedup-ratio "$speed" --zmq-kv-events-ports "$zmq" || exit 1
[[ "${NV_DRY_RUN:-0}" == 1 ]] && exit 0
running=0; for c in nv-dynamo-mock-a nv-dynamo-mock-b; do [[ "$(dyn_running $c)" == true ]] && running=$((running + 1)); done
dyn_wait_workers "$running" "${NV_READY_TIMEOUT:-240}" "nv-dynamo-mock-$w" || { "$NV_DOCKER" rm -f "nv-dynamo-mock-$w" > /dev/null 2>&1; exit 1; }
echo "nv-dynamo-mock-$w serves assistant (mock, no GPU) behind port $DYN_PORT"
