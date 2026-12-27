#!/usr/bin/env bash
# Optional: the supplied cold-start trace is there and splits into three durations.
ID=m7-cold-start-reading
source "$(dirname "$0")/lib.sh"
need jq
t="$NV_LAB/traces/m7/cold-start.json"; [[ -f "$t" ]] || skip "traces/m7/cold-start.json is not supplied yet (the shared batch makes it)"
jq -e '(.pull_s|type)=="number" and (.load_s|type)=="number" and (.warmup_s|type)=="number"' "$t" > /dev/null || fail "traces/m7/cold-start.json lacks pull_s, load_s or warmup_s"
pass
