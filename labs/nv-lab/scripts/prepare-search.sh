#!/usr/bin/env bash
# prepare-search.sh: everything the search pipeline needs besides the engine and the configurations.
#
#   scripts/prepare-search.sh
#
# 1. makes sure the encoder is prepared (runs scripts/prepare-embedder.sh when models/embedder_onnx/1/model.onnx is missing)
# 2. downloads the reranker's onnx/model.onnx and tokenizer.json of RERANKER_MODEL at RERANKER_REVISION (pins.env) into
#    .cache/reranker/<revision>/ (about 90 MB; a second run downloads nothing)
# 3. prepares the reranker's graph with data/embedder/prepare_onnx.py --mode reranker: inputs pair_input_ids and
#    pair_attention_mask, output score; written to models/reranker/1/model.onnx
# 4. puts the two tokenizer files into data/search/, where the server's lookup and tokenizer models read them
# 5. builds the index of data/search/corpus.jsonl with the encoder (data/search/build_index.py, ONNX Runtime on the CPU)
# 6. computes the reference top results of the ten fixed queries (data/search/reference.py)
#
# The Python packages come from uv. pins.env may name them (ONNX_SPEC, ONNXRUNTIME_SPEC, NUMPY_SPEC); a spec it does not
# name is the package's name, unpinned. TOKENIZERS_SPEC must be set.
#
# The last line is PASS prepare-search, FAIL prepare-search: <reason> or SKIP prepare-search: <reason>.
# Exit codes: 0 done, 1 a download or a step failed, 2 something needed is not there (uv, pins.env).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
PINS="${NV_PINS:-$NV_LAB/pins.env}"
HF_BASE="${NV_HF_BASE:-https://huggingface.co}"

skip() { echo "SKIP prepare-search: $*"; exit 2; }
fail() { echo "FAIL prepare-search: $*"; exit 1; }

[[ -r "$PINS" ]] || skip "cannot read the pins file $PINS"
# shellcheck disable=SC1090
source "$PINS"
for v in RERANKER_MODEL RERANKER_REVISION TOKENIZERS_SPEC; do
  [[ -n "${!v:-}" ]] || skip "$v is not set in pins.env"
done
command -v uv > /dev/null 2>&1 || skip "uv is not installed (see the Setup page)"
command -v curl > /dev/null 2>&1 || skip "curl is not installed"

# ---- 1. the encoder ------------------------------------------------------------------------------------------------
if [[ ! -s "$NV_LAB/models/embedder_onnx/1/model.onnx" || ! -s "$NV_LAB/data/embedder/tokenizer.json" ]]; then
  echo "the encoder is not prepared yet; running scripts/prepare-embedder.sh"
  bash "${NV_PREPARE_EMBEDDER:-$HERE/prepare-embedder.sh}" || fail "scripts/prepare-embedder.sh did not finish (see above)"
fi

# ---- 2. the reranker's files ---------------------------------------------------------------------------------------
cache="$NV_LAB/.cache/reranker/$RERANKER_REVISION"
mkdir -p "$cache"
fetch() { # fetch <path in the model repository> <file in the cache>
  local dest="$cache/$2"
  if [[ -s "$dest" ]]; then echo "$2: already downloaded"; return 0; fi
  echo "downloading $1 from $RERANKER_MODEL at $RERANKER_REVISION"
  rm -f "$dest.part"
  if curl -fL --retry 3 -sS -o "$dest.part" "$HF_BASE/$RERANKER_MODEL/resolve/$RERANKER_REVISION/$1"; then
    mv "$dest.part" "$dest"
  else
    rm -f "$dest.part"; fail "could not download $1 (check the network, then run this script again)"
  fi
}
fetch onnx/model.onnx model.onnx
fetch tokenizer.json tokenizer.json

# ---- 3. the reranker's graph ---------------------------------------------------------------------------------------
dest="$NV_LAB/models/reranker/1/model.onnx"
mkdir -p "$(dirname "$dest")" "$NV_LAB/data/search"
rm -f "$dest"
uv run --no-project \
  --with "${ONNX_SPEC:-onnx}" --with "${ONNXRUNTIME_SPEC:-onnxruntime}" --with "${NUMPY_SPEC:-numpy}" \
  python "$NV_LAB/data/embedder/prepare_onnx.py" --mode reranker \
  --src "$cache/model.onnx" --out "$dest" --meta "$NV_LAB/data/search/reranker.prepare.meta.json" \
  || { rm -f "$dest"; fail "the reranker's preparation failed (the message above says where)"; }

# ---- 4. the tokenizers ---------------------------------------------------------------------------------------------
cp "$NV_LAB/data/embedder/tokenizer.json" "$NV_LAB/data/search/embedder-tokenizer.json" || fail "could not copy the encoder's tokenizer"
cp "$cache/tokenizer.json" "$NV_LAB/data/search/reranker-tokenizer.json" || fail "could not copy the reranker's tokenizer"

# ---- 5 and 6. the index and the reference --------------------------------------------------------------------------
py() { uv run --no-project --with "${ONNXRUNTIME_SPEC:-onnxruntime}" --with "${NUMPY_SPEC:-numpy}" --with "$TOKENIZERS_SPEC" python "$@"; }
rm -f "$NV_LAB/data/search/index.npy" "$NV_LAB/data/search/reference.json"
py "$NV_LAB/data/search/build_index.py" --onnx "$NV_LAB/models/embedder_onnx/1/model.onnx" \
  --tokenizer "$NV_LAB/data/search/embedder-tokenizer.json" --corpus "$NV_LAB/data/search/corpus.jsonl" \
  --out "$NV_LAB/data/search/index.npy" || fail "the index was not built (the message above says where)"
py "$NV_LAB/data/search/reference.py" --embedder "$NV_LAB/models/embedder_onnx/1/model.onnx" \
  --reranker "$dest" --out "$NV_LAB/data/search/reference.json" || fail "the reference results were not computed (the message above says where)"

echo "reranker  : models/reranker/1/model.onnx"
echo "data      : data/search/index.npy, data/search/reference.json, two tokenizer files"
echo "PASS prepare-search"
exit 0
