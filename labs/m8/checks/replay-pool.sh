#!/usr/bin/env bash
# the fixed-pool replay ran with the planner off.
ID=m8-replay-pool
source "$(dirname "$0")/lib.sh"
need jq
d="$NV_LAB/results/m8/runs/fixed-pool"; [[ -s "$d/prediction.json" && -s "$d/requests.jsonl" ]] || fail "no replay in results/m8/runs/fixed-pool yet"
jq -e '(.planner.scaling_events // []) | length == 0' "$d/prediction.json" > /dev/null || fail "the fixed pool made scaling events: the planner was on"
n1="$(wc -l < "$d/requests.jsonl")"; n2="$(wc -l < "$NV_LAB/results/m8/runs/planner/requests.jsonl" 2> /dev/null || echo 0)"
[[ "$(echo $n1)" == "$(echo $n2)" ]] || fail "the two replays hold different request counts ($n1 and $n2): they must read the same trace"
pass
