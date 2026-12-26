#!/usr/bin/env bash
# results/m3/configs.csv has the contract's columns, the four rows of the core path, the envelope, and in every row the
# verdict and the cost follow from the numbers and the cost model. All rows rejected is a valid table.
ID=m3-configs-table
source "$(dirname "$0")/lib.sh"
need jq
[[ -s "$TABLE" ]] || fail "no results/m3/configs.csv yet; measure the configurations with scripts/measure-config.sh"
[[ -s "$COST_MODEL" ]] || skip "missing $COST_MODEL"
[[ "$(head -n 1 "$TABLE")" == "$TABLE_HEADER" ]] || fail "the columns of results/m3/configs.csv are not the ones the table must have; the file is written by scripts/measure-config.sh"
meta="$TABLE.meta.json"
[[ -s "$meta" ]] || fail "no results/m3/configs.csv.meta.json beside the table; scripts/measure-config.sh writes it"
envelope "$meta"
jq -e '.origin == "learner-run"' "$meta" > /dev/null || fail "the origin is $(jq -r .origin "$meta"); a table you measured is learner-run"
jq -e '.path == "cpu"' "$meta" > /dev/null || fail "the path is $(jq -r .path "$meta"); this module's table is made on the cpu path"
rows="$(table_json "$TABLE")"
for id in single-nobatch dyn-1x dyn-2x reference; do
  [[ -n "$(row_field "$rows" "$id" config_id)" ]] || fail "no row named $id in the table; measure it with scripts/measure-config.sh --id $id"
done
[[ "$(row_field "$rows" reference served_by)" == reference ]] || fail "the reference row must have served_by reference (measure it with --target reference)"
for id in single-nobatch dyn-1x dyn-2x; do
  [[ "$(row_field "$rows" "$id" served_by)" == triton ]] || fail "the $id row must have served_by triton"
done
msg="$(jq -r --slurpfile cm "$COST_MODEL" '
  ($cm[0]) as $c
  | .[] | . as $r
  | ($r.p99_ms | tonumber) as $p99 | ($r.throughput_infer_per_s | tonumber) as $thr | ($r.errors | tonumber) as $err | ($r.sample_size | tonumber) as $n
  | ($c[$r.instance_kind + "_host_price_per_hour"]) as $price
  | (if $err == 0 and $n > 0 and $p99 <= $c.p99_budget_ms then "accepted" else "rejected" end) as $want
  | (if $thr > 0 then ($price / ($thr * 3600) * 1000000) else 0 end) as $cost
  | if (($r.host_price_per_hour | tonumber) - $price | fabs) > 0.005 then "\($r.config_id): the host price \($r.host_price_per_hour) is not the cost model price \($price) for a \($r.instance_kind) host"
    elif $r.verdict != $want then "\($r.config_id): the verdict is \($r.verdict), but p99 \($r.p99_ms) ms against a budget of \($c.p99_budget_ms) ms with \($err) failed requests makes it \($want)"
    elif $want == "rejected" and $r.cost_per_million_ok != "" then "\($r.config_id): a rejected row has no cost, the table has \($r.cost_per_million_ok)"
    elif $want == "accepted" and $r.cost_per_million_ok == "" then "\($r.config_id): an accepted row needs a cost"
    elif $want == "accepted" and (((($r.cost_per_million_ok | tonumber) - $cost) | fabs) > ([0.00006, $cost * 0.01] | max)) then "\($r.config_id): the cost \($r.cost_per_million_ok) does not follow from the throughput and the price (expect about \($cost * 10000 | round / 10000))"
    else empty end' <<<"$rows" | head -n 1)"
[[ -z "$msg" ]] || fail "$msg"
pass
