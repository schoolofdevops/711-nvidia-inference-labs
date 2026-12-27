#!/usr/bin/env bash
# Optional (waits for the shared batch): aggregated workers against split prefill and decode workers, from the supplied trace.
ID=m6-split-reading
source "$(dirname "$0")/lib.sh"
need jq
t="$NV_LAB/traces/m6"
for x in disagg-aggregated.json disagg-split.json calibration.md; do
  [[ -s "$t/$x" ]] || skip "traces/m6/$x does not exist yet: this section waits for the multi-GPU session"
done
for x in disagg-aggregated.json disagg-split.json; do
  envelope "$t/$x" instructor-trace real
  jq -e '(.topology == "aggregated" or .topology == "split") and (.ttft_ms_median | type == "number") and (.itl_ms_median | type == "number")' "$t/$x" > /dev/null 2>&1 || fail "traces/m6/$x lacks topology, ttft_ms_median or itl_ms_median"
done
n="$NV_LAB/results/m6/split-notes.md"
[[ -f "$n" ]] || fail "no results/m6/split-notes.md yet"
nonblank_lines "$n" 4 || fail "results/m6/split-notes.md has fewer than 4 lines of text"
pass
