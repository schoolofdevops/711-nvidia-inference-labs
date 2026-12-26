# Shared by the module 5 checks. Source it after setting ID.
# Every check prints exactly one final line and exits 0 (PASS), 1 (FAIL) or 2 (SKIP: this host cannot tell).
CHECKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NV_LABS="${NV_LABS:-$CHECKS_DIR/../..}"
NV_LAB="${NV_LAB:-$NV_LABS/nv-lab}"
export NV_LAB
pass() { echo "PASS $ID"; exit 0; }
fail() { echo "FAIL $ID: $*"; exit 1; }
skip() { echo "SKIP $ID: $*"; exit 2; }
need() { command -v "$1" > /dev/null 2>&1 || skip "$1 is not installed"; }
# need_py: the paired tools run through uv unless NV_PYTHON names another interpreter (the tests do)
need_py() { [[ -n "${NV_PYTHON:-}" ]] || need uv; }
# envelope <json file> <path> <track> <origin or "">: fail unless the result envelope is complete and says what it should
envelope() {
  local f="$1" want_path="$2" want_track="$3" want_origin="${4:-}" key rel
  rel="${f#"$NV_LAB"/}"
  [[ -f "$f" ]] || fail "no $rel yet"
  jq -e . "$f" > /dev/null 2>&1 || fail "$rel is not JSON"
  for key in origin path track gpu pins_sha seed started_at sample_size errors; do
    jq -e "has(\"$key\")" "$f" > /dev/null 2>&1 || fail "$rel has no \"$key\" field (the result envelope is incomplete)"
  done
  jq -e '.origin == "learner-run" or .origin == "instructor-trace"' "$f" > /dev/null 2>&1 \
    || fail "$rel has origin $(jq -r .origin "$f"); it must be learner-run or instructor-trace"
  [[ -z "$want_origin" ]] || [[ "$(jq -r .origin "$f")" == "$want_origin" ]] || fail "$rel has origin $(jq -r .origin "$f"), expected $want_origin"
  [[ "$(jq -r .path "$f")" == "$want_path" ]] || fail "$rel has path $(jq -r .path "$f"), expected $want_path"
  [[ "$(jq -r .track "$f")" == "$want_track" ]] || fail "$rel has track $(jq -r .track "$f"), expected $want_track"
}
# comparison_ok <json file> <engine a> <engine b> <measure>: the comparison file is complete and its verdict is a verdict
comparison_ok() {
  local f="$1" ea="$2" eb="$3" m="$4" rel key
  rel="${f#"$NV_LAB"/}"
  for key in a b mix rate duration_s warmup_s measure min_diff min_samples blocks verdict verdict_reason settings_a settings_b unmatched_settings requests_file; do
    jq -e "has(\"$key\")" "$f" > /dev/null 2>&1 || fail "$rel has no \"$key\" field"
  done
  [[ "$(jq -r .a "$f")" == "$ea" && "$(jq -r .b "$f")" == "$eb" ]] || fail "$rel compares $(jq -r .a "$f") with $(jq -r .b "$f"), expected $ea with $eb"
  [[ "$(jq -r .measure "$f")" == "$m" ]] || fail "$rel measures $(jq -r .measure "$f"), expected $m"
  jq -e '.verdict == "faster" or .verdict == "slower" or .verdict == "inconclusive"' "$f" > /dev/null 2>&1 \
    || fail "$rel has verdict $(jq -r .verdict "$f"); it must be faster, slower or inconclusive"
  [[ "$(jq '.blocks | length' "$f")" -eq 4 ]] || fail "$rel has $(jq '.blocks | length' "$f") blocks, expected 4"
  [[ "$(jq -r '[.blocks[].role] | join("")' "$f")" == "abba" ]] || fail "$rel blocks are not in the order a, b, b, a"
  [[ "$(jq '[.blocks[] | select(.restarted == true and .warmup_itl_ms_median == null)] | length' "$f")" -eq 0 ]] \
    || fail "$rel has a restarted block with no warm-up numbers"
  [[ -f "$(dirname "$f")/$(jq -r .requests_file "$f")" ]] || fail "the per-request file $(jq -r .requests_file "$f") is missing beside $rel"
}
# recomputes <json file>: the verdict follows from the saved per-request file
recomputes() {
  local f="$1" rel out
  rel="${f#"$NV_LAB"/}"
  need_py
  out="$(cd "$NV_LAB" && bash bench/paired.sh --recompute "$f" 2>&1)" || fail "bench/paired.sh --recompute $rel does not match the stored verdict ($(echo "$out" | /usr/bin/grep -E '^recompute: ' | tail -n 1))"
}
# nonblank_lines <file> <n>: at least n lines with text in them
nonblank_lines() {
  local n
  n="$(/usr/bin/grep -c '[^[:space:]]' "$1")"
  [[ "$n" -ge "$2" ]]
}
