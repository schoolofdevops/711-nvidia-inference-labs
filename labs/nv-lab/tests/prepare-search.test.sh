#!/usr/bin/env bash
# Tests for scripts/prepare-search.sh. curl is a stub that serves stand-in files (no large download); uv is a stub for the flow
# tests and real for the last, end-to-end test, which uses tiny stand-in model files (tests/support/make_toy_search.py).
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/prepare-search.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/.." && pwd)"
PREP="$REAL/scripts/prepare-search.sh"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
exists() { if [[ -s "$2" ]]; then ok; else bad "$1: missing or empty $2"; fi; }
absent() { if [[ -e "$2" ]]; then bad "$1: should not exist: $2"; else ok; fi; }

# fresh: an nv-lab folder with pins, the encoder already prepared, the real data/search scripts, a curl stub serving $T/hf and a uv stub
fresh() {
  T="$(mktemp -d)"; N="$T/nv-lab"; mkdir -p "$N/scripts" "$N/data/embedder" "$N/data/search" "$N/models/embedder_onnx/1" "$T/bin" "$T/hf/example/reranker/onnx"
  cp "$REAL/data/embedder/prepare_onnx.py" "$N/data/embedder/"
  cp "$REAL/data/search/"{build_index.py,reference.py,searchlib.py,corpus.jsonl,queries.json,pipeline.json} "$N/data/search/"
  printf "EMBEDDER_MODEL=example/encoder\nEMBEDDER_REVISION=abc123\nRERANKER_MODEL=example/reranker\nRERANKER_REVISION=def456\nTOKENIZERS_SPEC='tokenizers<1'\n" > "$N/pins.env"
  echo "prepared encoder bytes" > "$N/models/embedder_onnx/1/model.onnx"; echo '{"toy":"encoder tokenizer"}' > "$N/data/embedder/tokenizer.json"
  echo "stock reranker bytes" > "$T/hf/example/reranker/onnx/model.onnx"; echo '{"toy":"reranker tokenizer"}' > "$T/hf/example/reranker/tokenizer.json"
  cat > "$T/bin/curl" <<EOS
#!/usr/bin/env bash
url=""; dest=""
while [[ \$# -gt 0 ]]; do case "\$1" in -o) dest="\$2"; shift 2 ;; http*) url="\$1"; shift ;; *) shift ;; esac; done
echo "\$url" >> "$T/curl.log"
[[ -f "$T/curl.fail" ]] && { echo "curl: (22) The requested URL returned error: 404" >&2; exit 22; }
rel="\${url#http://hf.test/}"; model="\${rel%%/resolve/*}"; path="\${rel#*/resolve/*/}"
cp "$T/hf/\$model/\$path" "\$dest"
EOS
  cat > "$T/bin/uv" <<EOS
#!/usr/bin/env bash
echo "\$*" >> "$T/uv.log"
dest=""; meta=""; script=""
while [[ \$# -gt 0 ]]; do case "\$1" in --out) dest="\$2"; shift 2 ;; --meta) meta="\$2"; shift 2 ;; *.py) script="\$1"; shift ;; *) shift ;; esac; done
[[ -f "$T/uv.fail.\$(basename "\$script" .py)" ]] && { echo "the \$(basename "\$script") step failed" >&2; exit 1; }
mkdir -p "\$(dirname "\$dest")"; echo "stand-in output of \$script" > "\$dest"; [[ -n "\$meta" ]] && echo '{}' > "\$meta"
exit 0
EOS
  chmod +x "$T/bin/curl" "$T/bin/uv"
}
run() { out="$(cd "$N" && env -i HOME="$HOME" PATH="$T/bin:/usr/bin:/bin" NV_LAB="$N" NV_HF_BASE=http://hf.test bash "$PREP" "$@" 2>&1)"; rc=$?; }

# 1. the flow
fresh; run
eq "1 exit" "$rc" 0; has "1 verdict" "$out" "^PASS prepare-search$"
exists "1 reranker" "$N/models/reranker/1/model.onnx"; exists "1 encoder tokenizer copy" "$N/data/search/embedder-tokenizer.json"
exists "1 reranker tokenizer copy" "$N/data/search/reranker-tokenizer.json"; exists "1 index" "$N/data/search/index.npy"; exists "1 reference" "$N/data/search/reference.json"
eq "1 the reranker's tokenizer is the downloaded one" "$(cat "$N/data/search/reranker-tokenizer.json")" '{"toy":"reranker tokenizer"}'
eq "1 the encoder's tokenizer is the prepared one" "$(cat "$N/data/search/embedder-tokenizer.json")" '{"toy":"encoder tokenizer"}'
has "1 pinned revision in the model url" "$(cat "$T/curl.log")" "example/reranker/resolve/def456/onnx/model.onnx"
has "1 pinned revision in the tokenizer url" "$(cat "$T/curl.log")" "example/reranker/resolve/def456/tokenizer.json"
eq "1 two downloads" "$(wc -l < "$T/curl.log" | tr -d ' ')" 2
has "1 uv prepares the reranker" "$(cat "$T/uv.log")" "prepare_onnx.py --mode reranker"
has "1 uv builds the index" "$(cat "$T/uv.log")" "build_index.py"
has "1 uv computes the reference" "$(cat "$T/uv.log")" "reference.py"
has "1 the tokenizer package comes from pins.env" "$(cat "$T/uv.log")" "--with tokenizers<1"
absent "1 no stray part file" "$N/.cache/reranker/def456/model.onnx.part"

# 2. the second run downloads nothing and still rebuilds the index
: > "$T/curl.log"; run
eq "2 exit" "$rc" 0; eq "2 no download" "$(wc -c < "$T/curl.log" | tr -d ' ')" 0; has "2 says cached" "$out" "already downloaded"

# 3. a missing encoder is prepared first; a failing preparation stops the script
fresh; rm "$N/models/embedder_onnx/1/model.onnx"
cat > "$T/prep-embedder.sh" <<EOS
#!/usr/bin/env bash
echo ran > "$T/embedder.ran"; echo "prepared encoder bytes" > "$N/models/embedder_onnx/1/model.onnx"; exit 0
EOS
out="$(cd "$N" && env -i HOME="$HOME" PATH="$T/bin:/usr/bin:/bin" NV_LAB="$N" NV_HF_BASE=http://hf.test NV_PREPARE_EMBEDDER="$T/prep-embedder.sh" bash "$PREP" 2>&1)"; rc=$?
eq "3 exit" "$rc" 0; exists "3 the encoder script ran" "$T/embedder.ran"; has "3 says what it does" "$out" "encoder is not prepared yet"
fresh; rm "$N/models/embedder_onnx/1/model.onnx"; printf '#!/usr/bin/env bash\nexit 1\n' > "$T/prep-embedder.sh"
out="$(cd "$N" && env -i HOME="$HOME" PATH="$T/bin:/usr/bin:/bin" NV_LAB="$N" NV_HF_BASE=http://hf.test NV_PREPARE_EMBEDDER="$T/prep-embedder.sh" bash "$PREP" 2>&1)"; rc=$?
eq "3 failing encoder exit" "$rc" 1; has "3 failing encoder verdict" "$out" "^FAIL prepare-search: scripts/prepare-embedder.sh"

# 4. failures are a 1 and leave no half-made file behind
fresh; touch "$T/curl.fail"; run
eq "4 download exit" "$rc" 1; has "4 download verdict" "$out" "^FAIL prepare-search: could not download"; absent "4 no reranker" "$N/models/reranker/1/model.onnx"
fresh; touch "$T/uv.fail.prepare_onnx"; run
eq "4 prepare exit" "$rc" 1; has "4 prepare verdict" "$out" "^FAIL prepare-search: the reranker's preparation"; absent "4 no reranker file" "$N/models/reranker/1/model.onnx"
fresh; touch "$T/uv.fail.build_index"; run
eq "4 index exit" "$rc" 1; has "4 index verdict" "$out" "^FAIL prepare-search: the index was not built"; absent "4 no index" "$N/data/search/index.npy"
fresh; touch "$T/uv.fail.reference"; run
eq "4 reference exit" "$rc" 1; has "4 reference verdict" "$out" "^FAIL prepare-search: the reference results"

# 5. missing pieces are a 2
fresh; rm "$T/bin/uv"; run; eq "5 no uv exit" "$rc" 2; has "5 no uv says SKIP" "$out" "^SKIP prepare-search: uv"
fresh; sed -i.bak '/RERANKER_REVISION/d' "$N/pins.env"; run; eq "5 no pin exit" "$rc" 2; has "5 no pin says which" "$out" "^SKIP prepare-search: RERANKER_REVISION"
fresh; rm "$N/pins.env"; run; eq "5 no pins file exit" "$rc" 2

# 6. end to end with real uv and tiny stand-in model files
command -v uv > /dev/null || { echo "skipped the end-to-end test: uv is not installed"; printf '%d tests, %d failed\n' "$tests" "$fails"; [[ $fails -eq 0 ]]; exit $?; }
UVDIR="$(dirname "$(command -v uv)")"; UVPATH="/usr/bin:/bin:/opt/homebrew/bin:$UVDIR"
fresh
if env -i HOME="$HOME" PATH="$UVPATH" uv run --no-project --with onnx --with numpy --with 'tokenizers<1' python "$HERE/support/make_toy_search.py" "$T/toy" "$N/data/search/corpus.jsonl" > /dev/null 2>&1; then
  mkdir -p "$T/hf/example/reranker/onnx"; cp "$T/toy/reranker/onnx/model.onnx" "$T/hf/example/reranker/onnx/model.onnx"; cp "$T/toy/reranker/tokenizer.json" "$T/hf/example/reranker/tokenizer.json"
  env -i HOME="$HOME" PATH="$UVPATH" uv run --no-project --with onnx --with onnxruntime --with numpy python "$REAL/data/embedder/prepare_onnx.py" --mode embedder --src "$T/toy/embedder/onnx/model.onnx" --out "$N/models/embedder_onnx/1/model.onnx" --meta "$T/e.json" > /dev/null 2>&1
  cp "$T/toy/embedder/tokenizer.json" "$N/data/embedder/tokenizer.json"; rm "$T/bin/uv"
  out="$(cd "$N" && env -i HOME="$HOME" PATH="$T/bin:$UVPATH" NV_LAB="$N" NV_HF_BASE=http://hf.test bash "$PREP" 2>&1)"; rc=$?
  eq "6 exit" "$rc" 0; has "6 verdict" "$out" "^PASS prepare-search$"
  eq "6 index rows" "$(env -i HOME="$HOME" PATH="$UVPATH" uv run --no-project --with numpy python -c "import numpy as n; print(n.load('$N/data/search/index.npy').shape)" 2>/dev/null)" "(120, 8)"
  eq "6 reference queries" "$(jq '.queries | length' "$N/data/search/reference.json")" 10
else
  echo "skipped the end-to-end test: uv could not fetch the small wheels"
fi

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
