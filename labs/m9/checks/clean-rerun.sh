#!/usr/bin/env bash
# One measurement was rerun from a clean checkout and its result sits beside the original.
ID=m9-clean-rerun
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m9/clean-rerun.json"
[[ -f "$f" ]] || fail "no results/m9/clean-rerun.json yet"
for k in measurement original rerun verdict_original verdict_rerun checkout; do jq -e "has(\"$k\")" "$f" > /dev/null 2>&1 || fail "clean-rerun.json has no \"$k\" field"; done
[[ -f "$NV_LAB/$(jq -r .original "$f")" ]] || fail "the original result $(jq -r .original "$f") does not exist"
rr="$(jq -r .rerun "$f")"; [[ -f "$rr" || -f "$NV_LAB/$rr" ]] || fail "the rerun result $rr does not exist"
for k in verdict_original verdict_rerun; do case "$(jq -r ".$k" "$f")" in faster|slower|inconclusive) ;; *) fail "$k must be faster, slower or inconclusive" ;; esac; done
[[ "$(jq -r .checkout "$f")" != "$NV_LABS" ]] || fail "the rerun ran in the same checkout"
pass
