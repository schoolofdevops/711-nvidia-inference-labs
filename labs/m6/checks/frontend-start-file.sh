#!/usr/bin/env bash
# dynamo/local/frontend.sh starts the frontend on port 8300 with file discovery and a router mode written out.
ID=m6-frontend-start-file
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/dynamo/local/frontend.sh"
[[ -f "$f" ]] || fail "no dynamo/local/frontend.sh yet"
code="$(/usr/bin/grep -v '^[[:space:]]*#' "$f")"
grep -q 'dynamo.frontend' <<<"$code" || fail "dynamo/local/frontend.sh never runs python3 -m dynamo.frontend"
grep -Eq -- '--discovery-backend[[:space:]]+file' <<<"$code" || fail "dynamo/local/frontend.sh does not set --discovery-backend file"
grep -Eq -- '--router-mode' <<<"$code" || fail "dynamo/local/frontend.sh does not set --router-mode"
grep -Eq -- '--http-port[[:space:]]+8300' <<<"$code" || fail "dynamo/local/frontend.sh does not serve on --http-port 8300"
t="$(cd "$NV_LAB" && bash dynamo/local/frontend.sh --print-settings 2>&1)" || fail "frontend.sh --print-settings fails: $(echo "$t" | head -n 1)"
get() { printf '%s\n' "$2" | sed -n "s/^$1=//p" | head -n 1; }
[[ "$(get port "$t")" == 8300 ]] || fail "--print-settings says port $(get port "$t"), it must be 8300"
[[ "$(get discovery_backend "$t")" == file ]] || fail "--print-settings says discovery_backend $(get discovery_backend "$t"), it must be file"
k="$(cd "$NV_LAB" && bash dynamo/local/frontend.sh --router-mode kv --print-settings 2>&1)"
[[ "$(get router_mode "$k")" == kv ]] || fail "frontend.sh --router-mode kv --print-settings says router_mode $(get router_mode "$k")"
pass
