#!/usr/bin/env bash
# optional: the planner replayed against a tighter first-token target, kept apart from the core results.
ID=m8-tight-ttft
source "$(dirname "$0")/lib.sh"
need jq
d="$NV_LAB/results/m8/tight"; [[ -s "$d/planner-timeline.csv" && -s "$d/goodput.json" ]] || fail "no results/m8/tight/ yet (replay with the tighter target, then run report.py with --out results/m8/tight)"
[[ "$(head -n 1 "$d/planner-timeline.csv")" == "t_s,prefill_workers,decode_workers,reason" ]] || fail "the tight timeline has the wrong header"
jq -e '.targets.ttft_ms < 500' "$d/goodput.json" > /dev/null || fail "the tight run did not score against a first-token target below 500 ms"
pass
