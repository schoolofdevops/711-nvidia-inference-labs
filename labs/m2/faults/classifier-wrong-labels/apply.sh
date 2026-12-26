#!/usr/bin/env bash
# Swap the classifier's model file for the one with swapped labels. The learner's file is kept in FAULT_STATE.
# Exit 2 when the classifier has not been laid out yet.
set -u
target="$NV_LAB/models/delay_classifier/1/xgboost.json"
[[ -f "$target" ]] || { echo "models/delay_classifier/1/xgboost.json does not exist yet" >&2; exit 2; }
mkdir -p "$FAULT_STATE"
cp "$target" "$FAULT_STATE/xgboost.json.orig" || exit 1
cp "$FAULT_DIR/xgboost.json" "$target" || exit 1
