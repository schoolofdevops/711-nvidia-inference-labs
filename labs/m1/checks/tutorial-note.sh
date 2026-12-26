#!/usr/bin/env bash
# The three-line note of section 2 exists and names the command it is about.
ID=m1-tutorial-note
source "$(dirname "$0")/lib.sh"
note="$NV_LAB/results/m1/tutorial-check.md"
[[ -s "$note" ]] || fail "no results/m1/tutorial-check.md yet; write the three lines the lab asks for"
lines="$(grep -c '[^[:space:]]' "$note")"
[[ "$lines" -ge 3 ]] || fail "results/m1/tutorial-check.md has $lines line(s) of text; the lab asks for three"
grep -q 'trtllm-build' "$note" || fail "results/m1/tutorial-check.md does not name the command trtllm-build"
pass
