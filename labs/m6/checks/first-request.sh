#!/usr/bin/env bash
# The first request through the frontend and one real worker was sent, answered, and its hops were saved.
ID=m6-first-request
source "$(dirname "$0")/lib.sh"
need jq
chat_response "$NV_LAB/results/m6/lab-first-1.json"
h="$NV_LAB/results/m6/trace-hops.txt"
[[ -s "$h" ]] || fail "no results/m6/trace-hops.txt yet (bash dynamo/local/hops.sh lab-first-1 --save results/m6)"
grep -q 'Selected worker' "$h" || fail "results/m6/trace-hops.txt has no 'Selected worker' line: it is not the hops of a request"
envelope "$h.meta.json" "" real
pass
