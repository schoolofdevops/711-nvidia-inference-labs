#!/usr/bin/env bash
# The version-compatible route was tried and written up.
ID=m9-version-compatible
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/results/m9/version-compatible.md"
[[ -f "$f" ]] || fail "no results/m9/version-compatible.md yet"
[[ "$(grep -c '[^[:space:]]' "$f")" -ge 3 ]] || fail "results/m9/version-compatible.md needs at least three lines"
pass
