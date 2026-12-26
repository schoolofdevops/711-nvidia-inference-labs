#!/usr/bin/env bash
# Tests for data/embedder/embed.py against a stand-in for Triton's infer address (tests/support/mock_triton.py)
# and a tiny word-level tokenizer. They need uv and fetch small wheels (numpy, tokenizers).
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/embed.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v uv > /dev/null || { echo "skipped: uv is not installed"; exit 0; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }
UVDIR="$(dirname "$(command -v uv)")"
UVPATH="/usr/bin:/bin:$UVDIR"

T="$(mktemp -d)"; N="$T/nv-lab"; mkdir -p "$N/data/embedder" "$N/results/m2"
cp "$REAL/data/embedder/embed.py" "$N/data/embedder/"
echo "TRITON_IMAGE=example.test/triton@sha256:aaa" > "$N/pins.env"
if ! env -i HOME="$HOME" PATH="$UVPATH" uv run --no-project --with onnx --with numpy --with 'tokenizers<1' python "$HERE/support/make_toy_files.py" "$T/toy" > /dev/null 2>&1; then
  echo "skipped: uv could not fetch the small wheels"; exit 0
fi
cp "$T/toy/tokenizer.json" "$N/data/embedder/tokenizer.json"
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
start_mock() { env -i HOME="$HOME" PATH="$UVPATH" ${1:-} uv run --no-project --with numpy python "$HERE/support/mock_triton.py" "$port" > /dev/null 2>&1 & MOCK=$!; sleep 4; }
stop_mock() { kill "$MOCK" 2> /dev/null; wait "$MOCK" 2> /dev/null; }
embed() { out="$(cd "$N" && env -i HOME="$HOME" PATH="$UVPATH" uv run --no-project --with 'tokenizers<1' --with numpy python data/embedder/embed.py --url "http://127.0.0.1:$port" "$@" 2>&1)"; rc=$?; }

# 1. a working server: width, norms, the batch agrees with single requests, and the result file has the envelope
start_mock; embed
eq "1 exit" "$rc" 0
has "1 width" "$out" "embedding width: 8"
has "1 norms" "$out" "norms: smallest 1.0000, largest 1.0000"
has "1 six sentences" "$out" "sentences: 6"
R="$N/results/m2/embedding.json"
eq "1 file width" "$(jq .width "$R")" 8; eq "1 sample size" "$(jq .sample_size "$R")" 6; eq "1 errors" "$(jq .errors "$R")" 0
eq "1 origin" "$(jq -r .origin "$R")" "learner-run"; eq "1 path" "$(jq -r .path "$R")" "cpu"
eq "1 seed present and null" "$(jq '.seed == null and has("seed")' "$R")" true
eq "1 vectors" "$(jq '.vectors | length' "$R")" 6
eq "1 batch agrees" "$(jq '.batch_max_abs_diff < 1e-5' "$R")" true
eq "1 pins_sha" "$(jq -r .pins_sha "$R" | grep -c '^[0-9a-f]\{64\}$')" 1
eq "1 norms near 1" "$(jq '[.norms[] | (. - 1) | fabs] | max < 1e-4' "$R")" true

# 2. sentences from the command line, another output file, another path label
embed "parcel delayed" "refund policy" --out "$N/results/m2/two.json" --path one-gpu
eq "2 exit" "$rc" 0; eq "2 two sentences" "$(jq .sample_size "$N/results/m2/two.json")" 2
eq "2 path label" "$(jq -r .path "$N/results/m2/two.json")" "one-gpu"
eq "2 token counts" "$(jq -c .token_lengths "$N/results/m2/two.json")" "[2,2]"
stop_mock

# 3. a server that refuses: exit 1 and the server's words
start_mock "MOCK_MODE=error"; embed; eq "3 exit" "$rc" 1; has "3 shows the error" "$out" "unexpected shape for input"; stop_mock

# 4. nothing listening: exit 2; no tokenizer: exit 2
embed; eq "4 no server exit" "$rc" 2; has "4 says SKIP" "$out" "^SKIP embed: "
mv "$N/data/embedder/tokenizer.json" "$T/t.json"; embed; eq "4 no tokenizer exit" "$rc" 2; has "4 tells what to run" "$out" "prepare-embedder.sh"

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
