#!/usr/bin/env bash
# The drill ran on both environments: two result files, two different pins_sha values, and the record names both.
ID=m9-upgrade-rerun
source "$(dirname "$0")/lib.sh"
need jq
r="$NV_LAB/results/m9"
for l in old new; do
  f="$r/drill-$l.json"
  [[ -f "$f" ]] || fail "no results/m9/drill-$l.json yet"
  jq -e . "$f" > /dev/null 2>&1 || fail "results/m9/drill-$l.json is not JSON"
  for k in origin path pins_sha suite comparison; do jq -e "has(\"$k\")" "$f" > /dev/null 2>&1 || fail "results/m9/drill-$l.json has no \"$k\" field"; done
  jq -e '.comparison.verdict == "faster" or .comparison.verdict == "slower" or .comparison.verdict == "inconclusive"' "$f" > /dev/null 2>&1 \
    || fail "results/m9/drill-$l.json: comparison.verdict must be faster, slower or inconclusive"
  jq -e '(.suite.cases | type) == "number" and .suite.cases > 0' "$f" > /dev/null 2>&1 || fail "results/m9/drill-$l.json: suite.cases must be a positive number"
done
o="$(jq -r .pins_sha "$r/drill-old.json")"; n="$(jq -r .pins_sha "$r/drill-new.json")"
[[ "$o" != "$n" ]] || fail "both drill files carry the same pins_sha ($o): they ran on the same environment"
rec="$NV_LAB/decision/upgrade-drill.md"
[[ -f "$rec" ]] || fail "no decision/upgrade-drill.md yet"
[[ "$(fm_value "$rec" old_pins_sha)" == "$o" ]] || fail "decision/upgrade-drill.md old_pins_sha does not match results/m9/drill-old.json"
[[ "$(fm_value "$rec" new_pins_sha)" == "$n" ]] || fail "decision/upgrade-drill.md new_pins_sha does not match results/m9/drill-new.json"
case "$(fm_value "$rec" outcome)" in clean|changed) ;; *) fail "decision/upgrade-drill.md needs outcome: clean or outcome: changed" ;; esac
pass
