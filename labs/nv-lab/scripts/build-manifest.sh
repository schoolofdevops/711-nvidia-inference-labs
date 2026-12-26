#!/usr/bin/env bash
# build-manifest.sh: write engines/build-manifest.json, the record of how an engine was built.
#
#   scripts/build-manifest.sh [--log F] [--onnx F] [--engine F] [--precision P] [--out F]
#
# Defaults come from data/search/pipeline.json (the "engine" section) and results/m4/build.log, the log of the trtexec run.
# The manifest holds two kinds of fact:
#   the recipe  onnx, engine, precision, profile       what scripts/rebuild-engine.sh needs to build the same engine again
#   the build   builder_image, server_image, tensorrt_version, trtexec_build, gpu, compute_capability, driver, hashes,
#               seconds, time                          what scripts/engine-check.sh compares with the world later
# The images are the values of TENSORRT_IMAGE (the builder) and TRITON_IMAGE (the server that will load the engine) in pins.env.
#
# The last line is PASS build-manifest, FAIL build-manifest: <reason> or SKIP build-manifest: <reason>.
# Exit codes: 0 written, 1 the log does not show a finished build, 2 something needed is not there (jq, a file, nvidia-smi).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
PINS="${NV_PINS:-$NV_LAB/pins.env}"
CFG="$NV_LAB/data/search/pipeline.json"

skip() { echo "SKIP build-manifest: $*"; exit 2; }
fail() { echo "FAIL build-manifest: $*"; exit 1; }
sha() { if command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

command -v jq > /dev/null 2>&1 || skip "jq is not installed"
[[ -r "$CFG" ]] || skip "cannot read $CFG"
[[ -r "$PINS" ]] || skip "cannot read the pins file $PINS"
# shellcheck disable=SC1090
source "$PINS"

log="$NV_LAB/results/m4/build.log"
onnx="$(jq -r .engine.onnx "$CFG")"; engine="$(jq -r .engine.plan "$CFG")"; precision="$(jq -r .engine.precision "$CFG")"
out="$NV_LAB/engines/build-manifest.json"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --log) log="$2"; shift 2 ;; --onnx) onnx="$2"; shift 2 ;; --engine) engine="$2"; shift 2 ;;
    --precision) precision="$2"; shift 2 ;; --out) out="$2"; shift 2 ;;
    *) echo "usage: scripts/build-manifest.sh [--log F] [--onnx F] [--engine F] [--precision P] [--out F]" >&2; exit 2 ;;
  esac
done
abs() { case "$1" in /*) echo "$1" ;; *) echo "$NV_LAB/$1" ;; esac; }
[[ -s "$(abs "$log")" ]] || skip "there is no build log at $log; run the trtexec step first"
[[ -s "$(abs "$onnx")" ]] || skip "there is no ONNX file at $onnx"
[[ -s "$(abs "$engine")" ]] || skip "there is no engine file at $engine; the trtexec step did not write one"
[[ -n "${TENSORRT_IMAGE:-}" && -n "${TRITON_IMAGE:-}" ]] || skip "TENSORRT_IMAGE and TRITON_IMAGE must be set in pins.env"
command -v nvidia-smi > /dev/null 2>&1 || skip "nvidia-smi is not installed; the manifest records the GPU"

L="$(abs "$log")"
grep -q '&&&& PASSED TensorRT.trtexec' "$L" || fail "the log does not end in '&&&& PASSED TensorRT.trtexec'; the build did not finish (see $log)"
run_line="$(grep -m1 '&&&& RUNNING TensorRT.trtexec' "$L")"
version="$(sed -n 's/.*TensorRT version: \([0-9][0-9.]*\).*/\1/p' "$L" | head -n 1)"
build="$(printf '%s\n' "$run_line" | sed -n 's/.*\] \[\(b[0-9]*\)\].*/\1/p')"
seconds="$(sed -n 's/.*Engine built in \([0-9.]*\) sec.*/\1/p' "$L" | head -n 1)"
[[ -n "$version" && -n "$build" ]] || fail "the log shows no TensorRT version or build id (expected '[I] TensorRT version: N' and '[bN]')"
args="${run_line#*# }"

# the profile: --minShapes=input_ids:1x8,attention_mask:1x8 becomes {"input_ids":{"min":"1x8",...},...}
shapes() { # shapes <min|opt|max>  one line "name value" for each input of that flag
  printf '%s\n' "$args" | tr ' ' '\n' | sed -n "s/^--${1}Shapes=//p" | tr ',' '\n' | sed 's/:/ /'
}
profile="{}"
for kind in min opt max; do
  while read -r name value; do
    [[ -n "$name" ]] || continue
    profile="$(printf '%s' "$profile" | jq -c --arg n "$name" --arg k "$kind" --arg v "$value" '.[$n][$k] = $v')"
  done < <(shapes "$kind")
done
[[ "$profile" != "{}" ]] || fail "the log's command line has no --minShapes, --optShapes and --maxShapes"

gpu_line="$(nvidia-smi --query-gpu=name,compute_cap,driver_version --format=csv,noheader 2> /dev/null | head -n 1)"
[[ -n "$gpu_line" ]] || skip "nvidia-smi did not answer"
gpu="$(printf '%s' "$gpu_line" | cut -d, -f1 | sed 's/^ *//;s/ *$//')"
cap="$(printf '%s' "$gpu_line" | cut -d, -f2 | sed 's/^ *//;s/ *$//')"
drv="$(printf '%s' "$gpu_line" | cut -d, -f3 | sed 's/^ *//;s/ *$//')"

mkdir -p "$(dirname "$out")"
jq -n --arg onnx "$onnx" --arg engine "$engine" --arg precision "$precision" --argjson profile "$profile" \
  --arg builder "$TENSORRT_IMAGE" --arg server "$TRITON_IMAGE" --arg ver "$version" --arg build "$build" \
  --arg gpu "$gpu" --arg cap "$cap" --arg drv "$drv" --arg osha "$(sha "$(abs "$onnx")")" --arg esha "$(sha "$(abs "$engine")")" \
  --argjson ebytes "$(wc -c < "$(abs "$engine")" | tr -d ' ')" --arg secs "${seconds:-0}" --arg args "$args" \
  --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg pins "$(sha "$PINS")" \
  '{schema: 1, built: true, model: "embedder", onnx: $onnx, engine: $engine, precision: $precision, profile: $profile,
    trtexec_args: $args, builder_image: $builder, server_image: $server, tensorrt_version: $ver, trtexec_build: $build,
    gpu: $gpu, compute_capability: $cap, driver: $drv, onnx_sha256: $osha, engine_sha256: $esha, engine_bytes: $ebytes,
    build_seconds: ($secs | tonumber), built_at: $at, pins_sha: $pins}' > "$out" || fail "could not write $out"
jq -r '"engine   : \(.engine) (\(.engine_bytes) bytes, \(.precision))\nbuilt by : TensorRT \(.tensorrt_version) \(.trtexec_build) in \(.builder_image)\nbuilt for: \(.gpu), compute capability \(.compute_capability)\nprofile  : \(.profile | to_entries | map("\(.key) \(.value.min) to \(.value.max), optimum \(.value.opt)") | join("; "))"' "$out"
echo "PASS build-manifest"
exit 0
