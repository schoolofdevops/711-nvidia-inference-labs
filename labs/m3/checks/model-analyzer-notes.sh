#!/usr/bin/env bash
# Optional: Model Analyzer wrote its results and the notes compare its pick with the hand-tuned one.
ID=m3-model-analyzer-notes
source "$(dirname "$0")/lib.sh"
d="$NV_LAB/results/m3/model-analyzer"; n="$NV_LAB/results/m3/analyzer-notes.md"
[[ -d "$d" ]] || fail "no results/m3/model-analyzer folder yet; run the profile command of the section"
[[ -n "$(find "$d" -type f 2> /dev/null | head -n 1)" ]] || fail "results/m3/model-analyzer is empty; the profile run wrote nothing"
[[ -s "$n" ]] || fail "no results/m3/analyzer-notes.md yet; write what the search picked and how it compares with your choice"
[[ "$(grep -c . "$n")" -ge 2 ]] || fail "results/m3/analyzer-notes.md should have at least two lines"
pass
