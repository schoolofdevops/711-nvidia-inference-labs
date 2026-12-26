#!/usr/bin/env bash
# Tests for the module 1 check scripts. No Triton and no GPU: docker is a stub, the files are copies.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/m1/checks/checks.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LABS="$(cd "$HERE/../.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }

# fresh: a copy of the real module 1 files and of the parts of nv-lab the checks read, plus a docker stub.
fresh() {
  T="$(mktemp -d)"; mkdir -p "$T/bin" "$T/nv-lab/data" "$T/nv-lab/traces" "$T/nv-lab/results/m1" "$T/m1"
  cp -R "$LABS/m1/repository" "$T/m1/repository"
  cp -R "$LABS/nv-lab/data/classifier" "$T/nv-lab/data/classifier"
  cp -R "$LABS/nv-lab/traces/m1" "$T/nv-lab/traces/m1"
  echo "TRTLLM_IMAGE=example.test/trtllm@sha256:eee" > "$T/nv-lab/pins.env"
  ln -s "$(command -v jq)" "$T/bin/jq"
  : > "$T/containers"; echo 0 > "$T/inspect.rc"; echo 127 > "$T/run.rc"
  cat > "$T/bin/docker" <<EOF
#!/usr/bin/env bash
case "\$1" in
  ps) cat "$T/containers" ;;
  image) exit "\$(cat "$T/inspect.rc")" ;;
  run) echo "\$*" > "$T/run.args"; echo "bash: line 1: trtllm-build: command not found"; exit "\$(cat "$T/run.rc")" ;;
  *) echo "stub docker: unexpected \$*" >&2; exit 9 ;;
esac
EOF
  chmod +x "$T/bin/docker"
}
run() { # run <script>   output in $out, exit code in $rc
  out="$(env -i PATH="$T/bin:/usr/bin:/bin" NV_LAB="$T/nv-lab" NV_M1="$T/m1" bash "$HERE/$1" 2>&1)"; rc=$?
}
expected0() { jq '.expected[0]' "$T/nv-lab/data/classifier/known_inputs.json"; }
answer() { printf '{"model_name":"delay_classifier","model_version":"1","outputs":[{"name":"output__0","datatype":"FP32","shape":[1],"data":[%s]}]}\n' "$1" > "$T/nv-lab/results/m1/answer.json"; }

# ---- repository.sh: the prepared model repository is whole ---------------------------------------------------------
fresh; run repository.sh
eq "repo ok exit" "$rc" 0; eq "repo ok line" "$out" "PASS m1-prepared-repository"

fresh; grep -v threshold "$T/m1/repository/delay_classifier/config.pbtxt" > "$T/c" && mv "$T/c" "$T/m1/repository/delay_classifier/config.pbtxt"; run repository.sh
eq "repo no threshold exit" "$rc" 1; has "repo no threshold reason" "$out" "^FAIL m1-prepared-repository: .*threshold"

fresh; echo '{}' > "$T/m1/repository/delay_classifier/1/xgboost.json"; run repository.sh
eq "repo changed model exit" "$rc" 1; has "repo changed model reason" "$out" "^FAIL m1-prepared-repository: .*xgboost.json"

fresh; jq '.expected |= .[0:19]' "$T/nv-lab/data/classifier/known_inputs.json" > "$T/k" && mv "$T/k" "$T/nv-lab/data/classifier/known_inputs.json"; run repository.sh
eq "repo 19 expected exit" "$rc" 1; has "repo 19 expected reason" "$out" "^FAIL m1-prepared-repository: .*known_inputs.json"

# a host without jq: a PATH that holds only the tools the script needs besides jq
fresh; mkdir "$T/min"; for tool in bash dirname grep cmp; do ln -s "$(command -v "$tool")" "$T/min/$tool"; done
out="$(env -i PATH="$T/min" NV_LAB="$T/nv-lab" NV_M1="$T/m1" bash "$HERE/repository.sh" 2>&1)"; rc=$?
eq "repo no jq exit" "$rc" 2; has "repo no jq line" "$out" "^SKIP m1-prepared-repository: "

# ---- history-trace.sh: the supplied transcripts and their envelopes are whole --------------------------------------
fresh; run history-trace.sh
eq "trace ok exit" "$rc" 0; eq "trace ok line" "$out" "PASS m1-history-trace"

fresh; rm "$T/nv-lab/traces/m1/trtllm-build-1.3.0.help.txt.meta.json"; run history-trace.sh
eq "trace no sidecar exit" "$rc" 1; has "trace no sidecar reason" "$out" "^FAIL m1-history-trace: .*trtllm-build-1.3.0.help.txt"

fresh; f="$T/nv-lab/traces/m1/trtllm-build-1.2.0.help.txt.meta.json"; jq '.origin = "learner-run"' "$f" > "$T/j" && mv "$T/j" "$f"; run history-trace.sh
eq "trace wrong origin exit" "$rc" 1; has "trace wrong origin reason" "$out" "^FAIL m1-history-trace: .*origin"

fresh; echo "exit code: 0" > "$T/nv-lab/traces/m1/trtllm-build-1.4.0rc5.tutorial.txt"; run history-trace.sh
eq "trace wrong exit code exit" "$rc" 1; has "trace wrong exit code reason" "$out" "^FAIL m1-history-trace: .*1.4.0rc5"

fresh; rm "$T/nv-lab/traces/m1/calibration.md"; run history-trace.sh
eq "trace no calibration exit" "$rc" 1; has "trace no calibration reason" "$out" "^FAIL m1-history-trace: .*calibration.md"

# ---- answer.sh: the saved answer is the known prediction -----------------------------------------------------------
fresh; run answer.sh
eq "answer missing exit" "$rc" 1; has "answer missing reason" "$out" "^FAIL m1-answer-matches: .*results/m1/answer.json"

fresh; answer "$(expected0)"; run answer.sh
eq "answer ok exit" "$rc" 0; eq "answer ok line" "$out" "PASS m1-answer-matches"

fresh; answer 0.9; run answer.sh
eq "answer wrong exit" "$rc" 1; has "answer wrong reason" "$out" "^FAIL m1-answer-matches: .*0.9"

fresh; echo '{"error":"unexpected shape for input"}' > "$T/nv-lab/results/m1/answer.json"; run answer.sh
eq "answer error body exit" "$rc" 1; has "answer error body reason" "$out" "^FAIL m1-answer-matches: .*error"

# ---- server-stopped.sh: the lab's Triton container is gone, so module 2 can use the ports --------------------------
fresh; run server-stopped.sh
eq "stopped ok exit" "$rc" 0; eq "stopped ok line" "$out" "PASS m1-server-stopped"

fresh; echo nv-triton > "$T/containers"; run server-stopped.sh
eq "stopped still there exit" "$rc" 1; has "stopped still there reason" "$out" "^FAIL m1-server-stopped: .*nv-triton"

fresh; rm "$T/bin/docker"; run server-stopped.sh
eq "stopped no docker exit" "$rc" 2; has "stopped no docker line" "$out" "^SKIP m1-server-stopped: "

# ---- old-command.sh: the older build command is not in the pinned release ------------------------------------------
fresh; run old-command.sh
eq "old gone exit" "$rc" 0; eq "old gone line" "$out" "PASS m1-old-command-gone"
has "old runs the pinned image" "$(cat "$T/run.args" 2> /dev/null)" "example.test/trtllm@sha256:eee"
has "old runs the tutorial command" "$(cat "$T/run.args" 2> /dev/null)" "trtllm-build --checkpoint_dir"

fresh; echo 0 > "$T/run.rc"; run old-command.sh
eq "old still works exit" "$rc" 1; has "old still works reason" "$out" "^FAIL m1-old-command-gone: .*exit code 0"

fresh; echo 1 > "$T/inspect.rc"; run old-command.sh
eq "old no image exit" "$rc" 2; has "old no image line" "$out" "^SKIP m1-old-command-gone: .*TRTLLM_IMAGE"

fresh; rm "$T/bin/docker"; run old-command.sh
eq "old no docker exit" "$rc" 2; has "old no docker line" "$out" "^SKIP m1-old-command-gone: "

# ---- tutorial-note.sh: the learner's three-line note exists --------------------------------------------------------
fresh; run tutorial-note.sh
eq "note missing exit" "$rc" 1; has "note missing reason" "$out" "^FAIL m1-tutorial-note: .*results/m1/tutorial-check.md"

fresh; printf 'Command: trtllm-build\nLast release that has it: 1.2.0\nToday: trtllm-serve\n' > "$T/nv-lab/results/m1/tutorial-check.md"; run tutorial-note.sh
eq "note ok exit" "$rc" 0; eq "note ok line" "$out" "PASS m1-tutorial-note"

fresh; printf 'trtllm-build\n' > "$T/nv-lab/results/m1/tutorial-check.md"; run tutorial-note.sh
eq "note short exit" "$rc" 1; has "note short reason" "$out" "^FAIL m1-tutorial-note: "

echo "$tests checks, $fails failed"
[[ $fails -eq 0 ]]
