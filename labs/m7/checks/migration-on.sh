#!/usr/bin/env bash
# With migration on the stream completed on a second worker.
ID=m7-migration-on
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m7/client-migration-on.log"; summary_of "$f"; s="$SUM"
envelope "$f.meta.json" "" mock
jq -e '(.finish_reason == "length") and (.n_content_chunks >= (.expected_tokens * 0.9)) and (.workers_in_order | length) >= 2' <<<"$s" > /dev/null \
  || fail "the on stream did not complete on a second worker: $(jq -c '{finish_reason,n_content_chunks,expected_tokens,workers_in_order}' <<<"$s")"
[[ -s "$NV_LAB/results/m7/killed-pod-on.txt" ]] || fail "no results/m7/killed-pod-on.txt: lose-worker.sh did not run"
pass
