#!/usr/bin/env bash
# Tests for data/scripted/search_pipeline_scripted: the model calls the four models in the ensemble's order and skips the
# reranker when the lookup finds nothing. Triton's Python helper module and the four models are stand-ins.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/scripted-pipeline.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
command -v uv > /dev/null || { echo "skipped: uv is not installed"; exit 0; }
UVDIR="$(dirname "$(command -v uv)")"; UVPATH="/usr/bin:/bin:/opt/homebrew/bin:$UVDIR"
D="$REAL/data/scripted/search_pipeline_scripted"
out="$(env -i HOME="$HOME" PATH="$UVPATH" TERM=dumb LANG=C.UTF-8 uv run --no-project --with numpy python "$HERE/support/test_scripted_pipeline.py" "$D" "$REAL/../m4/solution/models/search_pipeline/config.pbtxt" 2>&1)"; rc=$?
printf '%s\n' "$out" | grep '^not ok\|Traceback\|Error'
printf '%s\n' "$out" | tail -n 1
eq "exit" "$rc" 0
# the config's tensors equal the ensemble's
a="$(tr -d ' \n' < "$D/config.pbtxt" | grep -o 'name:"passage_ids"[^}]*}\|name:"scores"[^}]*}\|name:"query"[^}]*}' | tr '\n' ' ')"
b="$(tr -d ' \n' < "$REAL/../m4/solution/models/search_pipeline/config.pbtxt" | grep -o 'name:"passage_ids"[^}]*}\|name:"scores"[^}]*}\|name:"query"[^}]*}' | tr '\n' ' ')"
eq "same inputs and outputs as the ensemble" "$a" "$b"
printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
