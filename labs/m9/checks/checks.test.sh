#!/usr/bin/env bash
# Tests for the module 9 check scripts, on fixtures. No server, no GPU.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/m9/checks/checks.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
# run <check> <expected exit> <expected word>
run() { local out rc; out="$(NV_LAB="$T/nv-lab" bash "$HERE/$1.sh" 2>&1)"; rc=$?
  if [[ $rc -eq $2 && "$out" == "$3"* ]]; then ok; else bad "$1: want $2/$3 got $rc/$out"; fi; }
L="$T/nv-lab"; mkdir -p "$L/results/m5" "$L/results/m8" "$L/results/m9" "$L/decision"
env_json() { printf '{"origin":"learner-run","path":"one-gpu","pins_sha":"%s","suite":{"cases":10,"passed":%s},"comparison":{"verdict":"inconclusive"}}' "$1" "$2"; }
rec() { printf -- '---\nproduct: %s\ndecision: %s\nmeasurements:\n  - results/m5/comparison.json\n  - results/m8/goodput.csv\n---\n## Module 5\ntext\n' "$1" "$2" > "$L/decision/$1.md"; }

run upgrade-rerun 1 "FAIL m9-upgrade-rerun"          # nothing there yet
run rollback 1 "FAIL m9-rollback"
run decision-triton 1 "FAIL m9-decision-triton"
env_json aaa 10 > "$L/results/m9/drill-old.json"; env_json bbb 10 > "$L/results/m9/drill-new.json"; env_json aaa 10 > "$L/results/m9/drill-rollback.json"
printf -- '---\nold_pins_sha: aaa\nnew_pins_sha: bbb\noutcome: clean\nrollback: ok\n---\nclean\n' > "$L/decision/upgrade-drill.md"
run upgrade-rerun 0 "PASS m9-upgrade-rerun"          # a clean upgrade passes
run rollback 0 "PASS m9-rollback"
env_json aaa 10 > "$L/results/m9/drill-new.json"; run upgrade-rerun 1 "FAIL m9-upgrade-rerun: both"
env_json bbb 10 > "$L/results/m9/drill-new.json"
env_json aaa 7 > "$L/results/m9/drill-rollback.json"; run rollback 1 "FAIL m9-rollback: the rollback run has failing"
rec triton pending; run decision-triton 1 "FAIL m9-decision-triton: decision/triton.md has decision [pending]"
for p in triton tensorrt-llm; do rec $p stay; run decision-$p 0 "PASS m9-decision-$p"; done
rec tensorrt-llm bogus; run decision-tensorrt-llm 1 "FAIL"
rec dynamo adopt-in-part; run decision-dynamo 1 "FAIL m9-decision-dynamo: decision/dynamo.md has no appended"
printf '## Module 6\nx\n## Module 9\ny\n' >> "$L/decision/dynamo.md"; run decision-dynamo 0 "PASS m9-decision-dynamo"
run measurements-exist 1 "FAIL m9-measurements-exist: decision/triton.md lists"
printf '{"origin":"learner-run","path":"one-gpu","verdict":"slower"}' > "$L/results/m5/comparison.json"; touch "$L/results/m8/goodput.csv"
run measurements-exist 1 "FAIL m9-measurements-exist: results/m8/goodput.csv carries no origin"
printf '{"origin":"instructor-trace","path":"replay"}' > "$L/results/m8/goodput.csv.meta.json"; rec tensorrt-llm stay; rec triton stay
run measurements-exist 0 "PASS m9-measurements-exist"
printf '| a | b |\n|---|---|\n| x | y |\n' > "$L/decision/ownership.md"; run ownership 1 "FAIL m9-ownership"
printf '| row | cost |\n|---|---|\n| a | 1 |\n| b | 2 |\n| c | 3 |\n| d | 4 |\n| e | 5 |\n' > "$L/decision/ownership.md"; run ownership 0 "PASS m9-ownership"
run clean-rerun 1 "FAIL m9-clean-rerun"
printf '{"measurement":"m5","original":"results/m5/comparison.json","rerun":"%s/c.json","verdict_original":"slower","verdict_rerun":"slower","checkout":"/elsewhere"}' "$T" > "$L/results/m9/clean-rerun.json"; touch "$T/c.json"
run clean-rerun 0 "PASS m9-clean-rerun"
sed -i.bak 's/"verdict_rerun":"slower"/"verdict_rerun":"faster"/' "$L/results/m9/clean-rerun.json" && rm -f "$L/results/m9/clean-rerun.json.bak"; run clean-rerun 0 "PASS m9-clean-rerun"
sed -i.bak 's/"verdict_rerun":"faster"/"verdict_rerun":"maybe"/' "$L/results/m9/clean-rerun.json" && rm -f "$L/results/m9/clean-rerun.json.bak"; run clean-rerun 1 "FAIL m9-clean-rerun"
out="$(NV_LAB="$L" NGC_API_KEY= bash "$HERE/nim-notes.sh" 2>&1)"; rc=$?; if [[ $rc -eq 2 && "$out" == "SKIP m9-nim-notes"* ]]; then ok; else bad "nim without key: $rc/$out"; fi
printf 'a\nb\nc\n' > "$L/results/m9/nim-notes.md"; run nim-notes 0 "PASS m9-nim-notes"
run version-compatible 1 "FAIL m9-version-compatible"
for f in checks.json optional.checks.json; do jq -e '.checks | all(.id and .run and .assert.contains and .hint)' "$HERE/../$f" > /dev/null && ok || bad "$f malformed"; done
printf '%s tests, %s failed\n' "$tests" "$fails"; [[ $fails -eq 0 ]]
