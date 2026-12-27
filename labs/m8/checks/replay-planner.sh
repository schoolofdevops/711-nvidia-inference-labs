#!/usr/bin/env bash
# the planner replay ran and left a prediction with scaling events and per-request records.
ID=m8-replay-planner
source "$(dirname "$0")/lib.sh"
need jq
d="$NV_LAB/results/m8/runs/planner"; [[ -s "$d/prediction.json" && -s "$d/requests.jsonl" ]] || fail "no replay in results/m8/runs/planner yet (run the planner replay with --capture-per-request)"
jq -e '.planner.scaling_events | type == "array"' "$d/prediction.json" > /dev/null || fail "prediction.json has no planner.scaling_events: the planner was not enabled in the config you replayed"
pass
