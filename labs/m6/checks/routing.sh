#!/usr/bin/env bash
# results/m6/routing.json: a prediction written before the run, the observation, the worker ids and the prefix.
ID=m6-routing
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m6/routing.json"
envelope "$f" "" mock
for key in prediction observed worker_ids prefix_id router_mode router_mode_reported n; do
  jq -e "has(\"$key\")" "$f" > /dev/null 2>&1 || fail "results/m6/routing.json has no \"$key\" field"
done
jq -e '.prediction == "same-worker" or .prediction == "alternate" or .prediction == "mixed"' "$f" > /dev/null 2>&1 || fail "the prediction is $(jq -r .prediction "$f"); it must be same-worker, alternate or mixed"
[[ "$(jq -r .router_mode "$f")" == kv && "$(jq -r .router_mode_reported "$f")" == kv ]] || fail "the run is not a KV-aware run: router_mode $(jq -r .router_mode "$f"), the frontend reported $(jq -r .router_mode_reported "$f")"
[[ "$(jq '.worker_ids | length' "$f")" -ge 10 ]] || fail "only $(jq '.worker_ids | length' "$f") requests; at least 10 are needed"
[[ "$(jq -r '.prefix_id // "" | length' "$f")" -gt 0 ]] || fail "the prefix_id is empty"
want="$(classify "$(jq -c .worker_ids "$f")")"
[[ "$(jq -r .observed "$f")" == "$want" ]] || fail "observed says $(jq -r .observed "$f") but the worker ids say $want: do not edit the file by hand"
[[ "$(jq -r .matched "$f")" == "$([[ "$(jq -r .prediction "$f")" == "$want" ]] && echo true || echo false)" ]] || fail "matched does not follow from prediction and observed"
pass
