#!/usr/bin/env bash
# results/m6/trace.md annotates the first request hop by hop.
ID=m6-trace-annotated
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/results/m6/trace.md"
[[ -f "$f" ]] || fail "no results/m6/trace.md yet"
grep -q 'lab-first-1' "$f" || fail "results/m6/trace.md never names the request (x-request-id lab-first-1)"
n="$(/usr/bin/grep -c '^## ' "$f")"
[[ "$n" -ge 7 ]] || fail "results/m6/trace.md has $n sections that start with '## ', the template has 7 (six hops and the swap)"
nonblank_lines "$f" 14 || fail "results/m6/trace.md is shorter than 14 lines of text: each hop needs your own line"
/usr/bin/grep -qi 'ttft' "$f" || fail "results/m6/trace.md never mentions ttft: say where the request waited"
pass
