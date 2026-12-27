#!/usr/bin/env bash
# Optional: one real worker on the cluster answered.
ID=m7-real-worker
source "$(dirname "$0")/lib.sh"
need jq
[[ -f "$NV_LAB/results/m7/real.json" ]] || skip "no results/m7/real.json yet (optional GPU section)"
chat_response "$NV_LAB/results/m7/real.json"
pass
