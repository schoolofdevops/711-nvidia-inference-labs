#!/usr/bin/env bash
# Tests for scripts/ownership.sh: it writes decision/ownership.md from the recorded measurements. No Docker, no GPU.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/ownership.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; REAL="$(cd "$HERE/.." && pwd)"; LABS="$(cd "$REAL/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed"; exit 2; }
drill() { # drill <label> <pins_sha> <passed> <cases> <started_at> [failed ids]
  jq -n --arg s "$2" --argjson p "$3" --argjson c "$4" --arg at "$5" --arg f "${6:-}" \
    '{origin: "learner-run", path: "one-gpu", pins_sha: $s, started_at: $at, env: "x", triton_image: "t",
      suite: {cases: $c, passed: $p, failed_ids: ($f | split(",") | map(select(. != "")))}, comparison: {file: "f", verdict: "inconclusive"}}' \
    > "$N/results/m9/drill-$1.json"
}
fresh() {
  T="$(mktemp -d)"; N="$T/nv-lab"; mkdir -p "$N/scripts" "$N/results/m9" "$N/results/m5" "$N/results/m8" "$N/decision"
  cp "$REAL/scripts/ownership.sh" "$N/scripts/" 2> /dev/null
  drill old aaa 21 21 2026-12-28T10:00:00Z; drill new bbb 21 21 2026-12-28T10:20:00Z; drill rollback aaa 21 21 2026-12-28T10:42:00Z
  echo '{"outputs":[{"data":[0.25,0.5,0.75]}]}' > "$N/results/m9/answer-old.json"
  echo '{"outputs":[{"data":[0.25,0.5,0.7505]}]}' > "$N/results/m9/answer-new.json"
  printf -- '---\nold_pins_sha: aaa\nnew_pins_sha: bbb\noutcome: changed\nrollback: ok\n---\n' > "$N/decision/upgrade-drill.md"
  echo '{"verdict": "inconclusive", "verdict_reason": "output lengths differ"}' > "$N/results/m5/comparison.json"
  echo '{"runs": {"planner": {"gpu_hours": 0.483}, "fixed_pool": {"gpu_hours": 0.678}}}' > "$N/results/m8/goodput.json"
}
run() { out="$(cd "$N" && env -i HOME="$HOME" PATH="$PATH" NV_LAB="$N" bash scripts/ownership.sh "$@" 2>&1)"; rc=$?; }
O() { cat "$N/decision/ownership.md"; }
rows() { grep -c '^| ' "$N/decision/ownership.md"; }

fresh; run
eq "1 exit" "$rc" 0
eq "1 header plus six rows" "$(rows)" 7
has "1 title" "$(O)" "^# Cost of ownership"
has "1 version coupling: the engine had to be rebuilt" "$(O)" "^| Version coupling | .*outcome: changed"
has "1 answer drift: the largest difference" "$(O)" "^| Answer drift | .*0.0005"
has "1 rollback: same pins_sha as old" "$(O)" "^| Rollback | .*21 of 21.*same pins_sha as the older side"
has "1 engineering time: minutes from old to rollback" "$(O)" "^| Engineering time | .*42 minutes"
has "1 serving cost cites module 5 and module 8" "$(O)" "^| Serving cost | .*inconclusive.*0.483.*0.678"
has "1 licences: said not measured" "$(O)" "^| Licences and NIM | not measured"
has "1 prints the table" "$out" "^| Version coupling"
eq "1 every cell filled (the module 9 check passes)" "$(env -i PATH="$PATH" NV_LAB="$N" NV_LABS="$LABS" bash "$LABS/m9/checks/ownership.sh" 2>&1 | head -1)" "PASS m9-ownership"
has "1 no literal date in the file" "$(grep -c '2026-' "$N/decision/ownership.md")" "^0$"
rm -rf "$T"

fresh; printf -- '---\noutcome: clean\nrollback: ok\n---\n' > "$N/decision/upgrade-drill.md"; run
has "2 a clean upgrade is recorded as clean" "$(O)" "^| Version coupling | .*outcome: clean"
rm -rf "$T"

fresh; drill rollback zzz 20 21 2026-12-28T10:42:00Z known-predictions; run
eq "3 a failed rollback still writes the file" "$rc" 0
has "3 says the rollback did not match" "$(O)" "^| Rollback | .*20 of 21.*different pins_sha"
rm -rf "$T"

fresh; rm "$N/results/m8/goodput.json" "$N/results/m9/answer-new.json"; run
eq "4 missing inputs still write the file" "$rc" 0
has "4 a missing measurement is named, not guessed" "$(O)" "^| Answer drift | .*not measured: results/m9/answer-new.json is missing"
has "4 serving cost names the missing goodput file" "$(O)" "results/m8/goodput.json is missing"
rm -rf "$T"

fresh; rm "$N"/results/m9/drill-*.json; run
eq "5 no drill result: exit 2" "$rc" 2
has "5 says to run the drill first" "$out" "run the upgrade drill first"
yes_absent="$( [[ -f "$N/decision/ownership.md" ]] && echo present || echo absent )"; eq "5 and writes nothing" "$yes_absent" absent
rm -rf "$T"

fresh; run --out results/m9/own.md; eq "6 --out writes elsewhere" "$( [[ -s "$N/results/m9/own.md" ]] && echo y )" y; rm -rf "$T"
fresh; run --bogus; eq "7 bad argument exit 2" "$rc" 2; rm -rf "$T"

printf '%d tests, %d failed\n' "$tests" "$fails"; exit $((fails > 0))
