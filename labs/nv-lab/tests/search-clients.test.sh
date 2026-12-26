#!/usr/bin/env bash
# Tests for data/search/agree.py, retrieval.py, step_timing.py and engine_input.py against a stand-in for Triton's infer
# address (tests/support/mock_pipeline.py) and a tiny word-level tokenizer. They need uv and fetch small wheels.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/search-clients.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v uv > /dev/null || { echo "skipped: uv is not installed"; exit 0; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }
UVDIR="$(dirname "$(command -v uv)")"
UVPATH="/usr/bin:/bin:/opt/homebrew/bin:$UVDIR"

T="$(mktemp -d)"; N="$T/nv-lab"; S="$N/data/search"; mkdir -p "$S" "$N/results/m4"
cp "$REAL/data/search/"{nvlib.py,agree.py,retrieval.py,step_timing.py,engine_input.py,searchlib.py,pipeline.json,queries.json,corpus.jsonl} "$S/"
echo "TRITON_IMAGE=example.test/triton@sha256:aaa" > "$N/pins.env"
if ! env -i HOME="$HOME" PATH="$UVPATH" uv run --no-project --with onnx --with numpy --with 'tokenizers<1' python "$HERE/support/make_toy_search.py" "$T/toy" "$S/corpus.jsonl" > /dev/null 2>&1; then
  echo "skipped: uv could not fetch the small wheels"; exit 0
fi
cp "$T/toy/embedder/tokenizer.json" "$S/embedder-tokenizer.json"
# a reference: ten queries, eight candidates each, ranked by a fixed order
jq -c '{k: 8, p: 64, queries: [.queries[] | {id, text, candidates: [range(0; 8) | . + 3], scores: [range(0; 8)], ranked: [range(0; 8) | 10 - .]}]}' "$S/queries.json" > "$S/reference.json"
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
URL="http://127.0.0.1:$port"
start_mock() { env -i HOME="$HOME" PATH="$UVPATH" MOCK_REFERENCE="$S/reference.json" "$@" uv run --no-project --with numpy python "$HERE/support/mock_pipeline.py" "$port" > /dev/null 2>&1 & MOCK=$!; sleep 4; }
stop_mock() { kill "$MOCK" 2> /dev/null; wait "$MOCK" 2> /dev/null; }
py() { out="$(cd "$N" && env -i HOME="$HOME" PATH="$UVPATH" NV_GPU="Test GPU" uv run --no-project --with 'tokenizers<1' --with numpy python "$@" 2>&1)"; rc=$?; }
last() { printf '%s\n' "$out" | tail -n 1; }

# ---- agree.py ------------------------------------------------------------------------------------------------------
start_mock MOCK_NOISE=0.00001
py data/search/agree.py --url "$URL"
eq "agree exit" "$rc" 0; eq "agree last line" "$(last)" "PASS agreement"
A="$N/results/m4/agreement.json"
for k in origin path gpu pins_sha seed started_at sample_size errors tolerance max_abs_diff min_cosine passed; do eq "agree has $k" "$(jq "has(\"$k\")" "$A")" true; done
eq "agree path" "$(jq -r .path "$A")" one-gpu; eq "agree origin" "$(jq -r .origin "$A")" learner-run; eq "agree gpu" "$(jq -r .gpu "$A")" "Test GPU"
eq "agree sixteen sentences" "$(jq '[.sample_size, (.rows | length)]' -c "$A")" "[16,16]"
eq "agree tolerance from the pipeline file" "$(jq -c .tolerance "$A")" '{"max_abs_diff":0.001,"min_cosine":0.9999}'
eq "agree passed" "$(jq .passed "$A")" true
eq "agree the numbers are real" "$(jq '.max_abs_diff > 0 and .max_abs_diff < 0.001 and .min_cosine > 0.9999' "$A")" true
eq "agree models named" "$(jq -c '[.reference, .model]' "$A")" '["embedder_onnx","embedder_trt"]'
py data/search/agree.py --url "$URL" --max-abs-diff 1e-9; eq "agree tight tolerance exit" "$rc" 1; has "agree tight tolerance line" "$out" "^FAIL agreement: outside the tolerance"
eq "agree tight tolerance is recorded as failed" "$(jq .passed "$A")" false
py data/search/agree.py --url "$URL" --model embedder_trt_fp16 --out "$N/results/m4/agreement-fp16.json"; eq "agree other model exit" "$rc" 0
eq "agree other model file" "$(jq -r .model "$N/results/m4/agreement-fp16.json")" embedder_trt_fp16
stop_mock
start_mock MOCK_NOISE=0.01
py data/search/agree.py --url "$URL"; eq "agree noisy engine exit" "$rc" 1; has "agree noisy engine line" "$out" "^FAIL agreement: outside the tolerance"; eq "agree noisy engine passed false" "$(jq .passed "$A")" false
stop_mock
start_mock MOCK_FAIL=embedder_trt
py data/search/agree.py --url "$URL"; eq "agree refused exit" "$rc" 1; has "agree refused shows the message" "$out" "^FAIL agreement: HTTP 500 from embedder_trt: .*stand-in refuses"
stop_mock
py data/search/agree.py --url "$URL"; eq "agree no server exit" "$rc" 2; has "agree no server line" "$out" "^SKIP agreement: the server does not answer"
mv "$S/embedder-tokenizer.json" "$T/tok.json"; py data/search/agree.py --url "$URL"; eq "agree no tokenizer exit" "$rc" 2; has "agree no tokenizer says what to run" "$out" "prepare-search.sh"; mv "$T/tok.json" "$S/embedder-tokenizer.json"

# ---- retrieval.py --------------------------------------------------------------------------------------------------
start_mock
py data/search/retrieval.py --url "$URL"
eq "retrieval exit" "$rc" 0; eq "retrieval last line" "$(last)" "PASS retrieval"
R="$N/results/m4/retrieval.json"
for k in origin path gpu pins_sha seed started_at sample_size errors rule queries all_match; do eq "retrieval has $k" "$(jq "has(\"$k\")" "$R")" true; done
eq "retrieval ten queries" "$(jq '.queries | length' "$R")" 10; eq "retrieval all match" "$(jq .all_match "$R")" true
eq "retrieval top three" "$(jq -c '.queries[0] | [.reference_top, .pipeline_top]' "$R")" "[[10,9,8],[10,9,8]]"
has "retrieval says how many" "$out" "10 of 10 queries match the reference"
stop_mock
start_mock MOCK_DIFFER=q03
py data/search/retrieval.py --url "$URL"; eq "retrieval one differs exit" "$rc" 1; has "retrieval one differs line" "$out" "^FAIL retrieval: the top 3 differ for q03$"
eq "retrieval one differs recorded" "$(jq -c '[.matches, .all_match, (.queries[2].match)]' "$R")" "[9,false,false]"
has "retrieval marks the difference" "$out" "^DIFFER q03"
stop_mock
start_mock MOCK_FAIL=search_pipeline
py data/search/retrieval.py --url "$URL"; eq "retrieval refused exit" "$rc" 1; has "retrieval refused line" "$out" "^FAIL retrieval: HTTP 500"
stop_mock
py data/search/retrieval.py --url "$URL"; eq "retrieval no server exit" "$rc" 2
mv "$S/reference.json" "$T/ref.json"; py data/search/retrieval.py --url "$URL"; eq "retrieval no reference exit" "$rc" 2; has "retrieval no reference says what to run" "$out" "prepare-search.sh"; mv "$T/ref.json" "$S/reference.json"

# ---- step_timing.py ------------------------------------------------------------------------------------------------
start_mock MOCK_SLOW_reranker=15
py data/search/step_timing.py --url "$URL" --samples 20 --warmup 2
eq "timing exit" "$rc" 0; eq "timing last line" "$(last)" "PASS step-timing"
C="$N/results/m4/steps.csv"
eq "timing header" "$(head -n 1 "$C")" "step,mean_ms,p95_ms,share,sample_size"
eq "timing five rows" "$(tail -n +2 "$C" | wc -l | tr -d ' ')" 5
eq "timing step order" "$(tail -n +2 "$C" | cut -d, -f1 | tr '\n' ' ')" "query_tokenizer embedder_trt index_lookup reranker search_pipeline "
eq "timing sample sizes" "$(tail -n +2 "$C" | cut -d, -f5 | sort -u | tr '\n' ' ')" "20 "
eq "timing shares add to one" "$(tail -n +2 "$C" | head -n 4 | cut -d, -f4 | paste -sd+ - | bc -l | awk '{printf "%.2f", $1}')" "1.00"
eq "timing the pipeline row has no share" "$(tail -n 1 "$C" | cut -d, -f4)" ""
eq "timing the slow step owns the most" "$(tail -n +2 "$C" | head -n 4 | sort -t, -k4 -nr | head -n 1 | cut -d, -f1)" "reranker"
has "timing says who owns the time" "$out" "the largest share of the four steps: reranker"
M="$C.meta.json"
for k in origin path gpu pins_sha seed started_at sample_size errors; do eq "timing meta has $k" "$(jq "has(\"$k\")" "$M")" true; done
eq "timing meta path" "$(jq -r .path "$M")" one-gpu; eq "timing meta sample size" "$(jq .sample_size "$M")" 20
py data/search/step_timing.py --url "$URL" --samples 5 --warmup 1 --out "$N/results/m4/steps-slow.csv"; eq "timing other output exit" "$rc" 0
eq "timing other output has its meta" "$([[ -s "$N/results/m4/steps-slow.csv.meta.json" ]] && echo yes)" yes
stop_mock
start_mock MOCK_SLOW_query_tokenizer=30
py data/search/step_timing.py --url "$URL" --samples 10 --warmup 1 --out "$N/results/m4/steps-slow.csv"
eq "timing the slow tokenizer owns the most" "$(tail -n +2 "$N/results/m4/steps-slow.csv" | head -n 4 | sort -t, -k4 -nr | head -n 1 | cut -d, -f1)" "query_tokenizer"
stop_mock
start_mock MOCK_FAIL=index_lookup
py data/search/step_timing.py --url "$URL" --samples 3 --warmup 1; eq "timing refused exit" "$rc" 1; has "timing refused line" "$out" "^FAIL step-timing: HTTP 500 from index_lookup"
stop_mock
py data/search/step_timing.py --url "$URL" --samples 3 --warmup 1; eq "timing no server exit" "$rc" 2; has "timing no server line" "$out" "^SKIP step-timing"

# ---- engine_input.py -----------------------------------------------------------------------------------------------
start_mock
py data/search/engine_input.py --url "$URL" --length 64 --batch 8; eq "input in the profile exit" "$rc" 0; has "input in the profile line" "$out" "^length 64 batch 8 -> HTTP 200$"; has "input in the profile shape" "$out" "^output shape \[1, 384\]"
py data/search/engine_input.py --url "$URL" --length 129; eq "input above the profile exit" "$rc" 1; has "input above the profile line" "$out" "^length 129 batch 1 -> HTTP 500$"; has "input above the profile message" "$out" "between 8 and 128 but received 129"
py data/search/engine_input.py --url "$URL" --length 5; eq "input below the profile exit" "$rc" 1
stop_mock
py data/search/engine_input.py --url "$URL" --length 64; eq "input no server exit" "$rc" 2

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
