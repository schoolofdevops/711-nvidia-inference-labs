#!/usr/bin/env bash
# TensorRT-LLM (a) against the same server with the n-gram option (b), on the time between tokens, recomputes; notes written.
# A comparison whose speculative server did not start has no four valid blocks and is not a pass.
ID=m5-speculative-comparison
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m5/spec-comparison.json"
envelope "$f" one-gpu small learner-run
comparison_ok "$f" trtllm trtllm-ngram itl_ms
recomputes "$f"
n="$NV_LAB/results/m5/speculative-notes.md"
[[ -f "$n" ]] || fail "no results/m5/speculative-notes.md yet"
nonblank_lines "$n" 2 || fail "results/m5/speculative-notes.md needs at least 2 lines"
/usr/bin/grep -q 'write it here' "$n" && fail "results/m5/speculative-notes.md still has the template sentences; replace them with your own"
pass
