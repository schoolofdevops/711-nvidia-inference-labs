#!/usr/bin/env bash
# engine-check.sh: does the engine on disk still match the world it was built for?
#
#   scripts/engine-check.sh [--builder-image I] [--server-image I] [--manifest F]
#
# Reads engines/build-manifest.json (written by scripts/build-manifest.sh) and compares each fact with what is true now:
#   onnx          the SHA-256 of the model file the engine was built from
#   builder       the TensorRT image that built it, against TENSORRT_IMAGE in pins.env (or --builder-image)
#   server        the Triton image that will load it, against TRITON_IMAGE in pins.env (or --server-image)
#   gpu           the GPU's name, against nvidia-smi (not compared when there is no nvidia-smi)
#   profile       the shape profile and the precision, against the "engine" section of data/search/pipeline.json
#   engine file   its size and hash, against the manifest
# One line for each: "ok <what>" or "differs <what>: ...". Then the verdict: "engine OK", or "REBUILD: n reason(s)".
#
# Exit codes: 0 engine OK, 1 REBUILD (at least one fact differs), 2 cannot tell (no manifest, a recipe-only manifest, no jq).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
PINS="${NV_PINS:-$NV_LAB/pins.env}"
CFG="$NV_LAB/data/search/pipeline.json"
M="$NV_LAB/engines/build-manifest.json"
builder=""; server=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --builder-image) builder="$2"; shift 2 ;; --server-image) server="$2"; shift 2 ;; --manifest) M="$2"; shift 2 ;;
    *) echo "usage: scripts/engine-check.sh [--builder-image I] [--server-image I] [--manifest F]" >&2; exit 2 ;;
  esac
done
cannot() { echo "engine-check: cannot tell: $*"; exit 2; }
sha() { if command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
abs() { case "$1" in /*) echo "$1" ;; *) echo "$NV_LAB/$1" ;; esac; }

command -v jq > /dev/null 2>&1 || cannot "jq is not installed"
[[ -r "$M" ]] || cannot "there is no manifest at ${M#"$NV_LAB"/}; build the engine and run scripts/build-manifest.sh (or scripts/rebuild-engine.sh)"
jq -e '.built == true' "$M" > /dev/null 2>&1 || cannot "the manifest holds only the recipe (no engine has been built from it); run scripts/rebuild-engine.sh"
[[ -r "$PINS" ]] || cannot "cannot read the pins file $PINS"
# shellcheck disable=SC1090
source "$PINS"
[[ -n "$builder" ]] || builder="${TENSORRT_IMAGE:-}"
[[ -n "$server" ]] || server="${TRITON_IMAGE:-}"
[[ -n "$builder" ]] || cannot "no builder image: TENSORRT_IMAGE is not set (source pins.env) and --builder-image was not given"
[[ -n "$server" ]] || cannot "no server image: TRITON_IMAGE is not set (source pins.env) and --server-image was not given"

n=0
ok() { echo "ok $1"; }
differs() { echo "differs $1"; n=$((n + 1)); }
get() { jq -r "$1" "$M"; }

onnx="$(abs "$(get .onnx)")"
if [[ ! -s "$onnx" ]]; then differs "onnx: the model file $(get .onnx) is gone"
elif [[ "$(sha "$onnx")" == "$(get .onnx_sha256)" ]]; then ok "onnx: the model file is the one the engine was built from"
else differs "onnx: the model file has changed since the build"; fi

if [[ "$builder" == "$(get .builder_image)" ]]; then ok "builder: $(get '"TensorRT \(.tensorrt_version) \(.trtexec_build)"')"
else differs "builder: built by $(get .builder_image), the builder now is $builder"; fi

if [[ "$server" == "$(get .server_image)" ]]; then ok "server: the Triton image is the one the engine was built to load in"
else differs "server: built to load in $(get .server_image), the server now is $server"; fi

if command -v nvidia-smi > /dev/null 2>&1 && now="$(nvidia-smi --query-gpu=name --format=csv,noheader 2> /dev/null | head -n 1 | sed 's/^ *//;s/ *$//')" && [[ -n "$now" ]]; then
  if [[ "$now" == "$(get .gpu)" ]]; then ok "gpu: $now"; else differs "gpu: built for $(get .gpu), this GPU is $now"; fi
else
  echo "skipped gpu: nvidia-smi does not answer, so the GPU was not compared"
fi

if [[ -r "$CFG" ]]; then
  want_p="$(jq -S -c .engine.profile "$CFG")"; have_p="$(jq -S -c .profile "$M")"
  if [[ "$want_p" == "$have_p" ]]; then ok "profile: the shape profile is the one data/search/pipeline.json asks for"
  else differs "profile: the engine has $have_p, the pipeline asks for $want_p"; fi
  if [[ "$(jq -r .engine.precision "$CFG")" == "$(get .precision)" ]]; then ok "precision: $(get .precision)"
  else differs "precision: the engine is $(get .precision), the pipeline asks for $(jq -r .engine.precision "$CFG")"; fi
else
  echo "skipped profile: data/search/pipeline.json is not there"
fi

plan="$(abs "$(get .engine)")"
if [[ ! -s "$plan" ]]; then differs "engine file: $(get .engine) is missing or empty"
elif [[ "$(wc -c < "$plan" | tr -d ' ')" != "$(get .engine_bytes)" || "$(sha "$plan")" != "$(get .engine_sha256)" ]]; then differs "engine file: $(get .engine) is not the file the manifest describes"
else ok "engine file: $(get .engine), $(get .engine_bytes) bytes"; fi

if [[ $n -eq 0 ]]; then echo "engine OK"; exit 0; fi
echo "REBUILD: $n reason(s)"
exit 1
