# Shared by the module 8 checks. Source it after setting ID. Every check prints one final line and exits 0 (PASS), 1 (FAIL) or 2 (SKIP).
CHECKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NV_LABS="${NV_LABS:-$CHECKS_DIR/../..}"
NV_LAB="${NV_LAB:-$NV_LABS/nv-lab}"
export NV_LAB
pass() { echo "PASS $ID"; exit 0; }
fail() { echo "FAIL $ID: $*"; exit 1; }
skip() { echo "SKIP $ID: $*"; exit 2; }
need() { command -v "$1" > /dev/null 2>&1 || skip "$1 is not installed"; }
# envelope <json> <origin> <path>: the result envelope is complete and says what it should
envelope() {
  local f="$1" want_origin="$2" want_path="$3" key rel; rel="${f#"$NV_LAB"/}"
  [[ -f "$f" ]] || fail "no $rel yet"
  jq -e . "$f" > /dev/null 2>&1 || fail "$rel is not JSON"
  for key in origin path track workers gpu pins_sha seed started_at sample_size errors; do
    jq -e "has(\"$key\")" "$f" > /dev/null 2>&1 || fail "$rel has no \"$key\" field (the result envelope is incomplete)"
  done
  [[ "$(jq -r .origin "$f")" == "$want_origin" ]] || fail "$rel has origin $(jq -r .origin "$f"), expected $want_origin"
  [[ "$(jq -r .path "$f")" == "$want_path" ]] || fail "$rel has path $(jq -r .path "$f"), expected $want_path"
}
# cfgval <key>: the value of a setting in dynamo/k8s/planner.yaml (first match, comment stripped)
cfgval() { sed -n "s/^ *$1: *\([^ #]*\).*/\1/p" "$NV_LAB/dynamo/k8s/planner.yaml" | head -n 1; }
