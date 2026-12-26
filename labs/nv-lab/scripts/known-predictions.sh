#!/usr/bin/env bash
# known-predictions.sh: compare a server's answer for the 20 known classifier inputs with the expected values.
#
#   scripts/known-predictions.sh [--answer FILE] [--out FILE] [--path cpu|one-gpu] [--model NAME]
#
#   --answer  the answer saved from the server   (default results/m2/answer.json)
#   --out     the result file to write            (default results/m2/predictions.json)
#   --path    the hardware the answer came from   (default cpu)
#
# Reads data/classifier/known_inputs.json (20 inputs of 8 features and the expected probabilities). A row matches
# when the answer is within 0.0001 of the expected value. The result file carries the envelope every result in
# this course carries (origin, path, gpu, pins_sha, seed, started_at, sample_size, errors), the tolerance, the
# largest difference and one row for each input. Set NV_ORIGIN=instructor-trace when an instructor, not the
# learner, ran it.
#
# The last line is PASS known-predictions, FAIL known-predictions: <reason> or SKIP known-predictions: <reason>.
# Exit codes: 0 all rows match, 1 they do not (or the answer holds an error), 2 an input is missing.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
TOLERANCE=0.0001
SEED=712   # data/classifier/make_classifier.py draws the known inputs with this seed

answer="$NV_LAB/results/m2/answer.json"; out="$NV_LAB/results/m2/predictions.json"; lab_path=cpu; model=delay_classifier
usage() { echo "usage: scripts/known-predictions.sh [--answer FILE] [--out FILE] [--path cpu|one-gpu] [--model NAME]" >&2; exit 2; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --answer) [[ $# -ge 2 ]] || usage; answer="$2"; shift 2 ;;
    --out) [[ $# -ge 2 ]] || usage; out="$2"; shift 2 ;;
    --path) [[ $# -ge 2 ]] || usage; lab_path="$2"; shift 2 ;;
    --model) [[ $# -ge 2 ]] || usage; model="$2"; shift 2 ;;
    *) usage ;;
  esac
done

skip() { echo "SKIP known-predictions: $*"; exit 2; }
fail() { echo "FAIL known-predictions: $*"; exit 1; }

command -v jq > /dev/null 2>&1 || skip "jq is not installed"
known="$NV_LAB/data/classifier/known_inputs.json"
[[ -s "$known" ]] || skip "missing $known"
[[ -s "$answer" ]] || skip "no answer file at $answer; send the request and save the answer first"

sha256() { if command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
if [[ -f "$NV_LAB/pins.env" ]]; then pins_sha="$(sha256 "$NV_LAB/pins.env")"; else pins_sha="unknown"; fi
gpu=none
if [[ "$lab_path" != cpu ]] && command -v nvidia-smi > /dev/null 2>&1; then
  gpu="$(nvidia-smi --query-gpu=name --format=csv,noheader 2> /dev/null | head -n 1)"; [[ -n "$gpu" ]] || gpu=none
fi
started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
origin="${NV_ORIGIN:-learner-run}"

jq -e . "$answer" > /dev/null 2>&1 || fail "$answer is not JSON"

# one jq program builds the whole result; $err is set when the answer holds an error or the wrong number of values
result="$(jq -n \
  --slurpfile k "$known" --slurpfile a "$answer" \
  --arg origin "$origin" --arg path "$lab_path" --arg gpu "$gpu" --arg pins "$pins_sha" --arg started "$started" \
  --arg model "$model" --argjson tol "$TOLERANCE" --argjson seed "$SEED" '
  ($k[0].expected) as $e
  | ([$a[0].outputs[]? | select(.name == "output__0") | .data[]]) as $r
  | ($a[0].error // (if ($r | length) != ($e | length) then "the answer holds \($r | length) values, the known inputs need \($e | length)" else null end)) as $err
  | (if $err == null
       then [range(0; $e | length) as $i
             | {row: $i, expected: $e[$i], returned: $r[$i], abs_diff: (($r[$i] - $e[$i]) | fabs)}
             | .match = (.abs_diff <= $tol)]
       else [] end) as $rows
  | {origin: $origin, path: $path, gpu: $gpu, pins_sha: $pins, seed: $seed, started_at: $started,
     sample_size: ($e | length), errors: (if $err == null then 0 else 1 end),
     model: $model, tolerance: $tol,
     max_abs_diff: (if $err == null then ($rows | map(.abs_diff) | max) else null end),
     all_match: ($err == null and ($rows | all(.match))),
     error: $err, rows: $rows}
  | if .error == null then del(.error) else . end')" || skip "could not build the result from $answer"

mkdir -p "$(dirname "$out")"
printf '%s\n' "$result" | jq . > "$out"

err="$(jq -r '.error // empty' <<<"$result")"
if [[ -n "$err" ]]; then echo "the answer is not a set of predictions: $err"; fail "no predictions to compare ($out records the error)"; fi

total="$(jq '.rows | length' <<<"$result")"
good="$(jq '[.rows[] | select(.match)] | length' <<<"$result")"
maxd="$(jq -r '.max_abs_diff' <<<"$result")"
echo "$good of $total rows match (largest difference $maxd, tolerance $TOLERANCE); wrote $out"
if [[ "$good" -ne "$total" ]]; then
  jq -r '.rows[] | select(.match | not) | "row \(.row): expected \(.expected), returned \(.returned)"' <<<"$result" | head -n 10
  fail "$((total - good)) of $total rows are outside the tolerance"
fi
echo "PASS known-predictions"
exit 0
