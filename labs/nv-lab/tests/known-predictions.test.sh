#!/usr/bin/env bash
# Tests for scripts/known-predictions.sh. No Triton: the "answer" is a file made from the supplied expected values.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/known-predictions.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
KP="$HERE/../scripts/known-predictions.sh"
REAL="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
exists() { if [[ -e "$2" ]]; then ok; else bad "$1: missing $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }

fresh() {
  T="$(mktemp -d)"; N="$T/nv-lab"; mkdir -p "$N/data/classifier" "$N/results/m2" "$T/bin"
  cp "$REAL/data/classifier/known_inputs.json" "$N/data/classifier/"
  echo "TRITON_IMAGE=example.test/triton@sha256:aaa" > "$N/pins.env"
  ln -s "$(command -v jq)" "$T/bin/jq"
}
# answer <jq expression over the expected array>   writes results/m2/answer.json as Triton would
answer() {
  jq -c "{model_name:\"delay_classifier\",model_version:\"1\",outputs:[{name:\"output__0\",datatype:\"FP32\",shape:[(.expected|length)],data:(.expected | $1)}]}" \
    "$N/data/classifier/known_inputs.json" > "$N/results/m2/answer.json"
}
run() { out="$(cd "$N" && env -i PATH="$T/bin:/usr/bin:/bin" ${EXTRA:-} NV_LAB="$N" bash "$KP" "$@" 2>&1)"; rc=$?; }

# 1. a right answer: exit 0, the file has the result envelope and 20 matching rows
fresh; answer 'map(. + 0.00000001)'; run
eq "1 exit" "$rc" 0; has "1 summary line" "$out" "20 of 20 rows match"; has "1 verdict" "$out" "^PASS known-predictions$"
P="$N/results/m2/predictions.json"; exists "1 file written" "$P"
for key in origin path gpu pins_sha seed started_at sample_size errors model tolerance max_abs_diff all_match rows; do
  eq "1 key $key present" "$(jq "has(\"$key\")" "$P")" true
done
eq "1 origin" "$(jq -r .origin "$P")" "learner-run"; eq "1 path" "$(jq -r .path "$P")" "cpu"; eq "1 gpu" "$(jq -r .gpu "$P")" "none"
eq "1 sample size" "$(jq .sample_size "$P")" 20; eq "1 errors" "$(jq .errors "$P")" 0
eq "1 rows" "$(jq '.rows | length' "$P")" 20; eq "1 all match" "$(jq .all_match "$P")" true
eq "1 row keys" "$(jq -c '.rows[0] | keys' "$P")" '["abs_diff","expected","match","returned","row"]'
eq "1 pins_sha is a sha256" "$(jq -r .pins_sha "$P" | grep -c '^[0-9a-f]\{64\}$')" 1
eq "1 started_at is UTC" "$(jq -r .started_at "$P" | grep -c '^[0-9]\{4\}-[0-9][0-9]-[0-9][0-9]T[0-9:]*Z$')" 1

# 2. a wrong answer (labels swapped): exit 1, the file is still written and says so
fresh; answer 'map(1 - .)'; run
eq "2 exit" "$rc" 1; has "2 verdict" "$out" "^FAIL known-predictions: "
has "2 names a row" "$out" "row [0-9]*: expected"
eq "2 all match false" "$(jq .all_match "$N/results/m2/predictions.json")" false

# 3. the tolerance: 0.00009 off passes, 0.0002 off fails
fresh; answer 'map(. + 0.00009)'; run; eq "3 inside exit" "$rc" 0
fresh; answer 'map(. + 0.0002)'; run; eq "3 outside exit" "$rc" 1

# 4. an error body instead of an answer: exit 1, errors counted
fresh; echo '{"error":"unexpected shape for input input__0"}' > "$N/results/m2/answer.json"; run
eq "4 exit" "$rc" 1; has "4 shows the server's words" "$out" "unexpected shape for input"
eq "4 errors" "$(jq .errors "$N/results/m2/predictions.json")" 1

# 5. a different number of values: exit 1
fresh; answer '.[0:19]'; run; eq "5 exit" "$rc" 1; has "5 says how many" "$out" "19"

# 6. missing inputs are a 2: no answer file, no known inputs, no jq
fresh; rm -f "$N/results/m2/answer.json"; run; eq "6 no answer exit" "$rc" 2; has "6 says SKIP" "$out" "^SKIP known-predictions: "
fresh; answer '.'; rm "$N/data/classifier/known_inputs.json"; run; eq "6 no known inputs exit" "$rc" 2
fresh; answer '.'; mkdir "$T/min"; for t in bash dirname; do ln -s "$(command -v "$t")" "$T/min/$t"; done
out="$(cd "$N" && env -i PATH="$T/min" NV_LAB="$N" bash "$KP" 2>&1)"; rc=$?; eq "6 no jq exit" "$rc" 2; has "6 no jq says so" "$out" "^SKIP known-predictions: jq"
fresh; answer '.'; echo "not json" > "$N/results/m2/answer.json"; run; eq "6 answer not json exit" "$rc" 1

# 7. options: another answer file, output file, origin from the environment, path
fresh; answer '.'; mv "$N/results/m2/answer.json" "$N/other.json"
run --answer other.json --out out.json --path one-gpu
eq "7 exit" "$rc" 0; exists "7 out file" "$N/out.json"; eq "7 path" "$(jq -r .path "$N/out.json")" "one-gpu"
EXTRA="NV_ORIGIN=instructor-trace" run --answer other.json --out out2.json
eq "7 origin from env" "$(jq -r .origin "$N/out2.json")" "instructor-trace"
run --answer other.json --bogus; eq "7 bad option exit" "$rc" 2

# 8. on the one-gpu path with nvidia-smi present the GPU name is recorded
fresh; answer '.'; printf '#!/usr/bin/env bash\necho "NVIDIA L4"\n' > "$T/bin/nvidia-smi"; chmod +x "$T/bin/nvidia-smi"
run --path one-gpu; eq "8 gpu name" "$(jq -r .gpu "$N/results/m2/predictions.json")" "NVIDIA L4"
run --path cpu; eq "8 cpu path never records a gpu" "$(jq -r .gpu "$N/results/m2/predictions.json")" "none"

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
