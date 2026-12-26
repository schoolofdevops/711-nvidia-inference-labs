#!/usr/bin/env bash
# TensorRT-LLM with KV cache reuse off (a) against on (b), on the time to first token, recomputes; the learner wrote notes.
ID=m5-reuse-comparison
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m5/reuse-comparison.json"
envelope "$f" one-gpu small learner-run
comparison_ok "$f" trtllm-noreuse trtllm ttft_ms
recomputes "$f"
n="$NV_LAB/results/m5/reuse-notes.md"
[[ -f "$n" ]] || fail "no results/m5/reuse-notes.md yet"
nonblank_lines "$n" 2 || fail "results/m5/reuse-notes.md needs at least 2 lines"
/usr/bin/grep -q 'write it here' "$n" && fail "results/m5/reuse-notes.md still has the template sentences; replace them with your own"
pass
