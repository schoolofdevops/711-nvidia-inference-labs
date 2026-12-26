#!/usr/bin/env bash
# results/m5/comparison.json is a complete paired comparison of vLLM (a) with TensorRT-LLM (b).
ID=m5-comparison
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m5/comparison.json"
envelope "$f" one-gpu small learner-run
comparison_ok "$f" vllm trtllm itl_ms
[[ "$(jq -r '.blocks[0].restarted' "$f")" == "true" ]] || fail "block 1 is not marked as a start"
[[ "$(jq -r '.unmatched_settings | length' "$f")" -ge 3 ]] || fail "the comparison lists fewer than 3 unmatched settings; write results/m5/unmatched-settings.json before the run"
[[ "$(jq -r '.settings_a.context_limit_tokens' "$f")" == "$(jq -r '.settings_b.context_limit_tokens' "$f")" ]] || fail "the two engines ran with different context limits"
jq -e '.min_diff > 0 and .min_samples > 0' "$f" > /dev/null 2>&1 || fail "min_diff and min_samples must be positive numbers written before the run"
pass
