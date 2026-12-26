#!/usr/bin/env bash
# The verdict in results/m5/comparison.json follows from the saved per-request file; a second engineer needs no GPU to check it.
ID=m5-verdict-reproducible
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m5/comparison.json"
[[ -f "$f" ]] || fail "no results/m5/comparison.json yet"
recomputes "$f"
pass
