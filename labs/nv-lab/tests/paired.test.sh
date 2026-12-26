#!/usr/bin/env bash
# Tests for bench/paired.sh and bench/paired_verdict.py. No server, no GPU: the engines are folders of stub start and stop
# files, the load client is a stub that writes per-request records with scripted numbers.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/paired.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
hasnt() { if grep -q -- "$3" <<<"$2"; then bad "$1: unexpected line matching [$3] in: $2"; else ok; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }
command -v python3 > /dev/null || { echo "python3 is needed to run these tests"; exit 2; }

# fresh: a nv-lab folder with the supplied bench files, two stub engines (vllm on 8100, trtllm on 8200) and a stub load client.
# The load client reads these from the environment of the run:
#   STUB_ITL_<engine>   one number per measured run of that engine, in order ("5.0 5.1"); the last one repeats
#   STUB_TTFT_<engine>  time to first token of every request (default 20)
#   STUB_TOK_<engine>   output tokens of every request (default 80)
#   STUB_N              requests a run (default 120);  STUB_ERR  how many of them are errors (default 0)
fresh() {
  T="$(mktemp -d)"; N="$T/nv-lab"; mkdir -p "$N/results/m5" "$T/bin" "$T/state"
  cp -R "$REAL/bench" "$N/bench"; ln -s "$(command -v jq)" "$T/bin/jq"
  echo "LLM_MODEL=Org/Small-Model" > "$N/pins.env"
  LLMD="$T/llm"; mkdir -p "$LLMD"
  local e port
  for e in vllm trtllm; do
    port=8100; [[ $e == trtllm ]] && port=8200
    mkdir -p "$LLMD/$e"
    cat > "$LLMD/$e/start.sh" <<EOS
#!/usr/bin/env bash
if [[ "\${1:-}" == "--track" ]]; then shift 2; fi
if [[ "\${1:-}" == "--print-settings" ]]; then printf 'served_model_name=assistant\nport=$port\ncontext_limit_tokens=4096\nengine_only_setting=$e\n'; exit 0; fi
echo "start $e" >> "$T/engine.log"
[[ "\${STUB_START_FAIL:-}" == "$e" ]] && { echo "stub start failure"; exit 1; }
echo "ready after 7s: nv-$e answers on port $port"
EOS
    cat > "$LLMD/$e/stop.sh" <<EOS
#!/usr/bin/env bash
echo "stop $e" >> "$T/engine.log"
EOS
  done
  cat > "$T/load-stub" <<'EOS'
#!/usr/bin/env bash
# the stub load client: bash load-stub --endpoint URL --track T --mix M --rate R --duration D --seed S --out DIR
while [[ $# -gt 0 ]]; do case "$1" in --endpoint) ep="$2";; --out) out="$2";; --seed) seed="$2";; --duration) dur="$2";; esac; shift 2; done
case "$ep" in *:8100/*) e=vllm;; *) e=trtllm;; esac
mkdir -p "$out"
echo "$e $(basename "$out") duration=$dur seed=$seed" >> "$STUB_DIR/load.log"
case "$out" in *-warmup) itl=9.0 ;; *)
  idx=0; [[ -f "$STUB_DIR/count-$e" ]] && idx=$(cat "$STUB_DIR/count-$e"); echo $((idx + 1)) > "$STUB_DIR/count-$e"
  var="STUB_ITL_$e"; IFS=, read -r -a list <<< "${!var:-5.0}"; pick=$idx; [[ $pick -ge ${#list[@]} ]] && pick=$((${#list[@]} - 1)); itl="${list[$pick]}" ;;
esac
ttv="STUB_TTFT_$e"; ttft="${!ttv:-20}"; tkv="STUB_TOK_$e"; tok="${!tkv:-80}"
n="${STUB_N:-120}"; errs="${STUB_ERR:-0}"
awk -v n="$n" -v errs="$errs" -v itl="$itl" -v ttft="$ttft" -v tok="$tok" 'BEGIN { for (i = 0; i < n; i++) {
  if (i < errs) printf "{\"i\":%d,\"ttft_ms\":null,\"itl_ms\":null,\"latency_ms\":null,\"output_tokens\":null,\"error\":\"boom\"}\n", i;
  else printf "{\"i\":%d,\"ttft_ms\":%s,\"itl_ms\":%s,\"latency_ms\":500,\"output_tokens\":%s,\"error\":null}\n", i, ttft, itl, tok } }' > "$out/requests.out.jsonl"
echo "{}" > "$out/summary.json"
EOS
  : > "$T/engine.log"; : > "$T/load.log"
}
# run <args>   output in $out, exit code in $rc; comparison file C
run() {
  out="$(cd "$N" && env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T" NV_LAB="$N" NV_LLM_DIR="$LLMD" NV_LLM_LOAD="$T/load-stub" NV_PYTHON=python3 STUB_DIR="$T/state" ${EXTRA:-} bash "$N/bench/paired.sh" "$@" 2>&1)"; rc=$?
}
C="results/m5/comparison.json"
COMMON=(--track small --mix a --rate 4 --duration 45 --warmup 30 --blocks abba --min-diff 5 --min-samples 100 --seed 42)
cj() { jq -r "$1" "$N/$C"; }

# 1. --plan prints the schedule and the rule, starts nothing, writes nothing
fresh; run --plan --a vllm --b trtllm "${COMMON[@]}" --out "$C"
eq "plan exit" "$rc" 0
has "plan names the schedule" "$out" "schedule: abba -> vllm, trtllm, trtllm, vllm"
has "plan says when an engine restarts" "$out" "starts an engine only when it differs from the block before"
has "plan names the measure and the smallest difference" "$out" "measure: itl_ms (lower is better), smallest difference that matters: 5 percent, at least 100 samples a block"
has "plan states the rule" "$out" "faster: every b block is better than every a block and the means differ by the smallest difference or more"
has "plan prints the settings of a" "$out" "settings a (vllm): served_model_name=assistant port=8100 context_limit_tokens=4096 engine_only_setting=vllm"
has "plan prints the settings of b" "$out" "settings b (trtllm): served_model_name=assistant port=8200 context_limit_tokens=4096 engine_only_setting=trtllm"
eq "plan started nothing" "$(cat "$T/engine.log")" ""; [[ ! -e "$N/$C" ]] && ok || bad "plan wrote a comparison file"

# 2. b is faster in every block: verdict faster; one engine at a time; restarts only when the engine changes
fresh; EXTRA="STUB_ITL_vllm=5.0 STUB_ITL_trtllm=4.0" run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
eq "faster exit" "$rc" 0; eq "faster verdict" "$(cj .verdict)" faster
has "faster summary line" "$out" "^verdict: faster$"
has "faster reason" "$(cj .verdict_reason)" "every b block is faster than every a block"
eq "engine log: both stopped first, three starts, a stop after each engine" "$(tr '\n' ',' < "$T/engine.log")" "stop vllm,stop trtllm,start vllm,stop vllm,start trtllm,stop trtllm,start vllm,stop vllm,"
eq "blocks in order a b b a" "$(cj '[.blocks[].engine] | join(",")')" "vllm,trtllm,trtllm,vllm"
eq "restarted flags" "$(cj '[.blocks[].restarted] | join(",")')" "true,true,false,true"
eq "roles" "$(cj '[.blocks[].role] | join(",")')" "a,b,b,a"
eq "the start time of a restarted block is recorded" "$(cj '.blocks[0].start_s | type')" number
eq "a block that kept its server has start_s 0" "$(cj '.blocks[2].start_s')" 0
eq "warm-up medians recorded for a restarted block" "$(cj '.blocks[1].warmup_itl_ms_median')" 9
eq "no warm-up for a kept block" "$(cj '.blocks[2].warmup_itl_ms_median')" null
eq "measured medians" "$(cj '[.blocks[].median] | join(",")')" "5,4,4,5"
eq "sample counts" "$(cj '[.blocks[].samples] | join(",")')" "120,120,120,120"
eq "every block valid" "$(cj '[.blocks[].valid] | unique | join(",")')" true
eq "contract fields" "$(cj '[.a, .b, .mix, .rate, .duration_s, .warmup_s, .measure, .min_diff, .min_samples, .schedule, .seed] | join(" ")')" "vllm trtllm a 4 45 30 itl_ms 5 100 abba 42"
eq "envelope keys" "$(cj '[has("origin"), has("path"), has("track"), has("gpu"), has("pins_sha"), has("seed"), has("started_at"), has("sample_size"), has("errors")] | unique | join(",")')" true
eq "origin and path" "$(cj '[.origin, .path, .track] | join(" ")')" "learner-run one-gpu small"
eq "sample size is the sum of the blocks" "$(cj .sample_size)" 480
eq "settings of both engines are recorded" "$(cj '[.settings_a.engine_only_setting, .settings_b.engine_only_setting, .settings_a.port, .settings_b.port] | join(" ")')" "vllm trtllm 8100 8200"
eq "the per-request file is beside it" "$(cj .requests_file)" "comparison.requests.jsonl"
eq "per-request lines" "$(wc -l < "$N/results/m5/comparison.requests.jsonl" | tr -d ' ')" 480
eq "per-request line keys" "$(head -n 1 "$N/results/m5/comparison.requests.jsonl" | jq -c 'keys')" '["block","engine","error","i","itl_ms","latency_ms","output_tokens","ttft_ms"]'
# prompts: one seed for each pair of blocks, a different one for the warm-up
eq "seeds of the measured blocks" "$(grep -v warmup "$T/state/load.log" | sed 's/.*seed=//' | tr '\n' ',')" "42,42,43,43,"
eq "the warm-up uses its own seed" "$(grep warmup "$T/state/load.log" | sed 's/.*seed=//' | sort -u | tr '\n' ',')" "1042,"
eq "warm-up runs only after a start" "$(grep -c warmup "$T/state/load.log")" 3
eq "the warm-up lasts --warmup seconds" "$(grep warmup "$T/state/load.log" | sed 's/.*duration=\([0-9]*\).*/\1/' | sort -u)" 30

# 3. mirrored and inconclusive cases
fresh; EXTRA="STUB_ITL_vllm=4.0 STUB_ITL_trtllm=5.0" run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
eq "slower verdict" "$(cj .verdict)" slower; has "slower reason" "$(cj .verdict_reason)" "every b block is slower than every a block"
fresh; EXTRA="STUB_ITL_vllm=5.0,4.3 STUB_ITL_trtllm=4.4,5.1" run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
eq "overlap is inconclusive" "$(cj .verdict)" inconclusive; has "overlap reason" "$(cj .verdict_reason)" "the blocks overlap"
fresh; EXTRA="STUB_ITL_vllm=5.0 STUB_ITL_trtllm=4.9" run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
eq "a small gap is inconclusive" "$(cj .verdict)" inconclusive; has "small gap reason" "$(cj .verdict_reason)" "the means differ by 2.0 percent, less than the smallest difference that matters, 5 percent"
fresh; EXTRA="STUB_ITL_vllm=5.0 STUB_ITL_trtllm=4.9" run --a vllm --b trtllm --track small --mix a --rate 4 --duration 45 --warmup 30 --blocks abba --min-diff 2 --min-samples 100 --seed 42 --out "$C"
eq "a gap exactly at the smallest difference counts (no float surprise)" "$(cj .verdict)" faster

# 4. an invalid block makes the verdict inconclusive and says why
fresh; EXTRA="STUB_ITL_vllm=5.0 STUB_ITL_trtllm=4.0 STUB_N=50" run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
eq "too few samples: inconclusive" "$(cj .verdict)" inconclusive; has "too few samples: reason" "$(cj .verdict_reason)" "block 1 (vllm) has 50 samples, fewer than 100"
eq "invalid flags" "$(cj '[.blocks[].valid] | unique | join(",")')" false
fresh; EXTRA="STUB_ITL_vllm=5.0 STUB_ITL_trtllm=4.0 STUB_ERR=5" run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
eq "errors above one percent: inconclusive" "$(cj .verdict)" inconclusive; has "error rate reason" "$(cj .verdict_reason)" "error rate 4.2 percent, above 1 percent"
fresh; EXTRA="STUB_ITL_vllm=5.0 STUB_ITL_trtllm=4.0 STUB_TOK_vllm=80 STUB_TOK_trtllm=90" run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
eq "different answer lengths: inconclusive" "$(cj .verdict)" inconclusive; has "length reason" "$(cj .verdict_reason)" "mean output length 90.0 tokens differs from the other engine's 80.0 by 12.5 percent, more than 5 percent"
fresh; EXTRA="STUB_ITL_vllm=5.0 STUB_ITL_trtllm=4.0 STUB_TTFT_vllm=20 STUB_TTFT_trtllm=30" run --a vllm --b trtllm "${COMMON[@]}" --measure ttft_ms --out "$C"
eq "the measure is chosen on the command line" "$(cj '[.measure, .verdict] | join(" ")')" "ttft_ms slower"
eq "both medians are kept whatever the measure" "$(cj '[.blocks[0].ttft_ms_median, .blocks[0].itl_ms_median] | join(" ")')" "20 5"

# 5. the unmatched settings worksheet is copied in; a missing one is said out loud
fresh; echo '[{"setting":"chunked prefill","trtllm":"False","vllm":"True","why":"x"}]' > "$N/results/m5/unmatched-settings.json"
run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
eq "unmatched settings copied" "$(cj '.unmatched_settings | length')" 1; eq "unmatched setting name" "$(cj '.unmatched_settings[0].setting')" "chunked prefill"
fresh; run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
has "a missing worksheet is reported" "$out" "no results/m5/unmatched-settings.json"; eq "empty list when there is none" "$(cj '.unmatched_settings | length')" 0

# 6. a schedule that is not abba, and the origin
fresh; EXTRA="NV_ORIGIN=instructor-trace" run --a vllm --b trtllm "${COMMON[@]/abba/abab}" --out "$C"
eq "abab restarts every block" "$(cj '[.blocks[].restarted] | join(",")')" "true,true,true,true"; eq "origin from the environment" "$(cj .origin)" instructor-trace
eq "abab seeds" "$(grep -v warmup "$T/state/load.log" | sed 's/.*seed=//' | tr '\n' ',')" "42,42,43,43,"

# 7. a start that fails: exit 1, no comparison file, the running engine is stopped
fresh; EXTRA="STUB_START_FAIL=trtllm" run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
eq "start failure exit" "$rc" 1; has "start failure message" "$out" "trtllm did not start"; [[ ! -e "$N/$C" ]] && ok || bad "a failed run wrote a comparison file"
eq "the last line of the engine log is a stop" "$(tail -n 1 "$T/engine.log" | cut -d' ' -f1)" stop

# 8. recompute: a second engineer needs no GPU
fresh; EXTRA="STUB_ITL_vllm=5.0 STUB_ITL_trtllm=4.0" run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
run --recompute "$C"
eq "recompute exit" "$rc" 0; has "recompute says match" "$out" "^recompute: MATCH$"; has "recompute prints both verdicts" "$out" "stored verdict: faster"
eq "recompute started nothing new" "$(wc -l < "$T/engine.log" | tr -d ' ')" 8
# tampering with the verdict
jq '.verdict = "slower"' "$N/$C" > "$T/tmp.json" && mv "$T/tmp.json" "$N/$C"
run --recompute "$C"; eq "a changed verdict does not match" "$rc" 1; has "mismatch line" "$out" "^recompute: MISMATCH"
# tampering with the data: every b request made slow
fresh; EXTRA="STUB_ITL_vllm=5.0 STUB_ITL_trtllm=4.0" run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
jq -c 'if .engine == "trtllm" then .itl_ms = 9 else . end' "$N/results/m5/comparison.requests.jsonl" > "$T/req.jsonl" && mv "$T/req.jsonl" "$N/results/m5/comparison.requests.jsonl"
run --recompute "$C"; eq "changed requests do not match" "$rc" 1; has "the recomputed verdict is the new one" "$out" "recomputed verdict: slower"
# a what-if: another smallest difference, chosen after the fact, is allowed but named
fresh; EXTRA="STUB_ITL_vllm=5.0 STUB_ITL_trtllm=4.0" run --a vllm --b trtllm "${COMMON[@]}" --out "$C"
run --recompute "$C" --min-diff 50; eq "what-if exit" "$rc" 0; has "what-if verdict" "$out" "recomputed verdict: inconclusive"; has "what-if is named" "$out" "differs from the plan fixed before the run"
run --recompute results/m5/absent.json; eq "missing file exits 2" "$rc" 2

# 9. bad arguments
fresh; run --a vllm --b trtllm "${COMMON[@]/abba/aaaa}" --out "$C"; eq "a schedule with one engine exits 2" "$rc" 2
fresh; run --a vllm --b missing "${COMMON[@]}" --out "$C"; eq "an engine without a folder exits 2" "$rc" 2; has "names the folder" "$out" "no engine folder"
fresh; run --a vllm --b trtllm "${COMMON[@]}" --measure latency --out "$C"; eq "unknown measure exits 2" "$rc" 2
fresh; run --a vllm --b trtllm "${COMMON[@]}"; eq "no --out exits 2" "$rc" 2; has "usage" "$out" "usage:"

echo "paired.test.sh: $tests tests, $fails failed"
[[ $fails -eq 0 ]]
