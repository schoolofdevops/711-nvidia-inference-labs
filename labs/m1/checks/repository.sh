#!/usr/bin/env bash
# The prepared model repository of module 1 is whole: its config, its model file and the known inputs.
ID=m1-prepared-repository
source "$(dirname "$0")/lib.sh"
need jq; need cmp
cfg="$NV_M1/repository/delay_classifier/config.pbtxt"
model="$NV_M1/repository/delay_classifier/1/xgboost.json"
data="$NV_LAB/data/classifier"
[[ -s "$cfg" ]] || fail "missing $cfg"
for want in 'backend: "fil"' 'name: "input__0"' 'name: "output__0"' 'KIND_CPU' 'key: "threshold"'; do
  grep -qF -- "$want" "$cfg" || fail "config.pbtxt has no [$want] (the threshold parameter is required by the FIL backend)"
done
[[ -s "$model" ]] || fail "missing the model file 1/xgboost.json in the prepared repository"
cmp -s "$model" "$data/xgboost.json" || fail "1/xgboost.json in the prepared repository differs from data/classifier/xgboost.json"
jq -e '(.features == 8) and (.inputs | length == 20) and (.expected | length == 20) and all(.inputs[]; length == 8)' \
  "$data/known_inputs.json" > /dev/null 2>&1 || fail "data/classifier/known_inputs.json should hold 20 inputs of 8 features and 20 expected values"
pass
