#!/usr/bin/env bash
# results/m4/agreement-fp16.json: the half-precision engine agrees within a looser tolerance that was stated first, and is smaller.
ID=m4-fp16-agreement
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m4/agreement-fp16.json"
[[ -s "$f" ]] || fail "no results/m4/agreement-fp16.json yet; run data/search/agree.py --model embedder_trt_fp16 --out results/m4/agreement-fp16.json"
envelope "$f"
onegpu "$f"
jq -e '.model == "embedder_trt_fp16" and .reference == "embedder_onnx"' "$f" > /dev/null 2>&1 || fail "the comparison is not embedder_trt_fp16 against embedder_onnx"
jq -e '.tolerance.max_abs_diff <= 0.002 and .tolerance.min_cosine >= 0.999' "$f" > /dev/null 2>&1 \
  || fail "the stated tolerance ($(jq -c .tolerance "$f")) is looser than the lab's for half precision: largest difference 0.002, smallest cosine 0.999"
jq -e '.max_abs_diff <= .tolerance.max_abs_diff and .min_cosine >= .tolerance.min_cosine' "$f" > /dev/null 2>&1 \
  || fail "the numbers are outside the tolerance: largest difference $(jq .max_abs_diff "$f") against $(jq .tolerance.max_abs_diff "$f"), smallest cosine $(jq .min_cosine "$f") against $(jq .tolerance.min_cosine "$f")"
jq -e '.passed == true and .errors == 0' "$f" > /dev/null 2>&1 || fail "passed is not true or errors is not 0"
a="$NV_LAB/engines/embedder_fp32.plan"; b="$NV_LAB/engines/embedder_fp16.plan"
[[ -s "$a" && -s "$b" ]] || fail "engines/embedder_fp32.plan and engines/embedder_fp16.plan should both exist"
[[ "$(wc -c < "$b" | tr -d ' ')" -lt "$(wc -c < "$a" | tr -d ' ')" ]] || fail "the half-precision engine is not smaller than the full-precision one"
pass
