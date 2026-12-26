#!/usr/bin/env bash
# Tests for reference/service.py: it answers the 20 known inputs like Triton does, speaks the protocol Performance
# Analyzer's client uses, and counts under Triton's metric names. It runs under uv with XGBoost (the version that made
# the model file) and the Triton Python client, so it needs a network connection the first time.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/reference.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
for t in jq uv curl; do command -v "$t" > /dev/null || { echo "$t is needed to run these tests"; exit 2; }; done

KNOWN="$NV/data/classifier/known_inputs.json"
XGB="$(jq -r .xgboost_version "$KNOWN")"
TMP="$(mktemp -d)"; cleanup() { [[ -n "${SVC_PID:-}" ]] && kill "$SVC_PID" 2> /dev/null; rm -rf "$TMP"; }; trap cleanup EXIT
PORT=$((20000 + RANDOM % 20000))

uv run --no-project --with "xgboost==$XGB" --with numpy python "$NV/reference/service.py" --model "$NV/data/classifier/xgboost.json" --port "$PORT" --host 127.0.0.1 > "$TMP/service.log" 2>&1 &
SVC_PID=$!
up=no; for i in $(seq 1 120); do curl -sf -o /dev/null "http://127.0.0.1:$PORT/v2/models/delay_classifier/ready" && { up=yes; break; }; sleep 1; done
eq "the service starts" "$up" "yes"
[[ "$up" == yes ]] || { cat "$TMP/service.log"; printf '%s tests, %s failed\n' "$tests" "$fails"; exit 1; }
U="http://127.0.0.1:$PORT"

# the addresses a health check and a measuring tool use
for p in /v2/health/live /v2/health/ready /v2/models/delay_classifier/ready /v2/models/delay_classifier/versions/1/ready; do
  eq "GET $p" "$(curl -s -o /dev/null -w '%{http_code}' "$U$p")" "200"
done
eq "metadata name" "$(curl -s "$U/v2/models/delay_classifier" | jq -r .name)" "delay_classifier"
eq "config max_batch_size" "$(curl -s "$U/v2/models/delay_classifier/config" | jq -r .max_batch_size)" "8192"
eq "config instance kind" "$(curl -s "$U/v2/models/delay_classifier/config" | jq -r '.instance_group[0].kind')" "KIND_CPU"
eq "config says no dynamic batching" "$(curl -s "$U/v2/models/delay_classifier/config" | jq 'has("dynamic_batching")')" "false"
eq "unknown address" "$(curl -s -o /dev/null -w '%{http_code}' "$U/v2/models/nothing/ready")" "404"

# JSON in, JSON out, the lab's request: 20 rows, answers within 0.0001 of the expected values
jq '{inputs: [{name: "input__0", datatype: "FP32", shape: [(.inputs | length), 8], data: (.inputs | flatten)}]}' "$KNOWN" > "$TMP/request.json"
curl -s "$U/metrics" > "$TMP/before.prom"
curl -s "$U/v2/models/delay_classifier/infer" -d @"$TMP/request.json" > "$TMP/answer.json"
eq "answer name" "$(jq -r '.outputs[0].name' "$TMP/answer.json")" "output__0"
eq "answer shape" "$(jq -c '.outputs[0].shape' "$TMP/answer.json")" "[20]"
eq "answer within 0.0001 of every expected value" "$(jq -r --slurpfile k "$KNOWN" '[range(0; 20) as $i | ((.outputs[0].data[$i] - $k[0].expected[$i]) | fabs)] | max < 0.0001' "$TMP/answer.json")" "true"
# the supplied comparison script agrees
(cd "$TMP" && mkdir -p lab/results/m3 lab/data && cp -R "$NV/data/classifier" lab/data/ && cp "$TMP/answer.json" lab/results/m3/answer.json)
out="$(cd "$TMP/lab" && NV_LAB="$TMP/lab" bash "$NV/scripts/known-predictions.sh" --answer results/m3/answer.json --out results/m3/p.json 2>&1)"
eq "known-predictions on the reference's answer" "$(tail -n 1 <<<"$out")" "PASS known-predictions"
# refusals are HTTP 400 with the message in an error field, and count as failures
eq "wrong shape: 400" "$(curl -s -o "$TMP/e.json" -w '%{http_code}' "$U/v2/models/delay_classifier/infer" -d '{"inputs":[{"name":"input__0","datatype":"FP32","shape":[2,3],"data":[1,2,3,4,5,6]}]}')" "400"
has "wrong shape: message" "$(jq -r .error "$TMP/e.json")" "^unexpected shape for input 'input__0' for model 'delay_classifier'. Expected \[-1,8\], got \[2,3\]$"
eq "wrong type: 400" "$(curl -s -o "$TMP/e.json" -w '%{http_code}' "$U/v2/models/delay_classifier/infer" -d '{"inputs":[{"name":"input__0","datatype":"INT32","shape":[1,8],"data":[1,2,3,4,5,6,7,8]}]}')" "400"
has "wrong type: message" "$(jq -r .error "$TMP/e.json")" "data-type is 'INT32', but model 'delay_classifier' expects 'FP32'"
eq "not JSON: 400" "$(curl -s -o /dev/null -w '%{http_code}' "$U/v2/models/delay_classifier/infer" -d 'nonsense')" "400"
curl -s "$U/metrics" > "$TMP/after.prom"
eq "one request counted" "$(awk '/^nv_inference_request_success/ {print $2}' "$TMP/after.prom")" "1"
eq "three refusals counted" "$(awk '/reason="OTHER"/ {print $2}' "$TMP/after.prom")" "3"
eq "twenty inferences counted" "$(awk '/^nv_inference_count/ {print $2}' "$TMP/after.prom")" "20"
out="$(bash "$NV/scripts/achieved-batch.sh" "$TMP/before.prom" "$TMP/after.prom" 2>&1)"
has "achieved-batch.sh reads the reference's scrapes" "$out" "^inferences: 20$"
has "achieved batch of the reference for one request of 20 rows" "$out" "^achieved batch: 20\.00$"

# the Triton Python client, which uses the binary extension as Performance Analyzer's client does
c="$(uv run --no-project --with "tritonclient[http]" --with numpy python "$NV/tests/support/reference_client.py" "$PORT" "$KNOWN" 2>&1)"
has "client: live" "$c" "^live: True$"
has "client: model ready" "$c" "^model ready: True$"
has "client: metadata" "$c" "^metadata input: input__0 FP32 \[-1, 8\]$"
has "client: config batch" "$c" "^config max_batch_size: 8192$"
has "client: config instance" "$c" "^config instance: KIND_CPU 1$"
has "client: no dynamic batching" "$c" "^config has dynamic_batching: False$"
has "client: binary answer shape" "$c" "^binary shape: \[20\]$"
has "client: binary answer value" "$c" "^binary max abs diff: \(0.000e+00\|[0-9.]*e-0[5-9]\)$"
has "client: json answer value" "$c" "^json max abs diff: \(0.000e+00\|[0-9.]*e-0[5-9]\)$"
has "client: stats inference_count" "$c" "^stats inference_count: 64$"
has "client: stats execution_count (every request executes alone)" "$c" "^stats execution_count: 7$"
has "client: stats success" "$c" "^stats success count: 7$"
has "client: wrong type refused" "$c" "^wrong type: refused:"
has "client: wrong shape refused" "$c" "^wrong shape: refused:"

# a burst of 64 connections at once, as a measuring tool opens at concurrency 32, must all be answered (the listen
# queue must be longer than the default of 5, or the first seconds of a measurement fail)
b="$(python3 "$NV/tests/support/burst_client.py" "$PORT" 64 2>&1)"
has "a burst of 64 connections is all answered" "$b" "^answered 64 of 64$"
eq "the listen queue is longer than the Python default" "$(grep -c 'request_queue_size' "$NV/reference/service.py")" "1"

printf '%s tests, %s failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
