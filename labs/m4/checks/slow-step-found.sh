#!/usr/bin/env bash
# The delayed run shows the tokenizer owning the time, and the fault is switched off again.
ID=m4-slow-step-found
source "$(dirname "$0")/lib.sh"
need jq
n="$NV_LAB/results/m4/steps.csv"; s="$NV_LAB/results/m4/steps-slow.csv"
[[ -s "$s" ]] || fail "no results/m4/steps-slow.csv yet; switch the fault on, run data/search/step_timing.py with --out results/m4/steps-slow.csv"
[[ -s "$n" ]] || fail "no results/m4/steps.csv: the normal run is the baseline the delayed run is compared with"
[[ -s "$s.meta.json" ]] || fail "no results/m4/steps-slow.csv.meta.json beside the delayed table"
envelope "$s.meta.json"
onegpu "$s.meta.json"
owner="$(awk -F, 'NR > 1 && $1 != "search_pipeline" && $4 + 0 > m {m = $4 + 0; o = $1} END {print o}' "$s")"
[[ "$owner" == "query_tokenizer" ]] || fail "in the delayed run the largest share belongs to ${owner:-nothing}, not query_tokenizer; was the fault on during the run?"
a="$(awk -F, '$1 == "query_tokenizer" {print $2}' "$n")"; b="$(awk -F, '$1 == "query_tokenizer" {print $2}' "$s")"
awk -v a="$a" -v b="$b" 'BEGIN {exit !(b - a >= 20)}' || fail "the tokenizer's mean went from $a ms to $b ms; the fault adds 40 ms, so a difference below 20 ms means the run was not slowed"
if [[ -e "$NV_LAB/models/query_tokenizer/1/slow_ms" ]]; then fail "the fault is still on (models/query_tokenizer/1/slow_ms exists); run scripts/fault.sh pipeline-slow-tokenizer off"; fi
pass
