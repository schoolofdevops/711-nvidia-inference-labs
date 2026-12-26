#!/usr/bin/env bash
# Tests for scripts/prepare-embedder.sh. curl is a stub that serves two tiny stand-in files (no large download);
# uv is real for the end-to-end test (it fetches small wheels) and a stub for the flow tests.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/prepare-embedder.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PREP="$HERE/../scripts/prepare-embedder.sh"
REAL="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
exists() { if [[ -s "$2" ]]; then ok; else bad "$1: missing or empty $2"; fi; }
absent() { if [[ -e "$2" ]]; then bad "$1: should not exist: $2"; else ok; fi; }

# fresh: a nv-lab folder with a pins file, the real data/embedder scripts, a curl stub serving $T/hf, and a uv stub
fresh() {
  T="$(mktemp -d)"; N="$T/nv-lab"; mkdir -p "$N/scripts" "$N/data/embedder" "$T/bin" "$T/hf/onnx"
  cp "$REAL/data/embedder/prepare_onnx.py" "$N/data/embedder/"
  printf "EMBEDDER_MODEL=example/encoder\nEMBEDDER_REVISION=abc123\nTOKENIZERS_SPEC='tokenizers<1'\n" > "$N/pins.env"
  echo "stock onnx bytes" > "$T/hf/onnx/model.onnx"; echo '{"toy":"tokenizer"}' > "$T/hf/tokenizer.json"
  cat > "$T/bin/curl" <<EOS
#!/usr/bin/env bash
url=""; dest=""
while [[ \$# -gt 0 ]]; do case "\$1" in -o) dest="\$2"; shift 2 ;; http*) url="\$1"; shift ;; *) shift ;; esac; done
echo "\$url" >> "$T/curl.log"
[[ -f "$T/curl.fail" ]] && { echo "curl: (22) The requested URL returned error: 404" >&2; exit 22; }
cp "$T/hf/\${url#*/resolve/abc123/}" "\$dest"
EOS
  cat > "$T/bin/uv" <<EOS
#!/usr/bin/env bash
echo "\$*" >> "$T/uv.log"
dest=""; meta=""
while [[ \$# -gt 0 ]]; do case "\$1" in --out) dest="\$2"; shift 2 ;; --meta) meta="\$2"; shift 2 ;; *) shift ;; esac; done
[[ -f "$T/uv.fail" ]] && { echo "the edited graph does not run" >&2; exit 1; }
mkdir -p "\$(dirname "\$dest")"; echo "prepared onnx bytes" > "\$dest"; echo '{"dim": 384}' > "\$meta"
echo "embedding width   : 384"
EOS
  chmod +x "$T/bin/curl" "$T/bin/uv"
}
run() { out="$(cd "$N" && env -i HOME="$HOME" PATH="$T/bin:/usr/bin:/bin" NV_LAB="$N" bash "$PREP" "$@" 2>&1)"; rc=$?; }

# 1. the flow: downloads two files at the pinned revision, prepares, writes the model and the tokenizer
fresh; run
eq "1 exit" "$rc" 0; has "1 verdict" "$out" "^PASS prepare-embedder$"
exists "1 model" "$N/models/embedder_onnx/1/model.onnx"; exists "1 tokenizer" "$N/data/embedder/tokenizer.json"
exists "1 meta" "$N/data/embedder/prepare.meta.json"
has "1 pinned revision in the model url" "$(cat "$T/curl.log")" "example/encoder/resolve/abc123/onnx/model.onnx"
has "1 pinned revision in the tokenizer url" "$(cat "$T/curl.log")" "example/encoder/resolve/abc123/tokenizer.json"
eq "1 two downloads" "$(wc -l < "$T/curl.log" | tr -d ' ')" 2
has "1 uv gets the script" "$(cat "$T/uv.log")" "prepare_onnx.py"
has "1 uv gets the mode" "$(cat "$T/uv.log")" "--mode embedder"

# 2. the second run uses the cache: no download
: > "$T/curl.log"; run
eq "2 exit" "$rc" 0; eq "2 no download" "$(wc -c < "$T/curl.log" | tr -d ' ')" 0
has "2 says cached" "$out" "already downloaded"

# 3. a failed download is a 1 and leaves no half file behind
fresh; touch "$T/curl.fail"; run
eq "3 exit" "$rc" 1; has "3 verdict" "$out" "^FAIL prepare-embedder: "; absent "3 no model" "$N/models/embedder_onnx/1/model.onnx"
absent "3 no part file" "$N/.cache/embedder/abc123/model.onnx.part"

# 4. a failed preparation is a 1 and leaves no model behind
fresh; touch "$T/uv.fail"; run
eq "4 exit" "$rc" 1; has "4 verdict" "$out" "^FAIL prepare-embedder: "; absent "4 no model" "$N/models/embedder_onnx/1/model.onnx"

# 5. missing pieces are a 2
fresh; rm "$T/bin/uv"; run; eq "5 no uv exit" "$rc" 2; has "5 no uv says SKIP" "$out" "^SKIP prepare-embedder: uv"
fresh; rm "$N/pins.env"; run; eq "5 no pins exit" "$rc" 2
fresh; printf 'EMBEDDER_MODEL=x/y\n' > "$N/pins.env"; run; eq "5 no revision exit" "$rc" 2; has "5 names the variable" "$out" "EMBEDDER_REVISION"

# 6. version specs come from pins.env when it has them
fresh; printf "ONNX_SPEC='onnx==9.9'\nONNXRUNTIME_SPEC='onnxruntime==8.8'\nNUMPY_SPEC='numpy==7.7'\n" >> "$N/pins.env"; run
has "6 onnx spec" "$(cat "$T/uv.log")" "onnx==9.9"; has "6 onnxruntime spec" "$(cat "$T/uv.log")" "onnxruntime==8.8"; has "6 numpy spec" "$(cat "$T/uv.log")" "numpy==7.7"

# 7. end to end on a tiny stand-in encoder with the real uv: the prepared graph answers and is normalised
if command -v uv > /dev/null 2>&1; then
  fresh; rm "$T/bin/uv"; ln -s "$(command -v uv)" "$T/bin/uv"
  toy="$(mktemp -d)"
  if env -i HOME="$HOME" PATH="/usr/bin:/bin:$(dirname "$(command -v uv)")" uv run --no-project --with onnx --with numpy --with 'tokenizers<1' python "$HERE/support/make_toy_files.py" "$toy" > /dev/null 2>&1; then
    cp "$toy/onnx/model.onnx" "$T/hf/onnx/model.onnx"; cp "$toy/tokenizer.json" "$T/hf/tokenizer.json"
    run
    eq "7 exit" "$rc" 0; has "7 verdict" "$out" "^PASS prepare-embedder$"
    has "7 shows the stock inputs" "$out" "stock file inputs : .*token_type_ids"
    has "7 shows the prepared inputs" "$out" "prepared inputs   : input_ids .*attention_mask"
    has "7 shows the output" "$out" "prepared outputs  : embedding"
    has "7 says width 8" "$out" "embedding width   : 8"
    eq "7 pooling added" "$(jq .pooling_added "$N/data/embedder/prepare.meta.json")" true
    eq "7 matches numpy pooling" "$(jq '.max_abs_diff_vs_numpy_pooling < 1e-5' "$N/data/embedder/prepare.meta.json")" true
  else
    echo "skipped: end-to-end test (uv could not fetch the small wheels)"
  fi
else
  echo "skipped: end-to-end test (uv is not installed)"
fi

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
