#!/usr/bin/env bash
# After the drill the older environment answers again: same pins_sha as the first run, every case passing.
ID=m9-rollback
source "$(dirname "$0")/lib.sh"
need jq
r="$NV_LAB/results/m9"
[[ -f "$r/drill-rollback.json" && -f "$r/drill-old.json" ]] || fail "results/m9/drill-rollback.json or drill-old.json is missing"
[[ "$(jq -r .pins_sha "$r/drill-rollback.json")" == "$(jq -r .pins_sha "$r/drill-old.json")" ]] || fail "the rollback ran on a different pins_sha than the older environment"
jq -e '.suite.cases > 0 and .suite.passed == .suite.cases' "$r/drill-rollback.json" > /dev/null 2>&1 || fail "the rollback run has failing suite cases"
rec="$NV_LAB/decision/upgrade-drill.md"
[[ -f "$rec" ]] || fail "no decision/upgrade-drill.md yet"
[[ "$(fm_value "$rec" rollback)" == "ok" ]] || fail "decision/upgrade-drill.md needs the line: rollback: ok"
pass
