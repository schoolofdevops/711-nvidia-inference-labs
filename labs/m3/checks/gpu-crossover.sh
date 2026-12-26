#!/usr/bin/env bash
# Optional: results/m3/gpu-crossover.json agrees with a recomputation from the supplied trace, keeps the trace's origin,
# and the notes say what the learner concluded.
ID=m3-gpu-crossover
source "$(dirname "$0")/lib.sh"
need jq
trace="$NV_LAB/traces/m3/gpu-configs.csv"; r="$NV_LAB/results/m3/gpu-crossover.json"; n="$NV_LAB/results/m3/gpu-crossover.md"
[[ -s "$trace" ]] || skip "no supplied trace at traces/m3/gpu-configs.csv yet (the instructor's run on one GPU is supplied with the labs)"
[[ -s "$r" ]] || fail "no results/m3/gpu-crossover.json yet; run scripts/crossover.sh"
tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
NV_LAB="$NV_LAB" bash "$NV_LAB/scripts/crossover.sh" --out "$tmp" > /dev/null 2>&1 || skip "scripts/crossover.sh could not read the trace"
want="$(jq -r '.crossover_load // "none"' "$tmp")"; got="$(jq -r '.crossover_load // "none"' "$r" 2> /dev/null)" || fail "results/m3/gpu-crossover.json is not JSON"
[[ "$want" == "$got" ]] || fail "the trace gives $want but results/m3/gpu-crossover.json says $got; run scripts/crossover.sh again"
jq -e '.origin == "instructor-trace"' "$r" > /dev/null 2>&1 || fail "the origin is $(jq -r .origin "$r"); numbers from the supplied trace stay instructor-trace"
[[ -s "$n" ]] || fail "no results/m3/gpu-crossover.md yet; write what you conclude from the crossover"
[[ "$(grep -c . "$n")" -ge 2 ]] || fail "results/m3/gpu-crossover.md should have at least two lines"
pass
