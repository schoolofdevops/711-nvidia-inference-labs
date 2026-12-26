#!/usr/bin/env bash
# Optional: the hidden fault was found and repaired: a short diagnosis, the classifier's file whole again, no fault on.
ID=m2-hidden-fault-repaired
source "$(dirname "$0")/lib.sh"
need cmp
d="$NV_LAB/results/m2/diagnosis.md"
[[ -s "$d" ]] || fail "no results/m2/diagnosis.md yet; write what you saw, what caused it and what you changed"
[[ "$(grep -c . "$d")" -ge 2 ]] || fail "results/m2/diagnosis.md should have at least two lines"
cmp -s "$NV_LAB/models/delay_classifier/1/xgboost.json" "$NV_LAB/data/classifier/xgboost.json" \
  || fail "the classifier's model file still differs from data/classifier/xgboost.json"
st="$(bash "$NV_LAB/scripts/fault.sh" status 2>&1)" || fail "scripts/fault.sh status failed: $st"
if printf '%s\n' "$st" | grep -q ': on$'; then fail "a fault is still on; run scripts/fault.sh status, then scripts/reset.sh"; fi
pass
