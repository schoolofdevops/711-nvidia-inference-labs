#!/usr/bin/env bash
# The same client got an answer after the worker was swapped, from a different worker, under the same model name.
ID=m6-swap-same-client
source "$(dirname "$0")/lib.sh"
need jq
a="$NV_LAB/results/m6/lab-first-1.json"; b="$NV_LAB/results/m6/lab-swap-1.json"
chat_response "$a"; chat_response "$b"
[[ "$(jq -r .nvext.worker_id.decode_worker_id "$a")" != "$(jq -r .nvext.worker_id.decode_worker_id "$b")" ]] \
  || fail "both requests were served by the same worker id: the swap did not happen (stop the worker, start the other engine, ask again)"
pass
