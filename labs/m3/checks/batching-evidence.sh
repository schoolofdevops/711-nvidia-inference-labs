#!/usr/bin/env bash
# The server's own counters prove what batching did: from the two scrapes of each run, no batching runs batches of
# one, the dynamic batcher runs batches larger than one, and the table says the same.
ID=m3-batching-evidence
source "$(dirname "$0")/lib.sh"
need jq
need awk
rows=""; [[ -s "$TABLE" ]] && rows="$(table_json "$TABLE")"
ratio() { # ratio <config id>: inferences / executions between the two scrapes of one run, or fail
  local id="$1" b a bc ac be ae
  b="$RAW/$id.before.prom"; a="$RAW/$id.after.prom"
  [[ -s "$b" ]] || fail "results/m3/raw/$id.before.prom is missing; scripts/measure-config.sh --id $id saves it"
  [[ -s "$a" ]] || fail "results/m3/raw/$id.after.prom is missing; scripts/measure-config.sh --id $id saves it"
  bc="$(counter "$b" nv_inference_count)"; ac="$(counter "$a" nv_inference_count)"
  be="$(counter "$b" nv_inference_exec_count)"; ae="$(counter "$a" nv_inference_exec_count)"
  [[ -n "$bc$ac$be$ae" && -n "$bc" && -n "$ac" && -n "$be" && -n "$ae" ]] || fail "the scrapes of $id have no counters for delay_classifier"
  [[ $((ae - be)) -gt 0 ]] || fail "no executions between the two scrapes of $id; no request reached the model"
  awk -v i="$((ac - bc))" -v e="$((ae - be))" 'BEGIN { printf "%.4f", i / e }'
}
agrees() { # agrees <config id> <ratio>: the table's achieved_batch is the scrapes' ratio
  local id="$1" r="$2" t
  t="$(row_field "$rows" "$id" achieved_batch)"
  [[ -z "$t" ]] && return 0
  awk -v t="$t" -v r="$r" 'BEGIN { d = t - r; if (d < 0) d = -d; exit !(d <= 0.02 || d <= 0.01 * r) }' \
    || fail "$id: the table says an achieved batch of $t but the scrapes give $r"
}
r1="$(ratio single-nobatch)"
awk -v r="$r1" 'BEGIN { exit !(r >= 0.99 && r <= 1.01) }' || fail "single-nobatch ran batches of $r; with no dynamic_batching in config.pbtxt every request should run alone"
agrees single-nobatch "$r1"
r2="$(ratio dyn-1x)"
awk -v r="$r2" 'BEGIN { exit !(r > 1.05) }' || fail "dyn-1x did not batch (achieved batch $r2); is dynamic_batching in config.pbtxt and was the server restarted after the edit?"
agrees dyn-1x "$r2"
r3="$(ratio dyn-2x)"
agrees dyn-2x "$r3"
pass
