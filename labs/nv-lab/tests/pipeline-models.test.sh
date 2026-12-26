#!/usr/bin/env bash
# Tests for the two Python models of module 4 (labs/m4/start/models/query_tokenizer and index_lookup) with a stand-in for
# Triton's Python helper module and tiny stand-in model files. They need uv and fetch small wheels.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/pipeline-models.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/.." && pwd)"
MODELS="$(cd "$REAL/../m4/start/models" && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
command -v uv > /dev/null || { echo "skipped: uv is not installed"; exit 0; }
UVDIR="$(dirname "$(command -v uv)")"; UVPATH="/usr/bin:/bin:/opt/homebrew/bin:$UVDIR"
uvrun() { env -i HOME="$HOME" PATH="$UVPATH" TERM=dumb LANG=C.UTF-8 uv run --no-project "$@"; }

T="$(mktemp -d)"; S="$T/search"; mkdir -p "$S" "$T/models"
cp "$REAL/data/search/"{searchlib.py,build_index.py,corpus.jsonl,queries.json,pipeline.json} "$S/"
cp -R "$MODELS/query_tokenizer" "$MODELS/index_lookup" "$T/models/"
# the models read /data/search; the test points them at a copy
sed -i.bak "s#/data/search#$S#" "$T/models/query_tokenizer/config.pbtxt" "$T/models/index_lookup/config.pbtxt"; rm -f "$T/models"/*/config.pbtxt.bak
if ! uvrun --with onnx --with numpy --with 'tokenizers<1' python "$HERE/support/make_toy_search.py" "$T/toy" "$S/corpus.jsonl" > /dev/null 2>&1; then
  echo "skipped: uv could not fetch the small wheels"; exit 0
fi
cp "$T/toy/embedder/tokenizer.json" "$S/embedder-tokenizer.json"; cp "$T/toy/reranker/tokenizer.json" "$S/reranker-tokenizer.json"
uvrun --with onnx --with onnxruntime --with numpy python "$REAL/data/embedder/prepare_onnx.py" --mode embedder --src "$T/toy/embedder/onnx/model.onnx" --out "$T/emb.onnx" --meta "$T/e.json" > /dev/null 2>&1
(cd "$T" && uvrun --with onnxruntime --with numpy --with 'tokenizers<1' python "$S/build_index.py" --onnx "$T/emb.onnx" --tokenizer "$S/embedder-tokenizer.json" --corpus "$S/corpus.jsonl" --out "$S/index.npy" > /dev/null 2>&1)
eq "the index was built" "$([[ -s "$S/index.npy" ]] && echo yes)" yes
out="$(cd "$T" && uvrun --with numpy --with 'tokenizers<1' python "$HERE/support/test_pipeline_models.py" "$T/models" "$S" 2>&1)"; rc=$?
printf '%s\n' "$out" | grep '^not ok\|Traceback\|Error' | head -20
printf '%s\n' "$out" | tail -n 1
eq "model tests exit" "$rc" 0
last="$(printf '%s\n' "$out" | tail -n 1)"
eq "model tests none failed" "${last#* tests, }" "0 failed"
eq "the shipped start folder was not touched by the delay test" "$([[ -e "$MODELS/query_tokenizer/1/slow_ms" ]] && echo left || echo clean)" clean

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
