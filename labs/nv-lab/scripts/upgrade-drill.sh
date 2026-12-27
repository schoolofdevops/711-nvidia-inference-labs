#!/usr/bin/env bash
# upgrade-drill.sh: qualify an upgrade twice, before and after, and keep a way back (module 9).
#
#   scripts/upgrade-drill.sh env old|new          the image tags and the pins_sha of the environment
#   scripts/upgrade-drill.sh build-engine old|new build the TensorRT engine with that environment's TENSORRT_IMAGE
#   scripts/upgrade-drill.sh run old|new|rollback start Triton at that environment's TRITON_IMAGE, run the suite, stop it
#                                                 (rollback first rebuilds the engine with the older builder)
#   scripts/upgrade-drill.sh compare old new      the largest difference between the two environments' classifier answers
#
# "old" is pins.next.env (the previous release pair, read over pins.env); "new" is pins.env (the pinned pair); "rollback" is
# "old" again. Versions are read only from those two files. `run` loads delay_classifier and embedder_trt, saves the
# classifier's answer for the 20 known inputs (results/m9/answer-<label>.json), counts the suite cases (each model ready,
# each known input matching) and writes results/m9/drill-<label>.json and results/m9/drill-<label>.log.
# The comparison block holds the known-predictions result of that run; its verdict stays "inconclusive": the drill compares
# answers, not speed (see compare).
# Exit codes: 0 ok, 1 a suite case failed (run) or a build failed, 2 usage or a missing tool or file.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
cd "$NV_LAB" || exit 2
usage() { echo "usage: scripts/upgrade-drill.sh env old|new | build-engine old|new | run old|new|rollback | compare old new" >&2; exit 2; }
sha() { if command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
need() { local t; for t in "$@"; do command -v "$t" > /dev/null 2>&1 || { echo "SKIP upgrade-drill: $t is not installed"; exit 2; }; done; }

# load_env old|new: sets ENV_FILE, TRITON_IMAGE, TENSORRT_IMAGE, PINS_SHA
load_env() {
  case "$1" in
    old|rollback) ENV_FILE=pins.next.env ;;
    new) ENV_FILE=pins.env ;;
    *) usage ;;
  esac
  [[ -r pins.env && -r "$ENV_FILE" ]] || { echo "SKIP upgrade-drill: cannot read pins.env or $ENV_FILE in $NV_LAB"; exit 2; }
  # shellcheck disable=SC1090,SC1091
  source pins.env; source "$ENV_FILE"
  PINS_SHA="$(sha "$ENV_FILE")"
}

cmd_env() {
  load_env "$1"
  echo "environment  : $1 ($ENV_FILE)"
  echo "TRITON_IMAGE : $TRITON_IMAGE"
  echo "TENSORRT_IMAGE: $TENSORRT_IMAGE"
  echo "pins_sha=$PINS_SHA"
}

cmd_build() {
  load_env "$1"
  echo "building the engine with $TENSORRT_IMAGE ($ENV_FILE)"
  NV_PINS="$NV_LAB/$ENV_FILE" bash "$HERE/rebuild-engine.sh"
}

cmd_run() {
  need jq curl docker
  local label="$1"; load_env "$label"
  local env_name="$label"; [[ "$label" == rollback ]] && env_name=old
  # A plan is not portable backwards: the engine now in models/ was built by the newer builder, which the older server cannot read.
  # Going back therefore rebuilds it with the older builder, the same step as `build-engine old`.
  if [[ "$label" == rollback ]]; then
    echo "rollback: the engine in models/ was built by the newer builder; rebuilding it with the older one"
    cmd_build old || { echo "FAIL upgrade-drill: the rollback rebuild failed"; exit 1; }
  fi
  local wait_s="${NV_DRILL_WAIT:-120}" ew="${NV_DRILL_ENGINE_WAIT:-20}" http="${NV_TRITON_HTTP:-localhost:8000}"
  local r="results/m9" log="results/m9/drill-$label.log" t=0
  mkdir -p "$r"; : > "$log"
  docker rm -f nv-triton > /dev/null 2>&1
  echo "starting $TRITON_IMAGE for the $label run" | tee -a "$log"
  docker run -d --name nv-triton --gpus all -p 8000:8000 -p 8001:8001 -p 8002:8002 -v "$PWD/models:/models" "$TRITON_IMAGE" \
    tritonserver --model-repository=/models --model-control-mode=explicit --load-model=delay_classifier --load-model=embedder_trt \
    --exit-on-error=false > /dev/null || { echo "FAIL upgrade-drill: docker could not start the server"; exit 1; }
  until curl -sf -o /dev/null "http://$http/v2/models/delay_classifier/ready"; do
    [[ $t -ge $wait_s ]] && break; sleep 1; t=$((t + 1))
  done
  t=0
  until curl -sf -o /dev/null "http://$http/v2/models/embedder_trt/ready"; do
    [[ $t -ge $ew ]] && break; sleep 1; t=$((t + 1))
  done
  local cases=0 passed=0 failed=() m
  for m in delay_classifier embedder_trt; do
    cases=$((cases + 1))
    if curl -sf -o /dev/null "http://$http/v2/models/$m/ready"; then passed=$((passed + 1)); echo "PASS ready:$m" | tee -a "$log"
    else failed+=("ready:$m"); echo "FAIL ready:$m" | tee -a "$log"; fi
  done
  local ans="$r/answer-$label.json" pred="$r/predictions-$label.json" i n
  curl -s "http://$http/v2/models/delay_classifier/infer" -d @results/m2/request-known.json > "$ans" 2> /dev/null
  bash "$HERE/known-predictions.sh" --answer "$ans" --out "$pred" --path one-gpu >> "$log" 2>&1
  if [[ -s "$pred" ]]; then
    n="$(jq '.rows | length' "$pred")"
    for ((i = 0; i < n; i++)); do
      cases=$((cases + 1))
      if [[ "$(jq ".rows[$i].match" "$pred")" == true ]]; then passed=$((passed + 1)); echo "PASS known-$i" >> "$log"
      else failed+=("known-$i"); echo "FAIL known-$i" | tee -a "$log"; fi
    done
  else cases=$((cases + 1)); failed+=("known-predictions"); fi
  docker logs nv-triton >> "$log" 2>&1
  docker rm -f nv-triton > /dev/null 2>&1
  local gpu=none
  command -v nvidia-smi > /dev/null 2>&1 && gpu="$(nvidia-smi --query-gpu=name --format=csv,noheader 2> /dev/null | head -n 1)"
  jq -n --arg env "$env_name" --arg img "$TRITON_IMAGE" --arg pins "$PINS_SHA" --arg gpu "${gpu:-none}" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg label "$label" --argjson cases "$cases" --argjson passed "$passed" --arg failed "$(IFS=,; echo "${failed[*]:-}")" --arg pred "$pred" \
    '{origin: (env.NV_ORIGIN // "learner-run"), path: "one-gpu", gpu: $gpu, pins_sha: $pins, seed: 712, started_at: $at, sample_size: $cases,
      errors: ($cases - $passed), env: $env, triton_image: $img,
      suite: {cases: $cases, passed: $passed, failed_ids: ($failed | split(",") | map(select(. != "")))},
      comparison: {file: $pred, verdict: "inconclusive"}}' > "$r/drill-$label.json" || exit 2
  echo "$label: $passed of $cases cases passed; wrote $r/drill-$label.json"
  [[ ${#failed[@]} -eq 0 ]] || { echo "failed: ${failed[*]}"; exit 1; }
}

cmd_compare() {
  need jq
  local a="results/m9/answer-$1.json" b="results/m9/answer-$2.json"
  [[ -s "$a" && -s "$b" ]] || { echo "SKIP upgrade-drill: run both environments first ($a, $b)"; exit 2; }
  local d
  d="$(jq -n --slurpfile a "$a" --slurpfile b "$b" '[range(0; ($a[0].outputs[0].data | length)) as $i | {i: $i, d: (($a[0].outputs[0].data[$i] - $b[0].outputs[0].data[$i]) | fabs)}]')"
  echo "max abs difference between $1 and $2: $(jq '[.[].d] | max' <<<"$d")"
  echo "cases that differ: $(jq -c '[.[] | select(.d > 0.0001) | .i]' <<<"$d")"
}

[[ $# -ge 2 ]] || usage
case "$1" in
  env) cmd_env "$2" ;;
  build-engine) cmd_build "$2" ;;
  run) cmd_run "$2" ;;
  compare) [[ $# -ge 3 ]] || usage; cmd_compare "$2" "$3" ;;
  *) usage ;;
esac
