#!/usr/bin/env bash
# results/m4/agreement.json: the engine's embeddings agree with the ONNX model's within a tolerance that was stated before the run.
ID=m4-agreement
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m4/agreement.json"
[[ -s "$f" ]] || fail "no results/m4/agreement.json yet; run data/search/agree.py against the running server"
envelope "$f"
onegpu "$f"
jq -e '.model == "embedder_trt" and .reference == "embedder_onnx"' "$f" > /dev/null 2>&1 || fail "the comparison is not embedder_trt against embedder_onnx (model $(jq -r .model "$f") against $(jq -r .reference "$f"))"
jq -e '.sample_size >= 10 and (.rows | length) == .sample_size' "$f" > /dev/null 2>&1 || fail "the file should hold at least 10 sentences, one row for each (it has $(jq .sample_size "$f"))"
jq -e '.errors == 0' "$f" > /dev/null 2>&1 || fail "errors is $(jq .errors "$f"); every request must succeed"
jq -e '.tolerance.max_abs_diff <= 0.001 and .tolerance.min_cosine >= 0.9999' "$f" > /dev/null 2>&1 \
  || fail "the stated tolerance ($(jq -c .tolerance "$f")) is looser than the lab's: largest difference 0.001, smallest cosine 0.9999. Loosening it is a decision for the decision record, not for this run"
jq -e '.max_abs_diff > 0' "$f" > /dev/null 2>&1 || fail "the largest difference is exactly 0: two different compilers do not agree to the last bit, so the file was not made by data/search/agree.py"
jq -e '.max_abs_diff <= .tolerance.max_abs_diff and .min_cosine >= .tolerance.min_cosine' "$f" > /dev/null 2>&1 \
  || fail "the numbers are outside the tolerance: largest difference $(jq .max_abs_diff "$f") against $(jq .tolerance.max_abs_diff "$f"), smallest cosine $(jq .min_cosine "$f") against $(jq .tolerance.min_cosine "$f")"
jq -e '.passed == true' "$f" > /dev/null 2>&1 || fail "passed is not true"
pass
