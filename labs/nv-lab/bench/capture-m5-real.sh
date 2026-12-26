#!/usr/bin/env bash
# bench/capture-m5-real.sh: the instructor's capture of the recorded runs of module 5 (stage t-m5-real). Not part of the learner's path.
#
#   bash bench/capture-m5-real.sh [--skip-fp8]
#
# Needs one GPU with enough memory for the 7B model (about 24 GB) and about 20 GB of host memory for TensorRT-LLM, both pulled
# images, and the core stage of module 5 already run (so results/ is not touched). Leaves under traces/m5/:
#   real/suite-trtllm.json  real/suite-vllm.json  real/comparison.json  real/comparison.requests.jsonl  real/<file>.meta.json
#   real-fp8/suite-trtllm.json  real-fp8/suite-vllm.json  real-fp8/memory.json  real-fp8/<file>.meta.json  (unless --skip-fp8)
#   calibration.md
# Every number is labelled origin instructor-trace, path one-gpu, track real.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
cd "$NV_LAB" || exit 2
# shellcheck disable=SC1091
source pins.env
export NV_ORIGIN=instructor-trace NV_PATH=one-gpu
FP8_MODEL="${NV_FP8_MODEL:-RedHatAI/Qwen2.5-7B-Instruct-FP8-dynamic}"
skip_fp8=0; [[ "${1:-}" == "--skip-fp8" ]] && skip_fp8=1
T="traces/m5"; mkdir -p "$T/real" "$T/real-fp8"
fail() { echo "capture: $*" >&2; bash llm/trtllm/stop.sh > /dev/null 2>&1; bash llm/vllm/stop.sh > /dev/null 2>&1; exit 1; }
mem() { nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2> /dev/null | head -n 1; }

bash scripts/reset.sh > /dev/null 2>&1

# 1. the suites on the 7B model, one engine at a time
bash llm/trtllm/start.sh --track real || fail "trtllm did not start on the real track"
bash suite/run.sh --endpoint http://localhost:8200/v1 --track real --label trtllm --out "$T/real/suite-trtllm.json" || fail "suite on trtllm"
bash llm/trtllm/stop.sh
bash llm/vllm/start.sh --track real || fail "vllm did not start on the real track"
bash suite/run.sh --endpoint http://localhost:8100/v1 --track real --label vllm --out "$T/real/suite-vllm.json" || fail "suite on vllm"
bash llm/vllm/stop.sh

# 2. the paired comparison on the 7B model (about 1 request a second: the probe found the two engines tie here)
bash bench/paired.sh --a vllm --b trtllm --track real --mix a --rate 1 --duration 90 --warmup 45 --blocks abba --min-diff 5 --min-samples 60 --seed 42 \
  --out "$T/real/comparison.json" || fail "paired comparison on the real track"

# 3. the low-precision checkpoint: memory after load and the suite, each engine
if [[ $skip_fp8 -eq 0 ]]; then
  : > "$T/real-fp8/.mem"
  NV_LLM_MODEL="$FP8_MODEL" bash llm/trtllm/start.sh --track real || fail "trtllm did not start on the FP8 checkpoint"
  echo "trtllm $(mem)" >> "$T/real-fp8/.mem"
  NV_LLM_MODEL="$FP8_MODEL" bash suite/run.sh --endpoint http://localhost:8200/v1 --track real --label trtllm --model assistant --out "$T/real-fp8/suite-trtllm.json" || fail "suite on trtllm fp8"
  bash llm/trtllm/stop.sh
  NV_LLM_MODEL="$FP8_MODEL" bash llm/vllm/start.sh --track real || fail "vllm did not start on the FP8 checkpoint"
  echo "vllm $(mem)" >> "$T/real-fp8/.mem"
  bash suite/run.sh --endpoint http://localhost:8100/v1 --track real --label vllm --out "$T/real-fp8/suite-vllm.json" || fail "suite on vllm fp8"
  bash llm/vllm/stop.sh
  jq -Rn --arg model "$FP8_MODEL" '{origin: "instructor-trace", path: "one-gpu", track: "real", model: $model, unit: "MiB used on the card after the server answered", engines: ([inputs | split(" ") | {(.[0]): (.[1] | tonumber)}] | add)}' < "$T/real-fp8/.mem" > "$T/real-fp8/memory.json"
  rm -f "$T/real-fp8/.mem"
fi

# 4. a sidecar envelope for each file, and the calibration note
for f in "$T"/real/*.json "$T"/real-fp8/*.json; do
  [[ -f "$f" ]] || continue; case "$f" in *.meta.json) continue ;; esac
  jq '{origin, path, track, gpu, pins_sha, seed, started_at, sample_size, errors}' "$f" > "${f%.json}.meta.json" 2> /dev/null || rm -f "${f%.json}.meta.json"
done
gpu="$(nvidia-smi --query-gpu=name,memory.total --format=csv,noheader 2> /dev/null | head -n 1)"
{
  echo "# Calibration: traces/m5"
  echo
  echo "Origin: instructor-trace. Path: one-gpu. Track: real. Made on: ${gpu:-unknown}, host memory $(awk '/MemTotal/ { printf "%d GiB", $2 / 1048576 }' /proc/meminfo 2> /dev/null)."
  echo "Model: $LLM_MODEL_REAL at revision $(NV_LAB="$NV_LAB" bash -c 'source llm/lib.sh; llm_model_revision "$1"' _ "$LLM_MODEL_REAL" 2> /dev/null || echo unknown)."
  echo "Images: vLLM $VLLM_IMAGE; TensorRT-LLM $TRTLLM_IMAGE; load tool AIPerf $AIPERF_VERSION."
  echo "Settings: context limit 4096 on both engines; the values of llm/tracks.env for the real track; temperature 0."
  echo
  echo "Comparison: $(jq -r '"mix \(.mix), \(.rate) requests a second, \(.duration_s) s blocks after \(.warmup_s) s warm-up, schedule \(.schedule), measure \(.measure), smallest difference \(.min_diff) percent, verdict \(.verdict). \(.verdict_reason)"' "$T/real/comparison.json" 2> /dev/null)"
  echo
  echo "What this shows: the verdict of one paired comparison of the two engines on this model, on this card, at this rate."
  echo "What it does not show: any other GPU, any other model, a higher request rate, or a different mix. The recorded numbers are not yours; a rerun on your own card is the only check."
  [[ $skip_fp8 -eq 0 ]] && echo "The real-fp8 folder holds the suites of both engines on $FP8_MODEL and the memory in use after each server answered; it holds no timing comparison."
} > "$T/calibration.md"
echo "capture: done; files are in $T"
