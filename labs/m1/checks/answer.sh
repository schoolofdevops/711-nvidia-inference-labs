#!/usr/bin/env bash
# The answer saved in section 1 is the known prediction for the first known input.
ID=m1-answer-matches
source "$(dirname "$0")/lib.sh"
need jq
ans="$NV_LAB/results/m1/answer.json"
known="$NV_LAB/data/classifier/known_inputs.json"
[[ -s "$ans" ]] || fail "no results/m1/answer.json yet; send the request and save the answer as the lab shows"
jq -e . "$ans" > /dev/null 2>&1 || fail "results/m1/answer.json is not JSON"
err="$(jq -r '.error // empty' "$ans")"
[[ -z "$err" ]] || fail "results/m1/answer.json holds an error, not a prediction: $err"
got="$(jq -r '[.outputs[]? | select(.name == "output__0") | .data[]] | if length == 1 then .[0] else empty end' "$ans")"
[[ -n "$got" ]] || fail "results/m1/answer.json should hold one value in the output named output__0"
want="$(jq -r '.expected[0]' "$known")"
jq -n -e --argjson g "$got" --argjson w "$want" '(($g - $w) | fabs) <= 0.0001' > /dev/null 2>&1 \
  || fail "the saved probability is $got, the expected one is $want (tolerance 0.0001); was the request the first known input?"
pass
