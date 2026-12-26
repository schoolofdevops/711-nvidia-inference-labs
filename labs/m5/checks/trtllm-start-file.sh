#!/usr/bin/env bash
# llm/trtllm/start.sh serves the model as `assistant` on port 8200 with the same context limit as the vLLM file, and starts trtllm-serve.
ID=m5-trtllm-start-file
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/llm/trtllm/start.sh"
[[ -f "$f" ]] || fail "no llm/trtllm/start.sh yet"
/usr/bin/grep -v '^[[:space:]]*#' "$f" | /usr/bin/grep -Eq 'trtllm-serve([[:space:]]|$)' || fail "llm/trtllm/start.sh never runs trtllm-serve"
t="$(cd "$NV_LAB" && bash llm/trtllm/start.sh --print-settings 2>&1)" || fail "llm/trtllm/start.sh --print-settings fails: $(echo "$t" | head -n 1)"
v="$(cd "$NV_LAB" && bash llm/vllm/start.sh --print-settings 2>&1)" || fail "llm/vllm/start.sh --print-settings fails: $(echo "$v" | head -n 1)"
get() { printf '%s\n' "$2" | sed -n "s/^$1=//p" | head -n 1; }
[[ "$(get served_model_name "$t")" == "assistant" ]] || fail "the served name is [$(get served_model_name "$t")], it must be assistant"
[[ "$(get port "$t")" == "8200" ]] || fail "the port is [$(get port "$t")], it must be 8200"
[[ -n "$(get context_limit_tokens "$t")" ]] || fail "--print-settings has no context_limit_tokens line"
[[ "$(get context_limit_tokens "$t")" == "$(get context_limit_tokens "$v")" ]] \
  || fail "the context limit is $(get context_limit_tokens "$t") here and $(get context_limit_tokens "$v") in the vLLM file; a comparison needs the same limit"
pass
