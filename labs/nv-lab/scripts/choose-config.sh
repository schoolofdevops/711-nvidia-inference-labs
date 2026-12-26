#!/usr/bin/env bash
# choose-config.sh: the cheapest configuration that keeps the latency budget, or the finding that none does.
#
#   scripts/choose-config.sh [--table FILE] [--out FILE]
#
#   --table  the measured table      (default results/m3/configs.csv)
#   --out    the choice file to write (default results/m3/choice.json)
#
# Reads the stated load, the p99 budget and the currency from data/triton/cost-model.json. Only the rows measured at
# that load are compared: a number made at another load is not a competitor. Of those rows, the accepted ones (p99 at
# or under the budget, no failed request) are ranked by cost_per_million_ok, lowest first. When no row is accepted
# the answer is "none", which is a valid result: write it down and say what you would change.
#
# results/m3/choice.json carries the result envelope (copied from the table's .meta.json), the load, the budget, the
# chosen configuration (or null), the reason and the id of every row that was compared.
#
# The last line is PASS choose-config, FAIL choose-config: <reason> or SKIP choose-config: <reason>.
# Exit codes: 0 done (including "none"), 1 a row has no readable number, 2 a file is missing or no row has the load.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
table="$NV_LAB/results/m3/configs.csv"; out="$NV_LAB/results/m3/choice.json"; cost="$NV_LAB/data/triton/cost-model.json"
usage() { echo "usage: scripts/choose-config.sh [--table FILE] [--out FILE]" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --table) [[ $# -ge 2 ]] || usage; table="$2"; shift 2 ;;
    --out) [[ $# -ge 2 ]] || usage; out="$2"; shift 2 ;;
    *) usage ;;
  esac
done
skip() { echo "SKIP choose-config: $*"; exit 2; }
fail() { echo "FAIL choose-config: $*"; exit 1; }

command -v jq > /dev/null 2>&1 || skip "jq is not installed"
[[ -s "$cost" ]] || skip "missing $cost"
[[ -s "$table" ]] || skip "no table at $table yet; measure at least one configuration first"
meta="$table.meta.json"
[[ -s "$meta" ]] || skip "no $meta beside the table"

load="$(jq -r .load "$cost")"; budget="$(jq -r .p99_budget_ms "$cost")"; currency="$(jq -r .currency "$cost")"

rows="$(jq -R -s 'split("\n") | map(select(length > 0) | split(",")) as $t | $t[0] as $h
  | [$t[1:][] | . as $r | reduce range(0; $h | length) as $i ({}; .[$h[$i]] = $r[$i])]' "$table")" || skip "cannot read $table"
at_load="$(jq --arg load "$load" '[.[] | select(.load == $load)]' <<<"$rows")"
n="$(jq length <<<"$at_load")"
[[ "$n" -gt 0 ]] || skip "no row of $table was measured at \"$load\"; measure at that load (the default of scripts/measure-config.sh)"

# every compared row needs numbers
bad="$(jq -r '[.[] | select((.p99_ms | tonumber? // null) == null or (.throughput_infer_per_s | tonumber? // null) == null) | .config_id] | join(", ")' <<<"$at_load")"
[[ -z "$bad" ]] || fail "no readable p99 or throughput in: $bad"

echo "load: $load, p99 budget: $budget ms (cost in $currency for a million inferences that met it)"
jq -r '.[] | [.config_id, .served_by, .instance_kind, .instance_count, .max_queue_delay_us, .throughput_infer_per_s, .achieved_batch, .p99_ms, .verdict, (if .cost_per_million_ok == "" then "-" else .cost_per_million_ok end)] | @tsv' <<<"$at_load" \
  | awk -F'\t' 'BEGIN { printf "%-18s %-10s %-5s %5s %9s %12s %8s %9s %-9s %10s\n", "config", "served_by", "kind", "count", "delay_us", "infer/s", "batch", "p99_ms", "verdict", "cost" }
                { printf "%-18s %-10s %-5s %5s %9s %12s %8s %9s %-9s %10s\n", $1, $2, $3, $4, $5, $6, $7, $8, $9, $10 }'

chosen="$(jq -r '[.[] | select(.verdict == "accepted" and (.cost_per_million_ok != "")) | {id: .config_id, cost: (.cost_per_million_ok | tonumber)}] | sort_by(.cost) | .[0].id // empty' <<<"$at_load")"
if [[ -n "$chosen" ]]; then
  c="$(jq -r --arg id "$chosen" '.[] | select(.config_id == $id) | .cost_per_million_ok' <<<"$at_load")"
  reason="the cheapest of the accepted rows at $load, $c $currency for a million inferences"
  echo "chosen: $chosen ($reason)"
else
  reason="every row measured at $load is over the p99 budget of $budget ms or had failed requests"
  echo "chosen: none ($reason)"
fi

mkdir -p "$(dirname "$out")"
jq -n --slurpfile m "$meta" --argjson at "$at_load" --arg load "$load" --argjson budget "$budget" --arg chosen "$chosen" --arg reason "$reason" '
  $m[0] + {load: $load, p99_budget_ms: $budget, chosen: (if $chosen == "" then null else $chosen end), reason: $reason,
           compared: [$at[] | {config_id, verdict, cost_per_million_ok}]}' > "$out" || fail "could not write $out"
echo "wrote $out"
echo "PASS choose-config"
