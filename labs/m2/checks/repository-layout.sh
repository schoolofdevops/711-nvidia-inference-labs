#!/usr/bin/env bash
# The model repository is laid out: a folder for each model, a config.pbtxt, a version folder 1 with the model file.
ID=m2-repository-layout
source "$(dirname "$0")/lib.sh"
need cmp
m="$NV_LAB/models"
for model in delay_classifier embedder_onnx; do
  [[ -d "$m/$model" ]] || fail "there is no models/$model folder (the folder name is the model's name)"
  [[ -s "$m/$model/config.pbtxt" ]] || fail "models/$model/config.pbtxt is missing or empty"
  [[ -d "$m/$model/1" ]] || fail "models/$model/1 is missing (a version folder is a number)"
done
[[ -s "$m/delay_classifier/1/xgboost.json" ]] || fail "models/delay_classifier/1/xgboost.json is missing; copy data/classifier/xgboost.json there"
cmp -s "$m/delay_classifier/1/xgboost.json" "$NV_LAB/data/classifier/xgboost.json" \
  || fail "models/delay_classifier/1/xgboost.json differs from data/classifier/xgboost.json"
[[ -s "$m/embedder_onnx/1/model.onnx" ]] || fail "models/embedder_onnx/1/model.onnx is missing; run scripts/prepare-embedder.sh"
pass
