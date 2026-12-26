#!/usr/bin/env bash
# Tests for scripts/restore.sh. Only plain directories and a stub git are used; no Docker and no network.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/restore.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
RESTORE="$HERE/../scripts/restore.sh"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
hasnt() { if grep -q -- "$3" <<<"$2"; then bad "$1: unexpected [$3] in: $2"; else ok; fi; }
exists() { if [[ -e "$2" ]]; then ok; else bad "$1: missing $2"; fi; }
absent() { if [[ -e "$2" ]]; then bad "$1: should not exist: $2"; else ok; fi; }
content() { eq "$1" "$(cat "$2" 2>/dev/null)" "$3"; }

# fresh: a labs tree with nv-lab (the learner's folder), module 2 (start, solution) and module 5 (a start that
# carries the supplied results of module 3). A git stub records any call: restore.sh must never use git.
fresh() {
  T="$(mktemp -d)"; L="$T/labs"; N="$L/nv-lab"
  mkdir -p "$T/bin" "$N/models/delay_classifier/1" "$N/models/embedder_onnx/1" "$N/models/other" "$N/results/m2" "$N/decision"
  printf '#!/usr/bin/env bash\necho "$*" >> "%s/git.called"\nexit 1\n' "$T" > "$T/bin/git"; chmod +x "$T/bin/git"
  echo "learner config" > "$N/models/delay_classifier/config.pbtxt"
  echo "learner model" > "$N/models/delay_classifier/1/xgboost.json"
  echo "learner encoder config" > "$N/models/embedder_onnx/config.pbtxt"
  echo "big encoder file" > "$N/models/embedder_onnx/1/model.onnx"
  echo "someone else" > "$N/models/other/keep.txt"
  echo "learner answer" > "$N/results/m2/answer.json"
  echo "learner record" > "$N/decision/triton.md"
  # module 2: start owns the classifier folder and the encoder's config file (an OWNS file); solution fills them
  mkdir -p "$L/m2/start" "$L/m2/solution/models/delay_classifier/1" "$L/m2/solution/models/embedder_onnx" "$L/m2/solution/results/m2"
  printf 'models/delay_classifier\nmodels/embedder_onnx/config.pbtxt\n' > "$L/m2/start/OWNS"
  cp "$L/m2/start/OWNS" "$L/m2/solution/OWNS"
  echo "# module 2 start" > "$L/m2/start/README.md"
  echo "solution config" > "$L/m2/solution/models/delay_classifier/config.pbtxt"
  echo "solution model" > "$L/m2/solution/models/delay_classifier/1/xgboost.json"
  echo "solution encoder config" > "$L/m2/solution/models/embedder_onnx/config.pbtxt"
  echo "solution predictions" > "$L/m2/solution/results/m2/predictions.json"
  echo "solution answer" > "$L/m2/solution/results/m2/answer.json"
  echo "Run scripts/prepare-embedder.sh first." > "$L/m2/solution/NOTE"
  # module 5: no OWNS file; the start holds models and a supplied results folder of module 3
  mkdir -p "$L/m5/start/models/embedder_onnx" "$L/m5/start/results/m3" "$L/m5/solution"
  echo "m5 encoder config" > "$L/m5/start/models/embedder_onnx/config.pbtxt"
  echo "m5 extra" > "$L/m5/start/models/extra.txt"
  echo '{"origin":"instructor-trace"}' > "$L/m5/start/results/m3/configs.csv.meta.json"
  echo "supplied configs" > "$L/m5/start/results/m3/configs.csv"
}
run() { # run <args...>   output in $out, exit code in $rc
  out="$(env -i PATH="$T/bin:/usr/bin:/bin" NV_LAB="$N" NV_LABS="$L" bash "$RESTORE" "$@" 2>&1)"; rc=$?
}

# 1. usage errors exit 2 and change nothing
fresh; run; eq "1 no args exit" "$rc" 2; has "1 usage line" "$out" "usage:"
run x1; eq "1 bad module exit" "$rc" 2
run m9; eq "1 unknown module exit" "$rc" 2; has "1 unknown module says why" "$out" "no restore point"
run m2 --bogus; eq "1 bad option exit" "$rc" 2
content "1 nothing changed" "$N/models/delay_classifier/config.pbtxt" "learner config"

# 2. restore m2: the owned paths are replaced by the start (empty here), nothing else is touched
fresh; run m2
eq "2 exit" "$rc" 0
absent "2 classifier folder removed" "$N/models/delay_classifier"
absent "2 encoder config removed" "$N/models/embedder_onnx/config.pbtxt"
content "2 encoder file kept" "$N/models/embedder_onnx/1/model.onnx" "big encoder file"
content "2 other model kept" "$N/models/other/keep.txt" "someone else"
content "2 learner results kept" "$N/results/m2/answer.json" "learner answer"
content "2 decision kept" "$N/decision/triton.md" "learner record"
has "2 summary" "$out" "^restore: m2 start restored"

# 3. restore m2 --solution: owned paths come from the solution; results are never overwritten, missing ones are filled
fresh; run m2 --solution
eq "3 exit" "$rc" 0
content "3 classifier config" "$N/models/delay_classifier/config.pbtxt" "solution config"
content "3 classifier model" "$N/models/delay_classifier/1/xgboost.json" "solution model"
content "3 encoder config" "$N/models/embedder_onnx/config.pbtxt" "solution encoder config"
content "3 encoder file kept" "$N/models/embedder_onnx/1/model.onnx" "big encoder file"
content "3 learner answer not overwritten" "$N/results/m2/answer.json" "learner answer"
content "3 missing result filled" "$N/results/m2/predictions.json" "solution predictions"
content "3 decision kept" "$N/decision/triton.md" "learner record"
has "3 note printed" "$out" "Run scripts/prepare-embedder.sh first."
has "3 summary" "$out" "^restore: m2 solution restored"

# 4. a restore point that is not there yet is a 2, not a silent success
fresh; rm -rf "$L/m2/solution"; run m2 --solution
eq "4 exit" "$rc" 2; has "4 reason" "$out" "no restore point"
content "4 nothing changed" "$N/models/delay_classifier/config.pbtxt" "learner config"

# 5. a start with no OWNS file owns the second-level entries of its top-level folders; supplied results of earlier
#    modules are copied where the folder is missing and never over a learner's file
fresh; run m5
eq "5 exit" "$rc" 0
content "5 owned encoder config" "$N/models/embedder_onnx/config.pbtxt" "m5 encoder config"
content "5 owned extra" "$N/models/extra.txt" "m5 extra"
content "5 classifier untouched" "$N/models/delay_classifier/config.pbtxt" "learner config"
content "5 supplied results copied" "$N/results/m3/configs.csv" "supplied configs"
exists "5 supplied envelope copied" "$N/results/m3/configs.csv.meta.json"
echo "my own m3 table" > "$N/results/m3/configs.csv"; run m5
content "5 second run keeps the learner's file" "$N/results/m3/configs.csv" "my own m3 table"
rm "$N/results/m3/configs.csv"; run m5
content "5 a missing file is filled again" "$N/results/m3/configs.csv" "supplied configs"

# 6. --clean empties results and decision first, then restores; it is the only way to delete a measurement
fresh; run m2 --solution --clean
eq "6 exit" "$rc" 0
absent "6 learner answer gone" "$N/results/m2/answer.json.old"
content "6 answer is the solution's" "$N/results/m2/answer.json" "solution answer"
absent "6 decision emptied" "$N/decision/triton.md"
exists "6 results folder kept" "$N/results"
exists "6 decision folder kept" "$N/decision"
fresh; run m2 --clean
absent "6 plain start with clean: results emptied" "$N/results/m2/answer.json"

# 7. restore never uses git
fresh; run m2 --solution; run m5; run m2 --clean
absent "7 git was not called" "$T/git.called"

# 8. it is safe to run twice
fresh; run m2 --solution; first="$(cat "$N/models/delay_classifier/config.pbtxt")"; run m2 --solution
eq "8 second run exit" "$rc" 0; content "8 same result" "$N/models/delay_classifier/config.pbtxt" "$first"

# 9. an OWNS line that leaves the folder is refused before anything is removed
fresh; printf '../outside\n' > "$L/m2/solution/OWNS"; run m2 --solution
eq "9 relative escape exit" "$rc" 2; content "9 nothing removed" "$N/models/delay_classifier/config.pbtxt" "learner config"
fresh; printf '/etc/hosts\n' > "$L/m2/solution/OWNS"; run m2 --solution
eq "9 absolute path exit" "$rc" 2
fresh; printf 'models/../../x\n' > "$L/m2/solution/OWNS"; run m2 --solution
eq "9 inner escape exit" "$rc" 2

# 10. comments and blank lines in OWNS are ignored
fresh; printf '# the classifier\n\nmodels/delay_classifier\n' > "$L/m2/solution/OWNS"; run m2 --solution
eq "10 exit" "$rc" 0; content "10 classifier restored" "$N/models/delay_classifier/config.pbtxt" "solution config"
content "10 encoder config untouched" "$N/models/embedder_onnx/config.pbtxt" "learner encoder config"

# 11. a module whose start holds only a README (module 1) restores to nothing and says so
fresh; mkdir -p "$L/m1/start" "$L/m1/solution/results/m1"; echo "# m1" > "$L/m1/start/README.md"; echo "ans" > "$L/m1/solution/results/m1/request.json"
run m1; eq "11 exit" "$rc" 0; has "11 says nothing to replace" "$out" "nothing to replace"
content "11 learner files untouched" "$N/models/delay_classifier/config.pbtxt" "learner config"

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
