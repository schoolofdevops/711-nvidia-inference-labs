#!/usr/bin/env bash
# results/m5/unmatched-settings.json lists at least three settings that have no equal on the other engine, each explained.
ID=m5-unmatched-settings
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m5/unmatched-settings.json"
[[ -f "$f" ]] || fail "no results/m5/unmatched-settings.json yet"
jq -e 'type == "array"' "$f" > /dev/null 2>&1 || fail "results/m5/unmatched-settings.json must be a list of objects"
n="$(jq length "$f")"
[[ "$n" -ge 3 ]] || fail "the list has $n settings, at least 3 are needed"
bad="$(jq '[.[] | select(((.setting // "") | gsub("\\s"; "") | length) == 0 or ((.trtllm // "") | tostring | gsub("\\s"; "") | length) == 0 or ((.vllm // "") | tostring | gsub("\\s"; "") | length) == 0 or ((.why // "") | gsub("\\s"; "") | length) < 10)] | length' "$f")"
[[ "$bad" -eq 0 ]] || fail "$bad setting(s) lack a setting name, a value for each engine or a reason (at least 10 characters)"
pass
