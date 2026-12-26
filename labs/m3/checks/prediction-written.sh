#!/usr/bin/env bash
# The prediction was written down before the measurements: three lines, older than the table.
ID=m3-prediction-written
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/results/m3/prediction.md"
[[ -s "$f" ]] || fail "no results/m3/prediction.md yet; write your prediction in three lines before the first measurement"
[[ "$(grep -c . "$f")" -ge 3 ]] || fail "results/m3/prediction.md should have at least three lines: one for each configuration"
if [[ -s "$TABLE" ]] && ! [[ "$f" -ot "$TABLE" ]]; then
  fail "results/m3/prediction.md was changed after results/m3/configs.csv; a prediction is written before the measurements"
fi
pass
