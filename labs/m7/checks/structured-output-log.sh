#!/usr/bin/env bash
# Optional: the structured-output stream was logged across a worker loss.
ID=m7-structured-output-log
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m7/client-structured-output.log"; [[ -f "$f" ]] || skip "no results/m7/client-structured-output.log yet (optional section)"
summary_of "$f" > /dev/null; envelope "$f.meta.json" "" mock
[[ -s "$NV_LAB/results/m7/killed-pod-structured.txt" ]] || fail "no results/m7/killed-pod-structured.txt: lose-worker.sh did not run"
pass
