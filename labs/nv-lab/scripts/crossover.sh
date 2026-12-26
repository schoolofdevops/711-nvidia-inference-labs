#!/usr/bin/env bash
# crossover.sh: from which load does a GPU instance cost less than a CPU instance, if ever?
#
#   scripts/crossover.sh [--trace FILE] [--out FILE]
#
#   --trace  a table of configurations on CPU and GPU instances, in the columns of results/m3/configs.csv
#            (default traces/m3/gpu-configs.csv, supplied: the instructor's run on one L4)
#   --out    the result file to write (default results/m3/gpu-crossover.json)
#
# For every load in the table (loads of the form "concurrency N", lowest first) it finds the cheapest ACCEPTED row on
# a CPU instance and the cheapest accepted row on a GPU instance, by cost_per_million_ok. The GPU "pays" at a load
# when it has an accepted row and either no CPU row is accepted or its cost is lower. The crossover is the lowest
# load where the GPU pays. If it never does in the table, the answer is "none in the tested range", and that is a
# result. The table's own rows carry the price of the host each was made on, so the comparison includes what the
# GPU host costs. The result file keeps the envelope of the trace (copied from its .meta.json): the origin of these
# numbers is instructor-trace, never learner-run.
#
# The last line is PASS crossover, FAIL crossover: <reason> or SKIP crossover: <reason>.
# Exit codes: 0 done (including "none"), 1 the table has no loads of the right form, 2 a file is missing.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
trace="$NV_LAB/traces/m3/gpu-configs.csv"; out="$NV_LAB/results/m3/gpu-crossover.json"
usage() { echo "usage: scripts/crossover.sh [--trace FILE] [--out FILE]" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --trace) [[ $# -ge 2 ]] || usage; trace="$2"; shift 2 ;;
    --out) [[ $# -ge 2 ]] || usage; out="$2"; shift 2 ;;
    *) usage ;;
  esac
done
skip() { echo "SKIP crossover: $*"; exit 2; }
fail() { echo "FAIL crossover: $*"; exit 1; }

command -v jq > /dev/null 2>&1 || skip "jq is not installed"
[[ -s "$trace" ]] || skip "no supplied trace at $trace"
[[ -s "$trace.meta.json" ]] || skip "no $trace.meta.json beside the trace"

result="$(jq -R -s --slurpfile m "$trace.meta.json" '
  split("\n") | map(select(length > 0) | split(",")) as $t | $t[0] as $h
  | [$t[1:][] | . as $r | reduce range(0; $h | length) as $i ({}; .[$h[$i]] = $r[$i])] as $rows
  | ([$rows[] | select(.load | test("^concurrency [0-9]+$")) | (.load | ltrimstr("concurrency ") | tonumber)] | unique) as $levels
  | def best($kind; $n): [$rows[] | select(.load == ("concurrency " + ($n | tostring)) and .instance_kind == $kind and .verdict == "accepted" and .cost_per_million_ok != "")
                          | {config_id, cost: (.cost_per_million_ok | tonumber)}] | sort_by(.cost) | .[0];
  [$levels[] as $n | {load: ("concurrency " + ($n | tostring)), cpu: best("cpu"; $n), gpu: best("gpu"; $n)}
   | .gpu_pays = (.gpu != null and (.cpu == null or .gpu.cost < .cpu.cost))] as $per
  | $m[0] + {crossover_load: ([$per[] | select(.gpu_pays) | .load] | .[0]), loads: $per,
             rule: "lowest load at which the cheapest accepted GPU row costs less than the cheapest accepted CPU row, or no CPU row is accepted"}
 ' "$trace")" || skip "cannot read $trace"
[[ "$(jq '.loads | length' <<<"$result")" -gt 0 ]] || fail "$trace has no rows with a load of the form \"concurrency N\""

jq -r '.loads[] | [.load, (.cpu.config_id // "none accepted"), (.cpu.cost // "-" | tostring), (.gpu.config_id // "none accepted"), (.gpu.cost // "-" | tostring), (if .gpu_pays then "GPU" else "CPU" end)] | @tsv' <<<"$result" \
  | awk -F'\t' 'BEGIN { printf "%-16s %-18s %10s %-18s %10s %s\n", "load", "cheapest CPU row", "cost", "cheapest GPU row", "cost", "cheaper" }
                { printf "%-16s %-18s %10s %-18s %10s %s\n", $1, $2, $3, $4, $5, $6 }'
cross="$(jq -r '.crossover_load // empty' <<<"$result")"
if [[ -n "$cross" ]]; then echo "crossover: $cross"
else echo "crossover: none in the tested range ($(jq -r '[.loads[].load] | "\(.[0]) to \(.[-1])"' <<<"$result"))"; fi

mkdir -p "$(dirname "$out")"
printf '%s\n' "$result" | jq . > "$out" || fail "could not write $out"
echo "wrote $out"
echo "PASS crossover"
