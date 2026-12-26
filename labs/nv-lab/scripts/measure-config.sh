#!/usr/bin/env bash
# measure-config.sh: measure the server that is running now and add one row to results/m3/configs.csv.
#
#   scripts/measure-config.sh --id NAME [--target triton|reference] [--concurrency N]
#
#   --id           the name of this configuration in the table (a row with the same name is replaced)
#   --target       triton (default): the server started by scripts/triton-serve.sh
#                  reference: the plain service started by scripts/reference-serve.sh
#   --concurrency  how many clients keep a request in flight (default: the load in data/triton/cost-model.json)
#
# What it does, in order (read the lines it prints; they are the commands it runs):
#   1. saves the config the server reports for the model, and a scrape of the server's counters, in results/m3/raw/
#   2. runs Performance Analyzer from the SDK image ($TRITON_SDK_IMAGE) on the Docker network nv-net, closed loop at
#      the given concurrency, one request at a time per client (-b 1), and keeps its CSV
#   3. scrapes the counters again
#   4. builds the row from the CSV, the two scrapes and the config (data/triton/config_row.py) and writes
#      results/m3/configs.csv and its .meta.json
# The numbers are made on your machine, with the performance analyzer sharing it with the server: compare rows
# of the same table with each other, never with a number from another machine.
#
# The last line is PASS measure-config, FAIL measure-config: <reason> or SKIP measure-config: <reason>.
# Exit codes: 0 row written, 1 the run failed or gave no row, 2 no server, no Docker or a bad argument.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
cd "$NV_LAB" || exit 2

skip() { echo "SKIP measure-config: $*"; exit 2; }
fail() { echo "FAIL measure-config: $*"; exit 1; }
usage() { echo "usage: scripts/measure-config.sh --id NAME [--target triton|reference] [--concurrency N]" >&2; exit 2; }

id=""; target=triton; conc=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --id) [[ $# -ge 2 ]] || usage; id="$2"; shift 2 ;;
    --target) [[ $# -ge 2 ]] || usage; target="$2"; shift 2 ;;
    --concurrency) [[ $# -ge 2 ]] || usage; conc="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ "$id" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "the id must be lower case letters, digits and hyphens" >&2; usage; }
[[ "$target" == triton || "$target" == reference ]] || usage
[[ -z "$conc" || "$conc" =~ ^[0-9]+$ ]] || usage

for tool in jq curl docker uv; do command -v "$tool" > /dev/null 2>&1 || skip "$tool is not installed"; done
[[ -r pins.env ]] || skip "no pins.env in $NV_LAB"
# shellcheck disable=SC1091
source pins.env
[[ -n "${TRITON_SDK_IMAGE:-}" ]] || skip "pins.env does not name TRITON_SDK_IMAGE"
cost=data/triton/cost-model.json
[[ -r "$cost" ]] || skip "missing $cost"
model="$(jq -r .model "$cost")"
[[ -n "$conc" ]] || conc="$(jq -r .concurrency "$cost")"

if [[ "$target" == triton ]]; then
  http="${NV_TRITON_HTTP:-localhost:8000}"; metrics="${NV_TRITON_METRICS:-localhost:8002}"; pa_target="nv-triton:8000"
  starter="scripts/triton-serve.sh"
else
  http="${NV_REFERENCE_HTTP:-localhost:8400}"; metrics="$http"; pa_target="nv-reference:8400"
  starter="scripts/reference-serve.sh"
fi
curl -sf -o /dev/null "http://$http/v2/models/$model/ready" || skip "no server answers for $model at $http; start it with $starter"

raw=results/m3/raw
mkdir -p "$raw"
curl -sf "http://$http/v2/models/$model/config" > "$raw/$id.config.json" || fail "the server did not report a config for $model"
jq -e . "$raw/$id.config.json" > /dev/null 2>&1 || fail "the server's config report is not JSON"
curl -sf "http://$metrics/metrics" > "$raw/$id.before.prom" || fail "cannot read the counters at http://$metrics/metrics"

docker network inspect nv-net > /dev/null 2>&1 || skip "the Docker network nv-net does not exist; start the server with $starter"
docker rm -f nv-pa > /dev/null 2>&1

pa_args=(perf_analyzer -m "$model" -u "$pa_target" -i http -b 1 --concurrency-range "$conc"
         --shape input__0:8 --measurement-interval 4000 --max-trials 6 -f /tmp/pa.csv)
echo "+ docker run --name nv-pa --network nv-net \"\$TRITON_SDK_IMAGE\" ${pa_args[*]}"
docker run --name nv-pa --network nv-net "$TRITON_SDK_IMAGE" "${pa_args[@]}" 2>&1 | tee "$raw/$id.pa.txt"
pa_rc=${PIPESTATUS[0]}
rm -f "$raw/$id.pa.csv"
docker cp nv-pa:/tmp/pa.csv "$raw/$id.pa.csv" > /dev/null 2>&1
docker rm -f nv-pa > /dev/null 2>&1
curl -sf "http://$metrics/metrics" > "$raw/$id.after.prom" || fail "cannot read the counters after the run"

[[ $pa_rc -eq 0 ]] || fail "Performance Analyzer exited with $pa_rc; the text above says why (see results/m3/raw/$id.pa.txt)"
[[ -s "$raw/$id.pa.csv" ]] || fail "Performance Analyzer wrote no CSV; it did not report a stable measurement. Run the same command again, or lower the load"

uv run --no-project python data/triton/config_row.py --id "$id" --served-by "$target" --load "concurrency $conc" \
  --pa-csv "$raw/$id.pa.csv" --before "$raw/$id.before.prom" --after "$raw/$id.after.prom" --config "$raw/$id.config.json" \
  --path cpu
rc=$?
[[ $rc -eq 0 ]] || fail "could not build the row for $id (the message above says why)"
echo "PASS measure-config"
