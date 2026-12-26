#!/usr/bin/env bash
# bench/llm-load.sh: the load client for the language-model labs. It wraps AIPerf in open-loop mode (requests leave at a
# fixed rate whether or not the server keeps up) and keeps the tool's per-request export.
#
#   bash bench/llm-load.sh --endpoint http://localhost:8200/v1 [--model assistant] --track small|real --mix a|b \
#                          --rate 4 --duration 45 --seed 42 --out results/m5/load-trtllm
#
# Writes into --out: requests.jsonl (the request file sent), aiperf/ (the tool's own files, the per-request export
# included), requests.out.jsonl (one small record a measured request) and summary.json (the medians, with the envelope every
# result carries). The same mix, rate, duration and seed send the same requests to every engine.
# Exit 0 done, 1 AIPerf failed, 2 bad arguments or AIPerf is not installed.
# Settings from the shell: NV_AIPERF (the command, default aiperf), NV_LLM_MODEL (the model id for the tokenizer), NV_ORIGIN, NV_PATH.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"

usage() { echo "usage: bash bench/llm-load.sh --endpoint URL [--model assistant] --track small|real --mix a|b --rate R --duration S --seed N --out DIR" >&2; exit 2; }
endpoint=""; model=assistant; track=""; mix=""; rate=""; duration=""; seed=""; out=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --endpoint) [[ $# -ge 2 ]] || usage; endpoint="$2"; shift 2 ;;
    --model) [[ $# -ge 2 ]] || usage; model="$2"; shift 2 ;;
    --track) [[ $# -ge 2 ]] || usage; track="$2"; shift 2 ;;
    --mix) [[ $# -ge 2 ]] || usage; mix="$2"; shift 2 ;;
    --rate) [[ $# -ge 2 ]] || usage; rate="$2"; shift 2 ;;
    --duration) [[ $# -ge 2 ]] || usage; duration="$2"; shift 2 ;;
    --seed) [[ $# -ge 2 ]] || usage; seed="$2"; shift 2 ;;
    --out) [[ $# -ge 2 ]] || usage; out="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[[ -n "$endpoint" && -n "$track" && -n "$mix" && -n "$rate" && -n "$duration" && -n "$seed" && -n "$out" ]] || usage
case "$track" in small|real) ;; *) echo "track must be small or real" >&2; exit 2 ;; esac
case "$mix" in a|b) ;; *) echo "mix must be a or b" >&2; exit 2 ;; esac
[[ -f "$HERE/mix-$mix.json" ]] || { echo "no mix file bench/mix-$mix.json" >&2; exit 2; }

# shellcheck disable=SC1090
source "${NV_PINS:-$NV_LAB/pins.env}" 2> /dev/null || { echo "cannot read pins.env" >&2; exit 2; }
tokenizer="${NV_LLM_MODEL:-$LLM_MODEL}"; [[ "$track" == real ]] && tokenizer="${NV_LLM_MODEL:-$LLM_MODEL_REAL}"

if [[ -n "${NV_AIPERF:-}" ]]; then aiperf=($NV_AIPERF)
else
  command -v uv > /dev/null 2>&1 && PATH="$(uv tool dir --bin 2> /dev/null || echo /nonexistent):$PATH"
  command -v aiperf > /dev/null 2>&1 || { echo "aiperf is not installed; run: uv tool install --python 3.12 \"aiperf==$AIPERF_VERSION\"" >&2; exit 2; }
  aiperf=(aiperf)
fi
if [[ -n "${NV_PYTHON:-}" ]]; then py=($NV_PYTHON); else py=(uv run --no-project python); fi

base="${endpoint%/}"; base="${base%/v1}"
mkdir -p "$out"
# enough requests that the tool never runs out: the rate over the duration, a minute of slack, and a third more
count="$(awk -v r="$rate" -v d="$duration" 'BEGIN { n = r * (d + 60) * 1.3 + 20; printf "%d", (n == int(n)) ? n : int(n) + 1 }')"
"${py[@]}" "$HERE/mixgen.py" --mix "$HERE/mix-$mix.json" --count "$count" --seed "$seed" --out "$out/requests.jsonl" > /dev/null || exit 1

started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
rm -rf "$out/aiperf"
# ---- version-sensitive: the AIPerf command line. The flags are the ones the probe batch ran against AIPerf 0.15.0;
# ---- --extra-inputs temperature:0 makes both engines sample the same way (the request file sets the length).
"${aiperf[@]}" profile --model "$model" --url "$base" --endpoint-type chat --endpoint /v1/chat/completions --streaming \
  --tokenizer "$tokenizer" --input-file "$out/requests.jsonl" --custom-dataset-type single_turn \
  --request-rate "$rate" --arrival-pattern constant --benchmark-duration "$duration" --benchmark-grace-period 30 \
  --random-seed "$seed" --extra-inputs temperature:0 --ui-type simple --output-artifact-dir "$out/aiperf" > "$out/aiperf.log" 2>&1
rc=$?
# ---- end of the version-sensitive block
export_file="$(find "$out/aiperf" -name profile_export.jsonl 2> /dev/null | head -n 1)"
if [[ $rc -ne 0 || -z "$export_file" ]]; then
  echo "aiperf failed (exit $rc); the end of its log:" >&2; tail -n 15 "$out/aiperf.log" >&2; exit 1
fi
stats="$("${py[@]}" "$HERE/aiperf_stats.py" "$export_file" --out "$out/requests.out.jsonl")" || exit 1

sha256() { if command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
pins_sha="unknown"; [[ -f "$NV_LAB/pins.env" ]] && pins_sha="$(sha256 "$NV_LAB/pins.env")"
gpu=none
if command -v nvidia-smi > /dev/null 2>&1; then gpu="$(nvidia-smi --query-gpu=name --format=csv,noheader 2> /dev/null | head -n 1)"; [[ -n "$gpu" ]] || gpu=none; fi
jq -n --argjson s "$stats" --arg origin "${NV_ORIGIN:-learner-run}" --arg path "${NV_PATH:-one-gpu}" --arg track "$track" --arg gpu "$gpu" \
  --arg pins "$pins_sha" --arg started "$started" --arg endpoint "$endpoint" --arg mix "$mix" --arg model "$tokenizer" \
  --argjson seed "$seed" --argjson rate "$rate" --argjson duration "$duration" '
  {origin: $origin, path: $path, track: $track, gpu: $gpu, pins_sha: $pins, seed: $seed, started_at: $started,
   sample_size: $s.ok, errors: $s.errors, endpoint: $endpoint, model: $model, mix: $mix, rate: $rate, duration_s: $duration,
   warmup_records: $s.warmup_records, ttft_ms_median: $s.ttft_ms_median, itl_ms_median: $s.itl_ms_median,
   mean_output_tokens: $s.mean_output_tokens}' > "$out/summary.json" || exit 1
echo "load: $(jq -r '"\(.sample_size) requests, \(.errors) errors, ttft median \(.ttft_ms_median) ms, itl median \(.itl_ms_median) ms"' "$out/summary.json") ($out/summary.json)"
