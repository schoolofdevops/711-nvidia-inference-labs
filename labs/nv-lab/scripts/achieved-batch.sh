#!/usr/bin/env bash
# achieved-batch.sh: how many requests went into each run of a model, from two scrapes of the metrics address.
#
#   scripts/achieved-batch.sh BEFORE.prom AFTER.prom [MODEL]      (MODEL defaults to delay_classifier)
#
# Triton counts two things for every model. nv_inference_count is the number of inferences it did (one for every
# row of every request). nv_inference_exec_count is the number of times it ran the model. Between two scrapes, the
# first difference divided by the second is the average batch the model actually ran: the achieved batch. A model
# with no batching has a ratio of 1. The average time a request waited in the queue comes from
# nv_inference_queue_duration_us, divided by the successful requests between the scrapes.
# The plain reference service of this course writes the same counters under the same names.
#
# The last line is PASS achieved-batch, FAIL achieved-batch: <reason> or SKIP achieved-batch: <reason>.
# Exit codes: 0 done, 1 no executions between the scrapes (or no counter for the model), 2 a file or argument is missing.
set -uo pipefail

skip() { echo "SKIP achieved-batch: $*"; exit 2; }
fail() { echo "FAIL achieved-batch: $*"; exit 1; }

[[ $# -eq 2 || $# -eq 3 ]] || { echo "usage: scripts/achieved-batch.sh BEFORE.prom AFTER.prom [MODEL]" >&2; exit 2; }
before="$1"; after="$2"; model="${3:-delay_classifier}"
[[ -s "$before" ]] || skip "cannot read $before"
[[ -s "$after" ]] || skip "cannot read $after"

# sum of one counter's series for the model in one scrape; empty when the scrape has no such series
total() { # total FILE METRIC
  awk -v m="$2" -v model="$model" '
    index($0, m "{") == 1 && index($0, "model=\"" model "\"") > 0 { s += $NF; n++ }
    END { if (n > 0) printf "%.0f", s }' "$1"
}
b_count="$(total "$before" nv_inference_count)"; a_count="$(total "$after" nv_inference_count)"
b_exec="$(total "$before" nv_inference_exec_count)"; a_exec="$(total "$after" nv_inference_exec_count)"
[[ -n "$b_count" && -n "$a_count" && -n "$b_exec" && -n "$a_exec" ]] || fail "no counters for model $model in the scrapes"
b_ok="$(total "$before" nv_inference_request_success)"; a_ok="$(total "$after" nv_inference_request_success)"
b_q="$(total "$before" nv_inference_queue_duration_us)"; a_q="$(total "$after" nv_inference_queue_duration_us)"

inf=$((a_count - b_count)); exe=$((a_exec - b_exec))
echo "model: $model"
echo "inferences: $inf"
echo "executions: $exe"
[[ $exe -gt 0 ]] || fail "no executions between the two scrapes: was any request sent, and is the model name right?"
awk -v i="$inf" -v e="$exe" 'BEGIN { printf "achieved batch: %.2f\n", i / e }'
if [[ -n "$b_ok" && -n "$a_ok" && -n "$b_q" && -n "$a_q" && $((a_ok - b_ok)) -gt 0 ]]; then
  awk -v q="$((a_q - b_q))" -v r="$((a_ok - b_ok))" 'BEGIN { printf "average time in the queue: %.0f microseconds a request\n", q / r }'
fi
echo "PASS achieved-batch"
