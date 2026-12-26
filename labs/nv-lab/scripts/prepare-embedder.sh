#!/usr/bin/env bash
# prepare-embedder.sh: build the encoder file that Triton serves as embedder_onnx.
#
#   scripts/prepare-embedder.sh
#
# 1. downloads onnx/model.onnx and tokenizer.json of EMBEDDER_MODEL at EMBEDDER_REVISION (both in pins.env) into
#    .cache/embedder/<revision>/ (about 90 MB; a second run finds them there and downloads nothing)
# 2. prepares the graph with data/embedder/prepare_onnx.py: the stock file returns one vector for every token and
#    wants a third input, token_type_ids; the prepared file takes input_ids and attention_mask, adds the pooling
#    that turns the token vectors into one normalised vector for each sentence, and feeds zeros for token_type_ids
#    inside the graph
# 3. writes models/embedder_onnx/1/model.onnx, data/embedder/tokenizer.json and data/embedder/prepare.meta.json
#
# The Python packages come from uv. pins.env may name them (ONNX_SPEC, ONNXRUNTIME_SPEC, NUMPY_SPEC); a spec it does
# not name is the package's name, unpinned.
#
# The last line is PASS prepare-embedder, FAIL prepare-embedder: <reason> or SKIP prepare-embedder: <reason>.
# Exit codes: 0 done, 1 a download or the preparation failed, 2 something needed is not there (uv, pins.env).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
PINS="${NV_PINS:-$NV_LAB/pins.env}"
HF_BASE="${NV_HF_BASE:-https://huggingface.co}"

skip() { echo "SKIP prepare-embedder: $*"; exit 2; }
fail() { echo "FAIL prepare-embedder: $*"; exit 1; }

[[ -r "$PINS" ]] || skip "cannot read the pins file $PINS"
# shellcheck disable=SC1090
source "$PINS"
for v in EMBEDDER_MODEL EMBEDDER_REVISION; do
  [[ -n "${!v:-}" ]] || skip "$v is not set in pins.env"
done
command -v uv > /dev/null 2>&1 || skip "uv is not installed (see the Setup page)"
command -v curl > /dev/null 2>&1 || skip "curl is not installed"

cache="$NV_LAB/.cache/embedder/$EMBEDDER_REVISION"
mkdir -p "$cache"
fetch() { # fetch <path in the model repository> <file in the cache>
  local dest="$cache/$2"
  if [[ -s "$dest" ]]; then echo "$2: already downloaded"; return 0; fi
  echo "downloading $1 from $EMBEDDER_MODEL at $EMBEDDER_REVISION"
  rm -f "$dest.part"
  if curl -fL --retry 3 -sS -o "$dest.part" "$HF_BASE/$EMBEDDER_MODEL/resolve/$EMBEDDER_REVISION/$1"; then
    mv "$dest.part" "$dest"
  else
    rm -f "$dest.part"; fail "could not download $1 (check the network, then run this script again)"
  fi
}
fetch onnx/model.onnx model.onnx
fetch tokenizer.json tokenizer.json

dest="$NV_LAB/models/embedder_onnx/1/model.onnx"
mkdir -p "$(dirname "$dest")"
rm -f "$dest"
uv run --no-project \
  --with "${ONNX_SPEC:-onnx}" --with "${ONNXRUNTIME_SPEC:-onnxruntime}" --with "${NUMPY_SPEC:-numpy}" \
  python "$NV_LAB/data/embedder/prepare_onnx.py" --mode embedder \
  --src "$cache/model.onnx" --out "$dest" --meta "$NV_LAB/data/embedder/prepare.meta.json" \
  || { rm -f "$dest"; fail "the preparation failed (the message above says where)"; }

cp "$cache/tokenizer.json" "$NV_LAB/data/embedder/tokenizer.json"
echo "model     : models/embedder_onnx/1/model.onnx"
echo "tokenizer : data/embedder/tokenizer.json"
echo "PASS prepare-embedder"
exit 0
