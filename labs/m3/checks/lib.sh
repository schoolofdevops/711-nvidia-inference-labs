# Shared by the module 3 checks. Source it after setting ID.
# Every check prints exactly one final line and exits 0 (PASS), 1 (FAIL) or 2 (SKIP: this host cannot tell).
CHECKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NV_LABS="${NV_LABS:-$CHECKS_DIR/../..}"
NV_LAB="${NV_LAB:-$NV_LABS/nv-lab}"
pass() { echo "PASS $ID"; exit 0; }
fail() { echo "FAIL $ID: $*"; exit 1; }
skip() { echo "SKIP $ID: $*"; exit 2; }
need() { command -v "$1" > /dev/null 2>&1 || skip "$1 is not installed"; }
# envelope <json file>: fail unless the result envelope is complete
envelope() {
  local f="$1" key
  jq -e . "$f" > /dev/null 2>&1 || fail "$f is not JSON"
  for key in origin path gpu pins_sha seed started_at sample_size errors; do
    jq -e "has(\"$key\")" "$f" > /dev/null 2>&1 || fail "$f has no \"$key\" field (the result envelope is incomplete)"
  done
  jq -e '.origin == "learner-run" or .origin == "instructor-trace"' "$f" > /dev/null 2>&1 \
    || fail "$f has origin $(jq -r .origin "$f"); it must be learner-run or instructor-trace"
}
# table_json <csv file>: the table as a JSON array of objects, one for each row (values are strings)
table_json() {
  jq -R -s 'split("\n") | map(select(length > 0) | split(",")) as $t | $t[0] as $h
    | [$t[1:][] | . as $r | reduce range(0; $h | length) as $i ({}; .[$h[$i]] = $r[$i])]' "$1"
}
COST_MODEL="$NV_LAB/data/triton/cost-model.json"
TABLE="$NV_LAB/results/m3/configs.csv"
RAW="$NV_LAB/results/m3/raw"
TABLE_HEADER="config_id,served_by,instance_kind,instance_count,max_batch_size,max_queue_delay_us,load,throughput_infer_per_s,achieved_batch,p50_ms,p95_ms,p99_ms,sample_size,errors,host_price_per_hour,cost_per_million_ok,verdict"
# row_field <rows json> <config_id> <field>: one value of one row, empty when the row or the field is not there
row_field() { jq -r --arg id "$2" --arg f "$3" '[.[] | select(.config_id == $id)][0][$f] // empty' <<<"$1"; }
# counter <prom file> <metric>: the sum of delay_classifier's series of one counter in one scrape
counter() { awk -v m="$2" 'index($0, m "{") == 1 && index($0, "model=\"delay_classifier\"") > 0 { s += $NF; n++ } END { if (n > 0) printf "%.0f", s }' "$1"; }
