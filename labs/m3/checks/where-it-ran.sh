#!/usr/bin/env bash
# Where each model ran and with what settings comes from the server's own config report saved with each run, and the
# table agrees with it: CPU instances, the instance count, the queue delay.
ID=m3-where-it-ran
source "$(dirname "$0")/lib.sh"
need jq
[[ -s "$TABLE" ]] || fail "no results/m3/configs.csv yet; measure the configurations with scripts/measure-config.sh"
rows="$(table_json "$TABLE")"
# id, instances the lab sets, queue delay the lab sets
for spec in "single-nobatch 1 0" "dyn-1x 1 5000" "dyn-2x 2 5000" "reference 1 0"; do
  set -- $spec; id="$1"; want_n="$2"; want_delay="$3"
  c="$RAW/$id.config.json"
  [[ -s "$c" ]] || fail "results/m3/raw/$id.config.json is missing; scripts/measure-config.sh --id $id saves the config the server reports"
  jq -e . "$c" > /dev/null 2>&1 || fail "results/m3/raw/$id.config.json is not JSON"
  kind="$(jq -r '.instance_group[0].kind // empty' "$c")"
  [[ "$kind" == KIND_CPU ]] || fail "$id: the server reported ${kind:-no instance kind}; module 3 runs on CPU instances (KIND_CPU)"
  n="$(jq '[.instance_group[].count] | add' "$c")"
  [[ "$n" == "$want_n" ]] || fail "$id: the server reported $n instance(s), the lab sets $want_n"
  delay="$(jq -r '.dynamic_batching.max_queue_delay_microseconds // 0' "$c")"
  [[ "$delay" == "$want_delay" ]] || fail "$id: the server reported a queue delay of $delay microseconds, the lab sets $want_delay"
  tk="$(row_field "$rows" "$id" instance_kind)"; tn="$(row_field "$rows" "$id" instance_count)"; td="$(row_field "$rows" "$id" max_queue_delay_us)"
  [[ "$tk" == cpu && "$tn" == "$n" && "$td" == "$delay" ]] || fail "$id: the table says $tk, $tn instance(s), delay $td but the server reported cpu, $n instance(s), delay $delay"
done
pass
