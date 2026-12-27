#!/usr/bin/env bash
# traces/m8/request-trace.jsonl is a Mooncake trace with both mixes, from the generator, with an envelope.
ID=m8-trace
source "$(dirname "$0")/lib.sh"
need jq
t="$NV_LAB/traces/m8/request-trace.jsonl"; [[ -s "$t" ]] || fail "no traces/m8/request-trace.jsonl yet"
n="$(wc -l < "$t" | tr -d ' ')"; [[ "$n" -ge 1000 ]] || fail "only $n requests in the trace (expected about 1150)"
jq -e -s 'all(.[]; has("timestamp") and has("input_length") and has("output_length") and has("hash_ids"))' "$t" > /dev/null || fail "a trace line lacks timestamp, input_length, output_length or hash_ids"
jq -e -s '[.[].timestamp] as $t | all(range(1; $t|length); $t[.] >= $t[. - 1])' "$t" > /dev/null || fail "timestamps do not increase (they are milliseconds)"
c="$NV_LAB/traces/m8/request-trace.classes.jsonl"; [[ -s "$c" ]] || fail "no request-trace.classes.jsonl beside the trace"
[[ "$(jq -s '[.[].mix]|unique|join("")' "$c" | tr -d '"')" == AB ]] || fail "the trace does not hold both mix A and mix B"
envelope "$t.meta.json" simulation replay
pass
