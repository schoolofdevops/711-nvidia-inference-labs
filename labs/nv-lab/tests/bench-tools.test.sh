#!/usr/bin/env bash
# Tests for bench/mixgen.py, bench/aiperf_stats.py and bench/llm-load.sh. No server, no GPU, no network: AIPerf is a stub
# that copies a real per-request export (tests/support/aiperf-export-sample.jsonl, ten measured and two warm-up records).
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/bench-tools.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/.." && pwd)"
SAMPLE="$HERE/support/aiperf-export-sample.jsonl"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }
command -v python3 > /dev/null || { echo "python3 is needed to run these tests"; exit 2; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PY=python3

# ---- mixgen -------------------------------------------------------------------------------------------------------
$PY "$REAL/bench/mixgen.py" --mix "$REAL/bench/mix-a.json" --count 1000 --seed 7 --out "$T/a1.jsonl" > "$T/mix.out"; eq "mixgen exit" "$?" 0
$PY "$REAL/bench/mixgen.py" --mix "$REAL/bench/mix-a.json" --count 1000 --seed 7 --out "$T/a2.jsonl" > /dev/null
$PY "$REAL/bench/mixgen.py" --mix "$REAL/bench/mix-a.json" --count 1000 --seed 8 --out "$T/a3.jsonl" > /dev/null
eq "same seed, same file" "$(cmp -s "$T/a1.jsonl" "$T/a2.jsonl" && echo same || echo different)" same
eq "other seed, other file" "$(cmp -s "$T/a1.jsonl" "$T/a3.jsonl" && echo same || echo different)" different
eq "1000 lines" "$(wc -l < "$T/a1.jsonl" | tr -d ' ')" 1000
eq "every line has text and output_length" "$(jq -c 'select((.text | type) == "string" and (.output_length | type) == "number")' "$T/a1.jsonl" | wc -l | tr -d ' ')" 1000
eq "output lengths are the classes' lengths" "$(jq -r .output_length "$T/a1.jsonl" | sort -u | tr '\n' ' ')" "160 256 64 "
share() { jq -r --arg c "$1" '[.lines[] | select(.class == $c)] | length' "$T/a1.jsonl.classes.json"; }
a="$(share A)"; b="$(share B)"; c="$(share C)"
[[ "$a" -gt 540 && "$a" -lt 660 ]] && ok || bad "class A share of mix a is $a of 1000, expected about 600"
[[ "$b" -gt 190 && "$b" -lt 310 ]] && ok || bad "class B share of mix a is $b of 1000, expected about 250"
eq "classes add up" "$((a + b + c))" 1000
$PY "$REAL/bench/mixgen.py" --mix "$REAL/bench/mix-b.json" --count 1000 --seed 7 --out "$T/b1.jsonl" > /dev/null
[[ "$(jq -r '[.lines[] | select(.class == "B")] | length' "$T/b1.jsonl.classes.json")" -gt 480 ]] && ok || bad "class B share of mix b should be about 550"
# every class B request shares one long prefix, and the requests differ after it
prefixes="$(jq -r --slurpfile m "$T/a1.jsonl.classes.json" -s 'to_entries | map(select($m[0].lines[.key].class == "B") | .value.text[0:1500]) | unique | length' "$T/a1.jsonl")"
eq "class B shares one prefix" "$prefixes" 1
eq "class B requests still differ" "$(jq -r --slurpfile m "$T/a1.jsonl.classes.json" -s 'to_entries | map(select($m[0].lines[.key].class == "B") | .value.text) | unique | length == length' "$T/a1.jsonl")" true
$PY "$REAL/bench/mixgen.py" --mix "$REAL/bench/mix-a.json" --count 20 --seed 1 --only-class B --out "$T/only.jsonl" > /dev/null
eq "only-class B" "$(jq -r '.lines[].class' "$T/only.jsonl.classes.json" | sort -u)" B
$PY "$REAL/bench/mixgen.py" --mix "$REAL/bench/mix-a.json" --count 5 --seed 1 --only-class Z --out "$T/z.jsonl" > /dev/null 2>&1; eq "unknown class exits 2" "$?" 2

# ---- aiperf_stats -------------------------------------------------------------------------------------------------
sum="$($PY "$REAL/bench/aiperf_stats.py" "$SAMPLE" --out "$T/req.jsonl")"; eq "stats exit" "$?" 0
eq "warm-up records are counted, not kept" "$(jq -r .warmup_records <<<"$sum")" 2
eq "ten measured records" "$(wc -l < "$T/req.jsonl" | tr -d ' ')" 10
eq "no errors" "$(jq -r .errors <<<"$sum")" 0
eq "record keys" "$(jq -c 'keys' <<<"$(head -n 1 "$T/req.jsonl")")" '["error","i","itl_ms","latency_ms","output_tokens","ttft_ms"]'
want="$(jq -s '[.[] | select(.metadata.benchmark_phase == "profiling") | .metrics.time_to_first_token.value] | sort | (.[4] + .[5]) / 2' "$SAMPLE")"
eq "ttft median" "$(jq -r .ttft_ms_median <<<"$sum")" "$want"
wantitl="$(jq -s '[.[] | select(.metadata.benchmark_phase == "profiling") | .metrics.inter_token_latency.value] | sort | (.[4] + .[5]) / 2' "$SAMPLE")"
eq "itl median" "$(jq -r .itl_ms_median <<<"$sum")" "$wantitl"
eq "the server's token count is used, in the order the requests were sent" "$(jq -s '[.[] | select(.metadata.benchmark_phase == "profiling")] | sort_by(.metadata.request_start_ns) | map(.metrics.usage_completion_tokens.value) | join(",")' "$SAMPLE")" "$(jq -s 'map(.output_tokens) | join(",")' "$T/req.jsonl")"
# an error record is kept as an error and left out of the medians
(cat "$SAMPLE"; jq -c '.error = {"code": 500, "message": "boom"} | .metrics = {}' <(sed -n 5p "$SAMPLE")) > "$T/with-error.jsonl"
sum2="$($PY "$REAL/bench/aiperf_stats.py" "$T/with-error.jsonl" --out "$T/req2.jsonl")"
eq "an error is counted" "$(jq -r .errors <<<"$sum2")" 1; eq "an error is not an ok request" "$(jq -r .ok <<<"$sum2")" 10
eq "the median ignores the error" "$(jq -r .ttft_ms_median <<<"$sum2")" "$want"
eq "the error text is kept" "$(jq -r 'select(.error != null) | .error' "$T/req2.jsonl" | grep -c boom)" 1

# ---- llm-load.sh --------------------------------------------------------------------------------------------------
N="$T/nv-lab"; mkdir -p "$N" "$T/bin"; cp -R "$REAL/bench" "$N/bench"
cat > "$N/pins.env" <<'EOS'
LLM_MODEL=Org/Small-Model
LLM_MODEL_REAL=Org/Real-Model
AIPERF_VERSION=0.0.1
EOS
ln -s "$(command -v jq)" "$T/bin/jq"
cat > "$T/aiperf-stub" <<EOS
#!/usr/bin/env bash
echo "\$*" > "$T/aiperf.args"
[[ "\${STUB_AIPERF_FAIL:-no}" == yes ]] && { echo "boom: stub failure"; exit 1; }
while [[ \$# -gt 0 ]]; do [[ "\$1" == "--output-artifact-dir" ]] && dir="\$2"; shift; done
mkdir -p "\$dir"; cp "$SAMPLE" "\$dir/profile_export.jsonl"
EOS
chmod +x "$T/aiperf-stub"
load() { out="$(cd "$N" && env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T" NV_LAB="$N" NV_PYTHON=python3 NV_AIPERF="$T/aiperf-stub" ${EXTRA:-} bash "$N/bench/llm-load.sh" "$@" 2>&1)"; rc=$?; }
load --endpoint http://localhost:8200/v1 --track small --mix a --rate 4 --duration 45 --seed 42 --out "$N/results/load"
eq "load exit" "$rc" 0
has "load summary line" "$out" "^load: 10 requests, 0 errors, ttft median"
args="$(cat "$T/aiperf.args")"
for piece in "profile" "--model assistant" "--url http://localhost:8200 " "--endpoint-type chat" "--endpoint /v1/chat/completions" "--streaming" \
            "--tokenizer Org/Small-Model" "--custom-dataset-type single_turn" "--request-rate 4 " "--arrival-pattern constant" \
            "--benchmark-duration 45 " "--random-seed 42" "--extra-inputs temperature:0"; do has "aiperf argument $piece" "$args" "$piece"; done
[[ "$(wc -l < "$N/results/load/requests.jsonl" | tr -d ' ')" -ge 566 ]] && ok || bad "the request file is too short for 4 requests a second over 105 seconds"
S="$N/results/load/summary.json"
for key in origin path track gpu pins_sha seed started_at sample_size errors endpoint model mix rate duration_s ttft_ms_median itl_ms_median mean_output_tokens; do eq "summary key $key" "$(jq "has(\"$key\")" "$S")" true; done
eq "summary origin and path" "$(jq -r '[.origin, .path, .track, .mix, .seed] | join(" ")' "$S")" "learner-run one-gpu small a 42"
eq "summary medians equal the stats tool's" "$(jq -r .ttft_ms_median "$S")" "$want"
eq "requests.out.jsonl is written" "$(wc -l < "$N/results/load/requests.out.jsonl" | tr -d ' ')" 10
load --endpoint http://localhost:8200/v1 --track real --mix b --rate 1 --duration 90 --seed 3 --out "$N/results/load2"
has "real track uses the real model for the tokenizer" "$(cat "$T/aiperf.args")" "--tokenizer Org/Real-Model"
EXTRA="NV_LLM_MODEL=Other/FP8-Model" load --endpoint http://localhost:8200/v1 --track real --mix b --rate 1 --duration 90 --seed 3 --out "$N/results/load3"
has "model override reaches the tokenizer" "$(cat "$T/aiperf.args")" "--tokenizer Other/FP8-Model"
EXTRA="NV_ORIGIN=instructor-trace" load --endpoint http://localhost:8200/v1 --track small --mix a --rate 4 --duration 45 --seed 42 --out "$N/results/load4"
eq "origin from the environment" "$(jq -r .origin "$N/results/load4/summary.json")" instructor-trace
EXTRA="STUB_AIPERF_FAIL=yes" load --endpoint http://localhost:8200/v1 --track small --mix a --rate 4 --duration 45 --seed 42 --out "$N/results/load5"
eq "aiperf failure exits 1" "$rc" 1; has "aiperf failure shows its log" "$out" "boom: stub failure"
# AIPerf not installed: exit 2 with the install command
out="$(cd "$N" && env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T" NV_LAB="$N" NV_PYTHON=python3 bash "$N/bench/llm-load.sh" --endpoint http://localhost:8200/v1 --track small --mix a --rate 4 --duration 45 --seed 42 --out "$N/results/load6" 2>&1)"; rc=$?
eq "no aiperf exits 2" "$rc" 2; has "no aiperf says how to install it" "$out" "uv tool install --python 3.12 \"aiperf==0.0.1\""
load --endpoint http://localhost:8200/v1 --track huge --mix a --rate 4 --duration 45 --seed 42 --out "$N/results/x"; eq "bad track exits 2" "$rc" 2
load --track small; eq "missing arguments exit 2" "$rc" 2; has "usage" "$out" "usage:"

echo "bench-tools.test.sh: $tests tests, $fails failed"
[[ $fails -eq 0 ]]
