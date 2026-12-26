#!/usr/bin/env bash
# Both suite results hold the same case ids, so they can be compared case by case.
ID=m5-suite-same-cases
source "$(dirname "$0")/lib.sh"
need jq
R="$NV_LAB/results/m5"
for e in trtllm vllm; do [[ -f "$R/suite-$e.json" ]] || fail "no results/m5/suite-$e.json yet"; done
a="$(jq -r '[.cases[].id] | sort | join(",")' "$R/suite-trtllm.json" 2> /dev/null)" || fail "results/m5/suite-trtllm.json is not JSON"
b="$(jq -r '[.cases[].id] | sort | join(",")' "$R/suite-vllm.json" 2> /dev/null)" || fail "results/m5/suite-vllm.json is not JSON"
[[ "$a" == "$b" ]] || fail "the two suites hold different cases: TensorRT-LLM has [$a], vLLM has [$b]"
pass
