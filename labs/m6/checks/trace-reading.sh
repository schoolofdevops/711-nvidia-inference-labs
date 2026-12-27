#!/usr/bin/env bash
# Optional (waits for the shared batch): the supplied trace of two real workers with KV-aware routing on and off.
ID=m6-trace-reading
source "$(dirname "$0")/lib.sh"
need jq
t="$NV_LAB/traces/m6"
for x in routing-kv.json routing-round-robin.json calibration.md; do
  [[ -s "$t/$x" ]] || skip "traces/m6/$x does not exist yet: this section waits for the multi-GPU session"
done
for x in routing-kv.json routing-round-robin.json; do
  envelope "$t/$x" instructor-trace real
  jq -e '(.ttft_ms | type == "array") and (.ttft_ms | length) >= 10' "$t/$x" > /dev/null 2>&1 || fail "traces/m6/$x has no ttft_ms list of at least 10 requests"
done
n="$NV_LAB/results/m6/trace-reading.md"
[[ -f "$n" ]] || fail "no results/m6/trace-reading.md yet"
nonblank_lines "$n" 4 || fail "results/m6/trace-reading.md has fewer than 4 lines of text"
pass
