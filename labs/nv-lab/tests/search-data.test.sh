#!/usr/bin/env bash
# Tests for the search data of module 4: the corpus generator, searchlib.py, build_index.py and reference.py. They use tiny
# stand-in model files (tests/support/make_toy_search.py), so nothing large is downloaded; they need uv and fetch small wheels.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/search-data.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
command -v uv > /dev/null || { echo "skipped: uv is not installed"; exit 0; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }
UVDIR="$(dirname "$(command -v uv)")"
UVPATH="/usr/bin:/bin:/opt/homebrew/bin:$UVDIR"
uvrun() { env -i HOME="$HOME" PATH="$UVPATH" TERM=dumb LANG=C.UTF-8 uv run --no-project "$@"; }

T="$(mktemp -d)"; S="$T/search"; mkdir -p "$S"
cp "$REAL/data/search/"{searchlib.py,build_index.py,reference.py,make_corpus.py,corpus.jsonl,queries.json,pipeline.json} "$S/"

# 1. the corpus generator is deterministic and matches the shipped file
env -i HOME="$HOME" PATH="$UVPATH" python3 "$S/make_corpus.py" --out "$T/c1.jsonl" > /dev/null
env -i HOME="$HOME" PATH="$UVPATH" python3 "$S/make_corpus.py" --out "$T/c2.jsonl" > /dev/null
eq "1 two runs are identical" "$(cmp -s "$T/c1.jsonl" "$T/c2.jsonl" && echo same)" same
eq "1 the shipped corpus is what the generator writes" "$(cmp -s "$T/c1.jsonl" "$S/corpus.jsonl" && echo same)" same
eq "1 120 passages" "$(wc -l < "$S/corpus.jsonl" | tr -d ' ')" 120
eq "1 12 topics of 10" "$(jq -r .topic "$S/corpus.jsonl" | sort | uniq -c | awk '{print $1}' | sort -u | tr '\n' ' ')" "10 "
eq "1 every query names a topic of the corpus" "$(jq -r '.queries[].topic' "$S/queries.json" | sort -u | while read -r t; do jq -r --arg t "$t" 'select(.topic==$t)|.topic' "$S/corpus.jsonl" | head -n 1; done | wc -l | tr -d ' ')" 10
eq "1 ten queries" "$(jq '.queries | length' "$S/queries.json")" 10
eq "1 K is 8, P 64, D 384" "$(jq -c '[.k, .p, .d]' "$S/pipeline.json")" "[8,64,384]"
eq "1 the profile minimum is the tokenizer's minimum" "$(jq '.engine.profile.input_ids.min == "1x\(.tokenizer.min_len)"' "$S/pipeline.json")" true
eq "1 the profile maximum is the tokenizer's maximum" "$(jq '.engine.profile.input_ids.max | endswith("x128")' "$S/pipeline.json")" true

# 2. toy model files, then searchlib
if ! uvrun --with onnx --with numpy --with 'tokenizers<1' python "$HERE/support/make_toy_search.py" "$T/toy" "$S/corpus.jsonl" > /dev/null 2>&1; then
  echo "skipped the rest: uv could not fetch the small wheels"; printf '%d tests, %d failed\n' "$tests" "$fails"; [[ $fails -eq 0 ]]; exit $?
fi
out="$(cd "$T" && uvrun --with numpy --with 'tokenizers<1' python "$HERE/support/test_searchlib.py" "$S" "$T/toy/embedder/tokenizer.json" 2>&1)"; rc=$?
eq "2 searchlib unit tests exit" "$rc" 0
last="$(printf '%s\n' "$out" | tail -n 1)"
eq "2 searchlib unit tests none failed" "${last#* tests, }" "0 failed"
printf '%s\n' "$out" | grep '^not ok' | while read -r l; do echo "$l"; done

# 3. prepare the toy encoder and reranker as the lab does, then build the index and the reference
P="$T/prep"; mkdir -p "$P"
uvrun --with onnx --with onnxruntime --with numpy python "$REAL/data/embedder/prepare_onnx.py" --mode embedder --src "$T/toy/embedder/onnx/model.onnx" --out "$P/embedder.onnx" --meta "$P/e.json" > /dev/null 2>&1
uvrun --with onnx --with onnxruntime --with numpy python "$REAL/data/embedder/prepare_onnx.py" --mode reranker --src "$T/toy/reranker/onnx/model.onnx" --out "$P/reranker.onnx" --meta "$P/r.json" > /dev/null 2>&1
eq "3 prepared files exist" "$([[ -s "$P/embedder.onnx" && -s "$P/reranker.onnx" ]] && echo yes)" yes
cp "$T/toy/embedder/tokenizer.json" "$S/embedder-tokenizer.json"; cp "$T/toy/reranker/tokenizer.json" "$S/reranker-tokenizer.json"
run_py() { (cd "$T" && uvrun --with onnxruntime --with numpy --with 'tokenizers<1' python "$@" 2>&1); }
out="$(run_py "$S/build_index.py" --onnx "$P/embedder.onnx" --tokenizer "$S/embedder-tokenizer.json" --corpus "$S/corpus.jsonl" --out "$S/index.npy")"; rc=$?
eq "3 build_index exit" "$rc" 0
eq "3 build_index says what it built" "$(printf '%s\n' "$out" | grep -c 'index: 120 passages, width 8')" 1
eq "3 index meta" "$(jq -c '[.passages, .width]' "$S/index.meta.json")" "[120,8]"
cp "$S/index.npy" "$T/index1.npy"
run_py "$S/build_index.py" --onnx "$P/embedder.onnx" --tokenizer "$S/embedder-tokenizer.json" --corpus "$S/corpus.jsonl" --out "$S/index.npy" > /dev/null
eq "3 the index is deterministic" "$(cmp -s "$T/index1.npy" "$S/index.npy" && echo same)" same
out="$(run_py "$S/reference.py" --embedder "$P/embedder.onnx" --reranker "$P/reranker.onnx" --out "$S/reference.json")"; rc=$?
eq "3 reference exit" "$rc" 0
R="$S/reference.json"
eq "3 reference has ten queries" "$(jq '.queries | length' "$R")" 10
eq "3 each has K candidates" "$(jq '[.queries[] | (.candidates | length)] | unique' -c "$R")" "[8]"
eq "3 ranked is a permutation of the candidates" "$(jq '[.queries[] | ((.candidates | sort) == (.ranked | sort))] | all' "$R")" true
eq "3 scores are K numbers" "$(jq '[.queries[] | (.scores | length)] | unique' -c "$R")" "[8]"
eq "3 ranked is in score order" "$(jq '[.queries[] | . as $q | [range(0; 7) as $i | ($q.ranked[$i]) as $a | ($q.ranked[$i+1]) as $b | ($q.scores[($q.candidates | index($a))] >= $q.scores[($q.candidates | index($b))])] | all] | all' "$R")" true
cp "$R" "$T/ref1.json"
run_py "$S/reference.py" --embedder "$P/embedder.onnx" --reranker "$P/reranker.onnx" --out "$S/reference.json" > /dev/null
eq "3 the reference is deterministic" "$(cmp -s "$T/ref1.json" "$R" && echo same)" same
eq "3 candidates are corpus ids" "$(jq '[.queries[].candidates[] | (. >= 0 and . < 120)] | all' "$R")" true

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
