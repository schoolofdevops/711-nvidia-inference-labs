#!/usr/bin/env bash
# With migration off the stream ended early, with no finish reason, on one worker.
ID=m7-migration-off
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m7/client-migration-off.log"; summary_of "$f"; s="$SUM"
envelope "$f.meta.json" "" mock
jq -e '(.finish_reason == null) and (.n_content_chunks < (.expected_tokens * 0.9)) and (.workers_in_order | length) == 1' <<<"$s" > /dev/null \
  || fail "the off stream was not cut short: expected no finish_reason, under 90% of the tokens and one worker, got $(jq -c '{finish_reason,n_content_chunks,expected_tokens,workers_in_order}' <<<"$s")"
[[ -s "$NV_LAB/results/m7/killed-pod-off.txt" ]] || fail "no results/m7/killed-pod-off.txt: lose-worker.sh did not run"
pass
