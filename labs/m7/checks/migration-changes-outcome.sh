#!/usr/bin/env bash
# The two client logs differ the way the lesson predicts (locked check id).
ID=m7-migration-changes-outcome
source "$(dirname "$0")/lib.sh"
need jq
summary_of "$NV_LAB/results/m7/client-migration-off.log"; off="$SUM"; summary_of "$NV_LAB/results/m7/client-migration-on.log"; on="$SUM"
[[ "$(jq -r '.n_content_chunks' <<<"$on")" -gt "$(jq -r '.n_content_chunks' <<<"$off")" ]] || fail "the on stream did not deliver more chunks than the off stream"
jq -e '.finish_reason == null' <<<"$off" > /dev/null || fail "the off stream ended with a finish reason: no worker was lost mid-stream, or migration was already on"
jq -e '.finish_reason == "length"' <<<"$on" > /dev/null || fail "the on stream did not finish with finish_reason length"
[[ "$(jq '.workers_in_order | length' <<<"$on")" -gt "$(jq '.workers_in_order | length' <<<"$off")" ]] || fail "the on stream did not change worker"
pass
