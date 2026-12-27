#!/usr/bin/env bash
# optional (needs the shared batch traces): the replayed decisions compared with the live run replica changes.
ID=m8-live-compare
source "$(dirname "$0")/lib.sh"
need jq
[[ -s "$NV_LAB/traces/m8/planner-live-timeline.csv" && -s "$NV_LAB/traces/m8/goodput-live.json" ]] || skip "traces/m8/planner-live-timeline.csv and goodput-live.json come from the shared batch and are not here yet"
n="$NV_LAB/results/m8/live-compare.md"; [[ -f "$n" ]] && [[ "$(/usr/bin/grep -c '[^[:space:]]' "$n")" -ge 4 ]] || fail "write at least four lines in results/m8/live-compare.md: what the replay and the live run share and where they part"
pass
