#!/usr/bin/env bash
# Tests for suite/run.sh and suite/behave.py against tests/support/mock_llm.py (no engine, no GPU, no network).
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/suite.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }
command -v python3 > /dev/null || { echo "python3 is needed to run these tests"; exit 2; }

T="$(mktemp -d)"; N="$T/nv-lab"; mkdir -p "$N/results/m5"; cp -R "$REAL/suite" "$N/suite"
echo "VLLM_IMAGE=example.test/vllm@sha256:aaa" > "$N/pins.env"
PIDS=""
cleanup() { for p in $PIDS; do kill "$p" 2> /dev/null; done; rm -rf "$T"; }
trap cleanup EXIT

# serve <mode...>   starts the stand-in server, sets URL
serve() {
  rm -f "$T/port"
  python3 "$HERE/support/mock_llm.py" "$T/port" "$@" &
  PIDS="$PIDS $!"
  local i; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [[ -s "$T/port" ]] && break; sleep 0.25; done
  URL="http://127.0.0.1:$(cat "$T/port")/v1"
}
# run <args>   output in $out, exit code in $rc, result file in $F
F="$N/results/m5/suite.json"
run() { rm -f "$F"; out="$(cd "$N" && env -i PATH="/usr/bin:/bin:$(dirname "$(command -v jq)")" HOME="$T" NV_LAB="$N" NV_PYTHON=python3 ${EXTRA:-} bash "$N/suite/run.sh" --out "$F" "$@" 2>&1)"; rc=$?; }
case_pass() { jq -r --arg id "$1" '.cases[] | select(.id == $id) | .pass' "$F"; }

IDS="models-lists-assistant capital-of-france arithmetic translation one-word-format length-limit stop-sequence repeatable no-thinking-block stream-usage"

# 1. a healthy server: every case passes, the file is complete, exit 0
serve
run --endpoint "$URL" --model assistant --track small --label vllm
eq "1 exit" "$rc" 0
has "1 summary line" "$out" "^suite: vllm passed 10 of 10 cases"
eq "1 ids" "$(jq -r '[.cases[].id] | join(" ")' "$F")" "$IDS"
eq "1 passed" "$(jq .passed "$F")" 10; eq "1 total" "$(jq .total "$F")" 10
for key in origin path track gpu pins_sha seed started_at sample_size errors engine model endpoint cases; do eq "1 key $key" "$(jq "has(\"$key\")" "$F")" true; done
eq "1 origin" "$(jq -r .origin "$F")" learner-run; eq "1 path" "$(jq -r .path "$F")" one-gpu
eq "1 track" "$(jq -r .track "$F")" small; eq "1 gpu" "$(jq -r .gpu "$F")" none
eq "1 engine" "$(jq -r .engine "$F")" vllm; eq "1 sample size" "$(jq .sample_size "$F")" 10; eq "1 errors" "$(jq .errors "$F")" 0
eq "1 pins sha" "$(jq -r .pins_sha "$F" | grep -c '^[0-9a-f]\{64\}$')" 1
eq "1 every case has a boolean pass" "$(jq '[.cases[] | (.pass | type)] | unique' -c "$F")" '["boolean"]'
eq "1 the answers are kept" "$(jq -r '.cases[] | select(.id == "capital-of-france") | .answer' "$F")" "Paris"
has "1 per case lines" "$out" "^PASS capital-of-france"

# 2. origin, path and track come from the caller
run --endpoint "$URL" --track real --label trtllm --path one-gpu; EXTRA="NV_ORIGIN=instructor-trace" run --endpoint "$URL" --track real --label trtllm
eq "2 origin from the environment" "$(jq -r .origin "$F")" instructor-trace; eq "2 track" "$(jq -r .track "$F")" real
run --endpoint "$URL"
eq "2 default engine label is unknown for an unknown port" "$(jq -r .engine "$F")" unknown

# 3. a server that answers wrongly: the failing case says so, exit 0 by default, 1 with --strict
kill $PIDS 2> /dev/null; serve bad-arithmetic
run --endpoint "$URL" --label vllm
eq "3 exit is 0 by default" "$rc" 0; eq "3 arithmetic fails" "$(case_pass arithmetic)" false; eq "3 capital passes" "$(case_pass capital-of-france)" true
has "3 summary" "$out" "passed 9 of 10 cases"; has "3 FAIL line" "$out" "^FAIL arithmetic"
eq "3 the wrong answer is kept" "$(jq -r '.cases[] | select(.id == "arithmetic") | .answer' "$F")" "92"
run --endpoint "$URL" --label vllm --strict; eq "3 strict exit" "$rc" 1

# 4. each other behaviour a swap can change is caught by its own case
for spec in "no-stop:stop-sequence" "no-length:length-limit" "think:no-thinking-block" "flaky:repeatable" "no-usage:stream-usage" "wrong-name:models-lists-assistant"; do
  mode="${spec%%:*}"; id="${spec##*:}"
  kill $PIDS 2> /dev/null; serve "$mode"
  run --endpoint "$URL" --label trtllm
  eq "4 $mode makes $id fail" "$(case_pass "$id")" false
  eq "4 $mode leaves the capital case alone" "$(case_pass capital-of-france)" true
done

# 5. no server: exit 2, no result file
kill $PIDS 2> /dev/null; PIDS=""
run --endpoint "http://127.0.0.1:9/v1" --label vllm
eq "5 unreachable exit" "$rc" 2; has "5 message" "$out" "cannot reach"; [[ ! -e "$F" ]] && ok || bad "5 no file should be written"

# 6. bad arguments
run; eq "6 no arguments" "$rc" 2; has "6 usage" "$out" "usage:"
run --endpoint "$URL" --track huge; eq "6 bad track" "$rc" 2
run --endpoint "$URL" --nonsense; eq "6 bad flag" "$rc" 2

echo "suite.test.sh: $tests tests, $fails failed"
[[ $fails -eq 0 ]]
