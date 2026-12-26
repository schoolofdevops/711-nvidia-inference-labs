#!/usr/bin/env bash
# build-reference.sh: build the image of the plain reference service.
#
#   scripts/build-reference.sh
#
# The image starts from the Triton image of pins.env (so the Python, NumPy and the operating system are the same ones
# the server runs on), adds the CPU-only XGBoost package and copies reference/service.py in. XGBoost's version is
# XGBOOST_SPEC from pins.env when it is set; otherwise it is the version that made data/classifier/xgboost.json, which
# the file known_inputs.json records, so the service reads the model with the library that wrote it. The build needs
# a network connection once, to download the package. It makes the image nv-reference:lab.
#
# The last line is PASS build-reference, FAIL build-reference: <reason> or SKIP build-reference: <reason>.
# Exit codes: 0 built, 1 the build failed, 2 a tool or file is missing.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
cd "$NV_LAB" || exit 2
skip() { echo "SKIP build-reference: $*"; exit 2; }
fail() { echo "FAIL build-reference: $*"; exit 1; }

for tool in docker jq; do command -v "$tool" > /dev/null 2>&1 || skip "$tool is not installed"; done
[[ -r pins.env ]] || skip "no pins.env in $NV_LAB"
# shellcheck disable=SC1091
source pins.env
[[ -n "${TRITON_IMAGE:-}" ]] || skip "pins.env does not name TRITON_IMAGE"
[[ -s reference/Dockerfile && -s reference/service.py ]] || skip "reference/Dockerfile or reference/service.py is missing"
docker info > /dev/null 2>&1 || skip "the Docker daemon does not answer"

spec="${XGBOOST_SPEC:-}"
if [[ -z "$spec" ]]; then
  ver="$(jq -r .xgboost_version data/classifier/known_inputs.json 2> /dev/null)"
  [[ -n "$ver" && "$ver" != null ]] || skip "data/classifier/known_inputs.json does not record xgboost_version"
  spec="xgboost-cpu==$ver"
fi
echo "+ docker build -t nv-reference:lab --build-arg BASE=\"\$TRITON_IMAGE\" --build-arg XGBOOST_SPEC=\"$spec\" reference"
docker build -t nv-reference:lab --build-arg BASE="$TRITON_IMAGE" --build-arg XGBOOST_SPEC="$spec" reference || fail "docker build failed; the lines above say why"
echo "PASS build-reference"
