#!/usr/bin/env bash
# bench/paired.sh: the paired comparison of two language-model engines on one GPU.
#
#   bash bench/paired.sh --a vllm --b trtllm --track small --mix a --rate 4 --duration 45 --warmup 30 \
#                        --blocks abba --min-diff 5 --min-samples 100 --seed 42 --out results/m5/comparison.json
#   bash bench/paired.sh --plan ...same arguments...           print the schedule and the rule, start nothing
#   bash bench/paired.sh --recompute results/m5/comparison.json    work the verdict out again from the saved requests (no GPU)
#
# An engine is a folder under llm/ with start.sh and stop.sh. ONE ENGINE HOLDS THE GPU AT A TIME: the script stops both before
# it begins, starts an engine only when it differs from the block before, and stops the last one when it ends (or is interrupted).
# After each start the engine is warmed up for --warmup seconds with requests nobody times (the first run after a start can be
# slow); the warm-up numbers are kept in the file but never enter the verdict. Blocks measure --duration seconds. Both engines get
# the same requests: one seed for each pair of blocks, and a different one for the warm-up.
# The smallest difference that matters (--min-diff, percent) is written on the command line BEFORE the run. The rule is in
# bench/paired_verdict.py. Optional: --measure itl_ms|ttft_ms (default itl_ms, lower is better), --unmatched FILE (the worksheet
# of settings with no equal, default results/m5/unmatched-settings.json).
# Exit 0 a comparison was made (a verdict of inconclusive is a result), 1 a block could not be run, 2 bad arguments.
# Settings from the shell: NV_LLM_DIR (the engine folders), NV_LLM_LOAD (the load client), NV_ORIGIN, NV_PATH, NV_PYTHON.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
LLM_DIR="${NV_LLM_DIR:-$NV_LAB/llm}"
LOAD="${NV_LLM_LOAD:-$HERE/llm-load.sh}"
if [[ -n "${NV_PYTHON:-}" ]]; then py=($NV_PYTHON); else py=(uv run --no-project python); fi

usage() {
  echo "usage: bash bench/paired.sh --a ENGINE --b ENGINE [--track small|real] [--mix a|b] [--rate R] [--duration S] [--warmup S] [--blocks abba]" >&2
  echo "                            [--min-diff PERCENT] [--min-samples N] [--measure itl_ms|ttft_ms] [--seed N] [--plan] --out FILE" >&2
  echo "       bash bench/paired.sh --recompute FILE [--measure M] [--min-diff PERCENT] [--min-samples N]" >&2
  exit 2
}

a=""; b=""; track=small; mix=a; rate=4; duration=45; warmup=30; blocks=abba; min_diff=5; min_samples=100; measure=itl_ms; seed=42
out=""; plan=0; recompute=""; unmatched=""; set_measure=0; set_diff=0; set_samples=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --a) [[ $# -ge 2 ]] || usage; a="$2"; shift 2 ;;
    --b) [[ $# -ge 2 ]] || usage; b="$2"; shift 2 ;;
    --track) [[ $# -ge 2 ]] || usage; track="$2"; shift 2 ;;
    --mix) [[ $# -ge 2 ]] || usage; mix="$2"; shift 2 ;;
    --rate) [[ $# -ge 2 ]] || usage; rate="$2"; shift 2 ;;
    --duration) [[ $# -ge 2 ]] || usage; duration="$2"; shift 2 ;;
    --warmup) [[ $# -ge 2 ]] || usage; warmup="$2"; shift 2 ;;
    --blocks) [[ $# -ge 2 ]] || usage; blocks="$2"; shift 2 ;;
    --min-diff) [[ $# -ge 2 ]] || usage; min_diff="$2"; set_diff=1; shift 2 ;;
    --min-samples) [[ $# -ge 2 ]] || usage; min_samples="$2"; set_samples=1; shift 2 ;;
    --measure) [[ $# -ge 2 ]] || usage; measure="$2"; set_measure=1; shift 2 ;;
    --seed) [[ $# -ge 2 ]] || usage; seed="$2"; shift 2 ;;
    --unmatched) [[ $# -ge 2 ]] || usage; unmatched="$2"; shift 2 ;;
    --out) [[ $# -ge 2 ]] || usage; out="$2"; shift 2 ;;
    --plan) plan=1; shift ;;
    --recompute) [[ $# -ge 2 ]] || usage; recompute="$2"; shift 2 ;;
    *) usage ;;
  esac
done

# ---- recompute: no GPU, no engine ------------------------------------------------------------------------------------
if [[ -n "$recompute" ]]; then
  extra=()
  [[ $set_measure -eq 1 ]] && extra+=(--measure "$measure")
  [[ $set_diff -eq 1 ]] && extra+=(--min-diff "$min_diff")
  [[ $set_samples -eq 1 ]] && extra+=(--min-samples "$min_samples")
  "${py[@]}" "$HERE/paired_verdict.py" recompute "$recompute" "${extra[@]+"${extra[@]}"}"
  exit $?
fi

# ---- arguments ----------------------------------------------------------------------------------------------------------
[[ -n "$a" && -n "$b" ]] || usage
[[ $plan -eq 1 || -n "$out" ]] || usage
case "$track" in small|real) ;; *) echo "track must be small or real" >&2; exit 2 ;; esac
case "$mix" in a|b) ;; *) echo "mix must be a or b" >&2; exit 2 ;; esac
case "$measure" in itl_ms|ttft_ms) ;; *) echo "measure must be itl_ms or ttft_ms" >&2; exit 2 ;; esac
[[ "$blocks" =~ ^[ab]+$ && "$blocks" == *a* && "$blocks" == *b* ]] || { echo "blocks must be letters a and b, at least one of each (for example abba)" >&2; exit 2; }
for e in "$a" "$b"; do
  [[ -f "$LLM_DIR/$e/start.sh" && -f "$LLM_DIR/$e/stop.sh" ]] || { echo "no engine folder $LLM_DIR/$e with start.sh and stop.sh" >&2; exit 2; }
done
[[ "$a" != "$b" ]] || { echo "--a and --b must be different engines" >&2; exit 2; }

settings_lines() { bash "$LLM_DIR/$1/start.sh" --track "$track" --print-settings; }   # name=value lines
settings_json() { settings_lines "$1" | jq -Rn '[inputs | select(contains("=")) | capture("^(?<k>[^=]+)=(?<v>.*)$")] | map({(.k): .v}) | add // {}'; }
settings_flat() { settings_lines "$1" | tr '\n' ' ' | sed 's/ $//'; }
port_of() { settings_lines "$1" | sed -n 's/^port=//p' | head -n 1; }
pa="$(port_of "$a")"; pb="$(port_of "$b")"
[[ -n "$pa" && -n "$pb" ]] || { echo "an engine's --print-settings has no port= line" >&2; exit 2; }

schedule_names=""; i=0
while [[ $i -lt ${#blocks} ]]; do
  l="${blocks:$i:1}"; n="$a"; [[ "$l" == b ]] && n="$b"
  schedule_names="$schedule_names${schedule_names:+, }$n"; i=$((i + 1))
done

echo "paired comparison: a is $a, b is $b; track $track, mix $mix at $rate requests a second"
echo "schedule: $blocks -> $schedule_names"
echo "each block starts an engine only when it differs from the block before, warms it up for $warmup s (not in the verdict), then measures $duration s"
echo "measure: $measure (lower is better), smallest difference that matters: $min_diff percent, at least $min_samples samples a block"
echo "a block is valid with enough samples, an error rate of 1 percent or less, and a mean output length within 5 percent of the other engine's"
echo "faster: every b block is better than every a block and the means differ by the smallest difference or more; slower is the mirror; otherwise inconclusive"
echo "settings a ($a): $(settings_flat "$a")"
echo "settings b ($b): $(settings_flat "$b")"
[[ $plan -eq 1 ]] && exit 0

# ---- the run ------------------------------------------------------------------------------------------------------------
outdir="$(cd "$(dirname "$out")" 2> /dev/null && pwd)" || { mkdir -p "$(dirname "$out")"; outdir="$(cd "$(dirname "$out")" && pwd)"; }
raw="$outdir/$(basename "${out%.json}").raw"
rm -rf "$raw"; mkdir -p "$raw"; : > "$raw/blocks.jsonl"
[[ -n "$unmatched" ]] || unmatched="$NV_LAB/results/m5/unmatched-settings.json"
current=""
cleanup() { if [[ -n "$current" ]]; then bash "$LLM_DIR/$current/stop.sh" > /dev/null 2>&1; current=""; fi; }
trap cleanup EXIT
trap 'echo "interrupted: stopping the engine"; exit 130' INT TERM

echo "making sure no engine holds the GPU"
bash "$LLM_DIR/$a/stop.sh" > /dev/null 2>&1; bash "$LLM_DIR/$b/stop.sh" > /dev/null 2>&1

started_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
prev=""; k=0
while [[ $k -lt ${#blocks} ]]; do
  l="${blocks:$k:1}"; engine="$a"; role=a; port="$pa"; [[ "$l" == b ]] && { engine="$b"; role=b; port="$pb"; }
  n=$((k + 1)); bseed=$((seed + k / 2)); restarted=false; start_s=0; wdir=""
  endpoint="http://localhost:$port/v1"
  if [[ "$engine" != "$prev" ]]; then
    restarted=true
    if [[ -n "$prev" ]]; then bash "$LLM_DIR/$prev/stop.sh" > /dev/null 2>&1; current=""; fi
    echo "block $n of ${#blocks}: starting $engine"
    t0=$SECONDS
    current="$engine"
    if ! bash "$LLM_DIR/$engine/start.sh" --track "$track"; then echo "$engine did not start; no comparison file was written"; exit 1; fi
    start_s=$((SECONDS - t0))
    wdir="$raw/$n-$engine-warmup"
    echo "block $n: warm-up $warmup s (not timed)"
    NV_ORIGIN="${NV_ORIGIN:-learner-run}" bash "$LOAD" --endpoint "$endpoint" --track "$track" --mix "$mix" --rate "$rate" --duration "$warmup" --seed $((seed + 1000)) --out "$wdir" > /dev/null \
      || { echo "the warm-up run on $engine failed; no comparison file was written"; exit 1; }
  else
    echo "block $n of ${#blocks}: $engine keeps the GPU from the block before"
  fi
  mdir="$raw/$n-$engine"
  echo "block $n: measuring $engine for $duration s"
  bash "$LOAD" --endpoint "$endpoint" --track "$track" --mix "$mix" --rate "$rate" --duration "$duration" --seed "$bseed" --out "$mdir" > /dev/null \
    || { echo "the measured run on $engine failed; no comparison file was written"; exit 1; }
  jq -cn --argjson block "$n" --arg engine "$engine" --arg role "$role" --argjson restarted "$restarted" --argjson start_s "$start_s" \
    --argjson seed "$bseed" --arg dir "$mdir" --arg wdir "$wdir" \
    '{block: $block, engine: $engine, role: $role, restarted: $restarted, start_s: $start_s, seed: $seed, dir: $dir, warmup_dir: (if $wdir == "" then null else $wdir end)}' >> "$raw/blocks.jsonl"
  prev="$engine"; k=$((k + 1))
done
bash "$LLM_DIR/$prev/stop.sh" > /dev/null 2>&1; current=""

# ---- the file ------------------------------------------------------------------------------------------------------------
sha256() { if command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
pins_sha="unknown"; [[ -f "$NV_LAB/pins.env" ]] && pins_sha="$(sha256 "$NV_LAB/pins.env")"
gpu=none
if command -v nvidia-smi > /dev/null 2>&1; then gpu="$(nvidia-smi --query-gpu=name --format=csv,noheader 2> /dev/null | head -n 1)"; [[ -n "$gpu" ]] || gpu=none; fi
if [[ -f "$unmatched" ]] && jq -e 'type == "array"' "$unmatched" > /dev/null 2>&1; then um="$(jq -c . "$unmatched")"
else echo "no results/m5/unmatched-settings.json: the comparison will list no settings with no equal"; um="[]"; fi
revision="unknown"
if [[ -f "$LLM_DIR/lib.sh" ]]; then
  model_id="$(grep -m1 '^LLM_MODEL=' "$NV_LAB/pins.env" 2> /dev/null | cut -d= -f2)"; [[ "$track" == real ]] && model_id="$(grep -m1 '^LLM_MODEL_REAL=' "$NV_LAB/pins.env" 2> /dev/null | cut -d= -f2)"
  [[ -n "${NV_LLM_MODEL:-}" ]] && model_id="$NV_LLM_MODEL"
  revision="$(NV_LAB="$NV_LAB" bash -c 'source "$1"; llm_model_revision "$2"' _ "$LLM_DIR/lib.sh" "$model_id" 2> /dev/null || echo unknown)"
else model_id=""; fi
jq -n --arg origin "${NV_ORIGIN:-learner-run}" --arg path "${NV_PATH:-one-gpu}" --arg track "$track" --arg gpu "$gpu" --arg pins "$pins_sha" \
  --argjson seed "$seed" --arg started "$started_at" --arg a "$a" --arg b "$b" --arg mix "$mix" --argjson rate "$rate" \
  --argjson duration "$duration" --argjson warmup "$warmup" --arg measure "$measure" --argjson min_diff "$min_diff" \
  --argjson min_samples "$min_samples" --arg schedule "$blocks" --arg model "$model_id" --arg revision "$revision" \
  --argjson sa "$(settings_json "$a")" --argjson sb "$(settings_json "$b")" --argjson um "$um" '
  {origin: $origin, path: $path, track: $track, gpu: $gpu, pins_sha: $pins, seed: $seed, started_at: $started, a: $a, b: $b,
   mix: $mix, rate: $rate, duration_s: $duration, warmup_s: $warmup, measure: $measure, min_diff: $min_diff,
   min_samples: $min_samples, schedule: $schedule, model: $model, model_revision: $revision,
   settings_a: $sa, settings_b: $sb, unmatched_settings: $um}' > "$raw/meta.json" || exit 1
"${py[@]}" "$HERE/paired_verdict.py" build --manifest "$raw/blocks.jsonl" --meta "$raw/meta.json" --out "$out" || exit 1
echo "block table (median of $measure in ms; start and warm-up shown so a slow first run is visible):"
jq -r '.blocks[] | "  block \(.block) \(.engine): start \(.start_s) s, warm-up ttft \(.warmup_ttft_ms_median // "-") itl \(.warmup_itl_ms_median // "-"), measured median \(.median), \(.samples) samples, \(.errors) errors, \(if .valid then "valid" else "not valid" end)"' "$out"
[[ "${NV_KEEP_RAW:-0}" == 1 ]] || rm -rf "$raw"   # the per-request records worth keeping are in the requests file beside the result
echo "wrote $out and $outdir/$(jq -r .requests_file "$out")"
