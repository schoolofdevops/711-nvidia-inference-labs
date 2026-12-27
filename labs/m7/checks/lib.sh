# Shared by the module 7 checks. Source it after setting ID.
# Every check prints exactly one final line and exits 0 (PASS), 1 (FAIL) or 2 (SKIP: this host cannot tell).
CHECKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NV_LABS="${NV_LABS:-$CHECKS_DIR/../..}"
NV_LAB="${NV_LAB:-$NV_LABS/nv-lab}"
export NV_LAB
pass() { echo "PASS $ID"; exit 0; }
fail() { echo "FAIL $ID: $*"; exit 1; }
skip() { echo "SKIP $ID: $*"; exit 2; }
need() { command -v "$1" > /dev/null 2>&1 || skip "$1 is not installed"; }
nonblank_lines() { local n; n="$(/usr/bin/grep -c '[^[:space:]]' "$1")"; [[ "$n" -ge "$2" ]]; }
# envelope <json file> <origin or ""> <workers>: the result envelope of the contract is complete and says what it should
envelope() {
  local f="$1" want_origin="$2" want_workers="$3" key rel
  rel="${f#"$NV_LAB"/}"
  [[ -f "$f" ]] || fail "no $rel yet"
  jq -e . "$f" > /dev/null 2>&1 || fail "$rel is not JSON"
  for key in origin path track workers gpu pins_sha seed started_at sample_size errors; do
    jq -e "has(\"$key\")" "$f" > /dev/null 2>&1 || fail "$rel has no \"$key\" field (the result envelope is incomplete)"
  done
  jq -e '.origin == "learner-run" or .origin == "instructor-trace" or .origin == "simulation"' "$f" > /dev/null 2>&1 || fail "$rel has origin $(jq -r .origin "$f"), not a value of the contract"
  jq -e '.path == "cpu" or .path == "one-gpu" or .path == "multi-gpu" or .path == "replay"' "$f" > /dev/null 2>&1 || fail "$rel has path $(jq -r .path "$f"), not a value of the contract"
  [[ -z "$want_origin" ]] || [[ "$(jq -r .origin "$f")" == "$want_origin" ]] || fail "$rel has origin $(jq -r .origin "$f"), expected $want_origin"
  [[ -z "$want_workers" ]] || [[ "$(jq -r .workers "$f")" == "$want_workers" ]] || fail "$rel has workers $(jq -r .workers "$f"), expected $want_workers"
}
# chat_response <json file>: a saved chat completion that names the model assistant and the worker that served it
chat_response() {
  local f="$1" rel; rel="${f#"$NV_LAB"/}"
  [[ -f "$f" ]] || fail "no $rel yet"
  jq -e . "$f" > /dev/null 2>&1 || fail "$rel is not JSON"
  [[ "$(jq -r .model "$f")" == "assistant" ]] || fail "$rel names the model $(jq -r .model "$f"), not assistant"
  [[ "$(jq -r '.choices[0].message.content // "" | length' "$f")" -gt 0 ]] || fail "$rel holds no answer text"
  jq -e '.nvext.worker_id.decode_worker_id != null' "$f" > /dev/null 2>&1 || fail "$rel has no nvext.worker_id (the request must ask for it: bash dynamo/local/ask.sh does)"
}
# classify <json list of worker ids>: same-worker, alternate or mixed (the rule of dynamo/local/route.py)
classify() {
  jq -r 'map(select(. != null)) as $i | if ($i | length) < 2 then "mixed" elif ($i | unique | length) == 1 then "same-worker"
    elif ([range(1; $i | length) | $i[.] != $i[. - 1]] | all) then "alternate" else "mixed" end' <<<"$1"
}
# summary_of <log>: sets SUM to the JSON after the last SUMMARY line of a client log (fails when the log or the line is missing)
summary_of() {
  local f="$1" rel s; rel="${f#"$NV_LAB"/}"
  [[ -f "$f" ]] || fail "no $rel yet"
  s="$(grep '^SUMMARY ' "$f" | tail -n 1 | sed 's/^SUMMARY //')"
  [[ -n "$s" ]] || fail "$rel has no SUMMARY line: the stream client did not finish (let it print SUMMARY before you go on)"
  jq -e . <<<"$s" > /dev/null 2>&1 || fail "the SUMMARY line of $rel is not JSON"
  SUM="$s"
}
# cluster_up: SKIP unless kubectl reaches a cluster
cluster_up() { need kubectl; kubectl --request-timeout=15s get nodes > /dev/null 2>&1 || skip "kubectl does not reach a cluster"; }
