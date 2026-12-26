#!/usr/bin/env bash
# The supplied low-precision suites exist and the learner wrote what they do and do not show.
ID=m5-fp8-notes
source "$(dirname "$0")/lib.sh"
for e in trtllm vllm; do
  [[ -f "$NV_LAB/traces/m5/real-fp8/suite-$e.json" ]] || skip "the supplied trace traces/m5/real-fp8/suite-$e.json is not in this clone yet"
done
n="$NV_LAB/results/m5/fp8-notes.md"
[[ -f "$n" ]] || fail "no results/m5/fp8-notes.md yet"
nonblank_lines "$n" 3 || fail "results/m5/fp8-notes.md needs at least 3 lines of your own"
/usr/bin/grep -q 'Write one line' "$n" && fail "results/m5/fp8-notes.md still has the template sentences; replace them with your own"
pass
