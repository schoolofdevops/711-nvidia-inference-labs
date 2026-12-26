#!/usr/bin/env bash
# Put the learner's classifier file back, but only if the file is still the faulty one: a file the learner has
# already repaired or changed is left exactly as it is.
set -u
target="$NV_LAB/models/delay_classifier/1/xgboost.json"
orig="$FAULT_STATE/xgboost.json.orig"
if [[ -f "$orig" && -f "$target" ]] && cmp -s "$target" "$FAULT_DIR/xgboost.json"; then
  cp "$orig" "$target" || exit 1
fi
rm -f "$orig"
exit 0
