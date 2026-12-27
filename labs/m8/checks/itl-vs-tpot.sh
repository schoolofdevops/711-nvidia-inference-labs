#!/usr/bin/env bash
# optional: one streamed response measured as tpot_ms and itl_ms, and a note on why they differ.
ID=m8-itl-vs-tpot
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m8/itl-vs-tpot.json"; [[ -f "$f" ]] || fail "no results/m8/itl-vs-tpot.json yet"
for k in ttft_ms tpot_ms itl_ms chunks output_tokens tokens_per_chunk; do jq -e "(.$k // null) != null" "$f" > /dev/null || fail "$k is missing or null in itl-vs-tpot.json"; done
envelope "$f" learner-run cpu
n="$NV_LAB/results/m8/itl-vs-tpot.md"; [[ -f "$n" ]] && [[ "$(/usr/bin/grep -c '[^[:space:]]' "$n")" -ge 3 ]] || fail "write three lines in results/m8/itl-vs-tpot.md: what each number measures and why they differ here"
pass
