#!/usr/bin/env bash
# Tests for scripts/fault.sh and for the module 2 fault it registers. No Docker, no Triton: faults are files.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/fault.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
FAULT="$HERE/../scripts/fault.sh"
REAL_LABS="$(cd "$HERE/../.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
hasnt() { if grep -q -- "$3" <<<"$2"; then bad "$1: unexpected [$3] in: $2"; else ok; fi; }
exists() { if [[ -e "$2" ]]; then ok; else bad "$1: missing $2"; fi; }
absent() { if [[ -e "$2" ]]; then bad "$1: should not exist: $2"; else ok; fi; }

# mkfault <module> <name> <listed> <pick> <apply-exit>: register a fault whose apply makes a marker file
mkfault() {
  local d="$L/$1/faults/$2"; mkdir -p "$d"
  printf 'describe=the fault %s\nlisted=%s\npick=%s\n' "$2" "$3" "$4" > "$d/fault.conf"
  printf '#!/usr/bin/env bash\n[[ %s -eq 0 ]] && echo "$FAULT_DIR" > "$NV_LAB/applied-%s"\nexit %s\n' "$5" "$2" "$5" > "$d/apply.sh"
  printf '#!/usr/bin/env bash\nrm -f "$NV_LAB/applied-%s"\n' "$2" > "$d/revert.sh"
}
fresh() {
  T="$(mktemp -d)"; L="$T/labs"; N="$L/nv-lab"; mkdir -p "$N"
  mkfault m2 visible-one yes no 0
  mkfault m2 hidden-one no yes 0
  mkfault m3 hidden-two no yes 0
  mkfault m3 not-ready yes no 2
  mkfault m3 broken yes no 1
}
run() { out="$(env -i PATH="/usr/bin:/bin" NV_LAB="$N" NV_LABS="$L" bash "$FAULT" "$@" 2>&1)"; rc=$?; }

# 1. usage
fresh; run; eq "1 no args exit" "$rc" 2; has "1 usage" "$out" "usage:"
run nothing-here on; eq "1 unknown fault exit" "$rc" 2; has "1 says unknown" "$out" "unknown fault"
run visible-one maybe; eq "1 bad state exit" "$rc" 2
run visible-one; eq "1 missing state exit" "$rc" 2

# 2. on and off, idempotent, state in nv-lab/.faults
fresh; run visible-one on
eq "2 on exit" "$rc" 0; has "2 on says" "$out" "visible-one is on"
exists "2 apply ran" "$N/applied-visible-one"; exists "2 marker" "$N/.faults/visible-one.on"
run visible-one on; eq "2 second on exit" "$rc" 0; has "2 second on says" "$out" "already on"
run visible-one off; eq "2 off exit" "$rc" 0; has "2 off says" "$out" "visible-one is off"
absent "2 revert ran" "$N/applied-visible-one"; absent "2 marker removed" "$N/.faults/visible-one.on"
run visible-one off; eq "2 second off exit" "$rc" 0; has "2 second off says" "$out" "already off"

# 3. a fault that cannot be applied yet exits 2 and is not left marked on; one that breaks exits 1
fresh; run not-ready on; eq "3 not-ready exit" "$rc" 2; absent "3 no marker" "$N/.faults/not-ready.on"
run broken on; eq "3 broken exit" "$rc" 1; absent "3 no marker for broken" "$N/.faults/broken.on"

# 4. list shows listed faults only; status shows on or off and the hidden state without a name
fresh; run list
eq "4 list exit" "$rc" 0
has "4 list visible" "$out" "^visible-one"; has "4 list module" "$out" "m2"
hasnt "4 list hides hidden-one" "$out" "hidden-one"; hasnt "4 list hides hidden-two" "$out" "hidden-two"
run visible-one on; run status
eq "4 status exit" "$rc" 0; has "4 status on" "$out" "^visible-one: on"; has "4 status hidden off" "$out" "^hidden: off"
hasnt "4 status shows no hidden names" "$out" "hidden-one"

# 5. hidden: chosen by seed, no name printed, same seed same fault, module filter, off
fresh; run hidden --seed 0 --module m2
eq "5 hidden exit" "$rc" 0; hasnt "5 no name printed" "$out" "hidden-one"; has "5 says hidden" "$out" "hidden fault is on"
exists "5 the m2 fault was applied" "$N/applied-hidden-one"; absent "5 the m3 fault was not" "$N/applied-hidden-two"
run status; has "5 status hidden on" "$out" "^hidden: on"; hasnt "5 status no name" "$out" "hidden-one"
run hidden --seed 1 --module m2; eq "5 second hidden exit" "$rc" 2; has "5 refuses a second" "$out" "already on"
run hidden off; eq "5 hidden off exit" "$rc" 0; absent "5 fault reverted" "$N/applied-hidden-one"
run status; has "5 status hidden off again" "$out" "^hidden: off"
fresh; run hidden --seed 0; first=""; [[ -e "$N/applied-hidden-one" ]] && first=one || first=two
run hidden off; run hidden --seed 2
second=""; [[ -e "$N/applied-hidden-one" ]] && second=one || second=two
eq "5 seeds 0 and 2 pick the same of two faults" "$second" "$first"
run hidden off; run hidden --seed 1
third=""; [[ -e "$N/applied-hidden-one" ]] && third=one || third=two
if [[ "$third" != "$first" ]]; then ok; else bad "5 seeds 0 and 1 should pick different faults of two"; fi
run hidden off
run hidden --seed x; eq "5 bad seed exit" "$rc" 2
run hidden; eq "5 missing seed exit" "$rc" 2
run hidden --seed 1 --module m9; eq "5 no fault in module exit" "$rc" 2

# 6. a module adds a fault by adding a folder; nothing in scripts/ changes
fresh; mkfault m4 fresh-fault yes no 0; run list; has "6 new fault listed" "$out" "^fresh-fault"
run fresh-fault on; eq "6 new fault on" "$rc" 0; exists "6 new fault applied" "$N/applied-fresh-fault"

# 7. the real fault of module 2: classifier-wrong-labels swaps the classifier file and puts the learner's file back
real() { # a temp nv-lab with the real labs folder and a classifier file
  T="$(mktemp -d)"; L="$REAL_LABS"; N="$T/nv-lab"; mkdir -p "$N/models/delay_classifier/1"
  echo '{"learner": "good file"}' > "$N/models/delay_classifier/1/xgboost.json"
}
real; run list
hasnt "7 the real fault is not listed" "$out" "classifier-wrong-labels"
run classifier-wrong-labels on
eq "7 on exit" "$rc" 0
if cmp -s "$N/models/delay_classifier/1/xgboost.json" "$REAL_LABS/m2/faults/classifier-wrong-labels/xgboost.json"; then ok; else bad "7 the classifier file was not swapped"; fi
run classifier-wrong-labels off
eq "7 off exit" "$rc" 0
eq "7 the learner's file is back" "$(cat "$N/models/delay_classifier/1/xgboost.json")" '{"learner": "good file"}'
# repaired by hand while the fault is on: off must not put the old file over the repair
run classifier-wrong-labels on; echo '{"learner": "repaired"}' > "$N/models/delay_classifier/1/xgboost.json"
run classifier-wrong-labels off
eq "7 a hand repair is kept" "$(cat "$N/models/delay_classifier/1/xgboost.json")" '{"learner": "repaired"}'
# no classifier yet: exit 2, nothing marked
rm -rf "$N/models"; run classifier-wrong-labels on
eq "7 no classifier yet exit" "$rc" 2; absent "7 no marker" "$N/.faults/classifier-wrong-labels.on"
# the hidden path picks it when it is the only one of the module
real; run hidden --seed 5 --module m2
eq "7 hidden m2 exit" "$rc" 0; hasnt "7 no name" "$out" "classifier-wrong-labels"
if cmp -s "$N/models/delay_classifier/1/xgboost.json" "$REAL_LABS/m2/faults/classifier-wrong-labels/xgboost.json"; then ok; else bad "7 hidden did not swap the file"; fi
run hidden off

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
