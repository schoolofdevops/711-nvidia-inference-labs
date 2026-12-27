#!/usr/bin/env bash
# results/m8/planner-timeline.csv has the columns of the contract and a start row.
ID=m8-timeline
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/results/m8/planner-timeline.csv"; [[ -s "$f" ]] || fail "no results/m8/planner-timeline.csv yet"
[[ "$(head -n 1 "$f")" == "t_s,prefill_workers,decode_workers,reason" ]] || fail "the header is not t_s,prefill_workers,decode_workers,reason"
[[ "$(sed -n 2p "$f" | cut -d, -f1)" == 0.0 || "$(sed -n 2p "$f" | cut -d, -f1)" == 0 ]] || fail "the first row is not at t_s 0"
awk -F, 'NR>1 { if ($2 < 1 || $3 < 1 || $4 == "") bad=1; if ($1+0 < last) bad=1; last=$1+0 } END { exit bad }' "$f" || fail "a row has a worker count below 1, no reason, or time going backwards"
pass
