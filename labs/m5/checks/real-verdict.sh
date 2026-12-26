#!/usr/bin/env bash
# The recorded 7B comparison recomputes, and the learner wrote down what it says.
ID=m5-real-verdict
source "$(dirname "$0")/lib.sh"
need jq
t="$NV_LAB/traces/m5/real/comparison.json"
[[ -f "$t" ]] || skip "the supplied trace traces/m5/real/comparison.json is not in this clone yet"
envelope "$t" one-gpu real instructor-trace
recomputes "$t"
n="$NV_LAB/results/m5/real-verdict.md"
[[ -f "$n" ]] || fail "no results/m5/real-verdict.md yet"
nonblank_lines "$n" 3 || fail "results/m5/real-verdict.md needs at least 3 lines of your own"
/usr/bin/grep -q 'write the verdict from' "$n" && fail "results/m5/real-verdict.md still has the template sentences; replace them with your own"
pass
