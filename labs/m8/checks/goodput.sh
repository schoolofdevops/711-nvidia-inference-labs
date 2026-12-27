#!/usr/bin/env bash
# results/m8/goodput.json holds the planner and the fixed pool under mix A and mix B, with the envelope (path replay, origin simulation).
ID=m8-goodput
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m8/goodput.json"; envelope "$f" simulation replay
for r in planner fixed_pool; do for m in A B; do
  jq -e ".runs.$r.by_mix.$m | has(\"attainment\") and has(\"failed\") and has(\"goodput_rps\")" "$f" > /dev/null || fail "runs.$r.by_mix.$m lacks attainment, failed or goodput_rps"
done; jq -e ".runs.$r | has(\"gpu_hours\") and has(\"failed_requests\")" "$f" > /dev/null || fail "runs.$r lacks gpu_hours or failed_requests"; done
pass
