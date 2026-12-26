#!/usr/bin/env bash
# rebuild-engine.sh: build the engine again from the recipe in engines/build-manifest.json.
#
#   scripts/rebuild-engine.sh
#
# Engines are never stored or shared: the solution of module 4 holds a manifest with the recipe, and this script turns it
# into an engine on your GPU. It runs the same trtexec command the lab page shows, in TENSORRT_IMAGE from pins.env, writes
# results/m4/build.log, rewrites the manifest with the facts of this build (scripts/build-manifest.sh) and copies the engine
# to models/embedder_trt/1/model.plan.
#
# The last line is PASS rebuild-engine, FAIL rebuild-engine: <reason> or SKIP rebuild-engine: <reason>.
# Exit codes: 0 built, 1 trtexec or the manifest step failed, 2 something needed is not there (docker, jq, a recipe).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
PINS="${NV_PINS:-$NV_LAB/pins.env}"
M="$NV_LAB/engines/build-manifest.json"
TRTEXEC="${NV_TRTEXEC:-/opt/tensorrt/bin/trtexec}"

skip() { echo "SKIP rebuild-engine: $*"; exit 2; }
fail() { echo "FAIL rebuild-engine: $*"; exit 1; }

command -v jq > /dev/null 2>&1 || skip "jq is not installed"
command -v docker > /dev/null 2>&1 || skip "docker is not installed"
[[ -r "$M" ]] || skip "there is no engines/build-manifest.json with a recipe; run scripts/restore.sh m4 --solution"
[[ -r "$PINS" ]] || skip "cannot read the pins file $PINS"
# shellcheck disable=SC1090
source "$PINS"
[[ -n "${TENSORRT_IMAGE:-}" ]] || skip "TENSORRT_IMAGE is not set in pins.env"
for f in onnx engine precision profile; do
  jq -e "has(\"$f\") and .$f != null" "$M" > /dev/null 2>&1 || skip "the manifest has no recipe field \"$f\""
done
onnx="$(jq -r .onnx "$M")"; engine="$(jq -r .engine "$M")"
[[ -s "$NV_LAB/$onnx" ]] || skip "$onnx is missing; run scripts/prepare-embedder.sh"

flag() { # flag <min|opt|max>  -> --minShapes=input_ids:1x8,attention_mask:1x8
  printf -- '--%sShapes=%s' "$1" "$(jq -r --arg k "$1" '.profile | to_entries | map("\(.key):\(.value[$k])") | join(",")' "$M")"
}
mkdir -p "$NV_LAB/results/m4" "$NV_LAB/engines" "$NV_LAB/models/embedder_trt/1"
echo "building $engine from $onnx in $TENSORRT_IMAGE"
docker run --rm --gpus all -v "$NV_LAB:/w" -w /w "$TENSORRT_IMAGE" "$TRTEXEC" \
  "--onnx=/w/$onnx" "--saveEngine=/w/$engine" "$(flag min)" "$(flag opt)" "$(flag max)" --skipInference \
  > "$NV_LAB/results/m4/build.log" 2>&1
rc=$?
[[ $rc -eq 0 ]] || fail "trtexec exited with $rc; the end of results/m4/build.log is: $(tail -n 3 "$NV_LAB/results/m4/build.log" | tr '\n' ' ')"

bash "$HERE/build-manifest.sh" --onnx "$onnx" --engine "$engine" --precision "$(jq -r .precision "$M")" > /dev/null \
  || fail "the engine was built but the manifest was not written (run scripts/build-manifest.sh to see why)"
cp "$NV_LAB/$engine" "$NV_LAB/models/embedder_trt/1/model.plan" || fail "could not copy the engine into models/embedder_trt/1"
echo "engine    : $engine, copied to models/embedder_trt/1/model.plan"
echo "PASS rebuild-engine"
exit 0
