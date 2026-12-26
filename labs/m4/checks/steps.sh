#!/usr/bin/env bash
# results/m4/steps.csv: the time of each step of the pipeline, with its envelope beside it.
ID=m4-steps
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m4/steps.csv"
[[ -s "$f" ]] || fail "no results/m4/steps.csv yet; run data/search/step_timing.py against the running server"
[[ "$(head -n 1 "$f")" == "step,mean_ms,p95_ms,share,sample_size" ]] || fail "the header should be step,mean_ms,p95_ms,share,sample_size; it is: $(head -n 1 "$f")"
meta="$f.meta.json"
[[ -s "$meta" ]] || fail "no results/m4/steps.csv.meta.json beside the table; step_timing.py writes both"
envelope "$meta"
onegpu "$meta"
for s in query_tokenizer embedder_trt index_lookup reranker search_pipeline; do
  grep -q "^$s," "$f" || fail "the table has no row for $s"
done
bad="$(awk -F, 'NR > 1 && $5 < 100 {print $1}' "$f" | tr '\n' ' ')"
[[ -z "$bad" ]] || fail "too few samples for: $bad (a timing needs at least 100 samples after the warm-up)"
bad="$(awk -F, 'NR > 1 && ($2 + 0 <= 0 || $3 + 0 < $2 + 0) {print $1}' "$f" | tr '\n' ' ')"
[[ -z "$bad" ]] || fail "the p95 of $bad is below its mean, or a mean is not positive; the table was not made by step_timing.py"
sum="$(awk -F, 'NR > 1 && $1 != "search_pipeline" {s += $4} END {printf "%.3f", s}' "$f")"
awk -v s="$sum" 'BEGIN {exit !(s >= 0.99 && s <= 1.01)}' || fail "the four shares add up to $sum, not 1"
pass
