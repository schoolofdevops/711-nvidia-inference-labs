#!/usr/bin/env bash
# Tests for the module 8 check scripts. No Docker, no GPU: the fixture is built from the real replay output of the probe batch
# (planning/lab-runs/probe/planner-replay/), the real generator and the real report.py.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/m8/checks/checks.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; LABS="$(cd "$HERE/../.." && pwd)"; ROOT="$(cd "$LABS/.." && pwd)"
PROBE="$ROOT/planning/lab-runs/probe/planner-replay"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed"; exit 2; }
[[ -s "$PROBE/replay-sla/prediction.json" ]] || { echo "the probe output is not in this checkout"; exit 2; }
fresh() {
  T="$(mktemp -d)"; L="$T/labs"; N="$L/nv-lab"; mkdir -p "$N/traces/m8" "$N/results/m8/runs" "$N/decision" "$N/dynamo/k8s" "$N/bench"
  cp -R "$LABS/nv-lab/dynamo/planner" "$N/dynamo/planner"; cp "$LABS/nv-lab/pins.env" "$N/"; cp "$LABS/nv-lab/bench"/mix-?.json "$N/bench/"
  cp "$LABS/m8/solution/dynamo/k8s/planner.yaml" "$N/dynamo/k8s/planner.yaml"
  (cd "$N" && NV_LAB="$N" python3 dynamo/planner/gen_trace.py --seed 711 --out traces/m8/request-trace.jsonl > /dev/null)
  cp -R "$PROBE/replay-sla" "$N/results/m8/runs/planner"; cp -R "$PROBE/replay-pool" "$N/results/m8/runs/fixed-pool"
  (cd "$N" && NV_LAB="$N" python3 dynamo/planner/report.py --trace traces/m8/request-trace.jsonl --planner results/m8/runs/planner --pool results/m8/runs/fixed-pool --config dynamo/k8s/planner.yaml --out results/m8 > /dev/null)
  cp "$LABS/m8/edits/diagnoses.md" "$N/results/m8/"
  # the record as module 6 (or restore.sh m8) leaves it, then block d1 of the page run as written: it appends the Module 8 paragraph
  cp "$LABS/m8/start/decision/dynamo.md" "$N/decision/dynamo.md"
  awk '/^```bash block=d1/ {on=1; next} on && /^```/ {exit} on' "$ROOT"/site/docs/m8-*/lab.md > "$T/d1.sh"
  (cd "$N" && bash "$T/d1.sh" > /dev/null)
}
run() { out="$(env -i PATH="$PATH" NV_LABS="$L" NV_LAB="$N" bash "$HERE/$1" 2>&1)"; rc=$?; }
okcase() { run "$1"; eq "$1 exit" "$rc" 0; eq "$1 line" "$out" "PASS m8-${1%.sh}"; }
failcase() { run "$1"; eq "$2 exit" "$rc" 1; has "$2 reason" "$out" "^FAIL m8-${1%.sh}: .*$3"; }
fresh
for c in trace planner-config replay-planner replay-pool timeline goodput budget-respected diagnoses decision-dynamo; do okcase $c.sh; done
rm -rf "$T"
fresh; rm "$N/traces/m8/request-trace.classes.jsonl"; failcase trace.sh "no sidecar" "classes"; rm -rf "$T"
fresh; sed -i.bak 's/^  target: sla/  target: load/' "$N/dynamo/k8s/planner.yaml"; failcase planner-config.sh "load mode" "not sla"; rm -rf "$T"
fresh; sed -i.bak 's/max_num_gpus: 4/max_num_gpus: 2/' "$N/dynamo/k8s/planner.yaml"; failcase planner-config.sh "no headroom" "never add a worker"; rm -rf "$T"
fresh; sed -i.bak '/^  # Floor for decode/d' "$N/dynamo/k8s/planner.yaml"; failcase planner-config.sh "missing reason" "no reason comment"; rm -rf "$T"
fresh; rm -rf "$N/results/m8/runs/fixed-pool"; failcase replay-pool.sh "no pool" "no replay"; rm -rf "$T"
fresh; jq 'del(.runs.fixed_pool.by_mix.B)' "$N/results/m8/goodput.json" > "$T/g" && mv "$T/g" "$N/results/m8/goodput.json"; failcase goodput.sh "missing mix" "fixed_pool.by_mix.B"; rm -rf "$T"
fresh; jq '.origin="learner-run"' "$N/results/m8/goodput.json" > "$T/g" && mv "$T/g" "$N/results/m8/goodput.json"; failcase goodput.sh "wrong origin" "origin"; rm -rf "$T"
fresh; printf 't_s,prefill_workers,decode_workers,reason\n0.0,3,3,initial\n' > "$N/results/m8/planner-timeline.csv"; failcase budget-respected.sh "over budget" "more than 4"; rm -rf "$T"
fresh; sed -i.bak '/max_num_gpus/d' "$N/results/m8/diagnoses.md"; failcase diagnoses.sh "run 2 unnamed" "run 2"; rm -rf "$T"
fresh; sed -i.bak '/^Rejection criterion/d' "$N/decision/dynamo.md"; failcase decision-dynamo.sh "no criterion" "Rejection criterion"; rm -rf "$T"
fresh; eq "d1 keeps the Module 6 paragraph" "$(grep -c '^## Module 6' "$N/decision/dynamo.md")" 1; eq "d1 keeps the front matter" "$(head -1 "$N/decision/dynamo.md")" "---"
eq "d1 writes a dated line, no literal date in the page" "$(grep -c "^Date: $(date +%F)" "$N/decision/dynamo.md")" 1; rm -rf "$T"
fresh; (cd "$N" && sed -i.bak '/^## Module 8/,$d' decision/dynamo.md && bash "$T/d1.sh" > /dev/null); eq "a rerun after hm0's cleanup leaves one Module 8 paragraph" "$(grep -c '^## Module 8' "$N/decision/dynamo.md")" 1; rm -rf "$T"
fresh; sed -i.bak 's/^Date: .*/Date: today/' "$N/decision/dynamo.md"; failcase decision-dynamo.sh "undated" "Date: YYYY-MM-DD"; rm -rf "$T"
fresh; run live-compare.sh; eq "live skip exit" "$rc" 2; has "live skip" "$out" "^SKIP m8-live-compare"; rm -rf "$T"
printf '%d tests, %d failed\n' "$tests" "$fails"; exit $((fails > 0))
