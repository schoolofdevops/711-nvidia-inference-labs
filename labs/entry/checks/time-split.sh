#!/usr/bin/env bash
# Task 3: the answer names decode, gives the time to first token and the decode time of request 10, and says
# that more prefill workers would not fix it.
ID=entry-time-split
ANSWER=time-split.md
source "$(dirname "$0")/lib.sh"
need_field verdict
v="$(lower "$VALUE")"
has '^decode' "$v" || fail "verdict: name the phase that holds most of the time, for example \"decode\" (you wrote: $VALUE)"
need_field ttft_ms
n="$(first_number "$VALUE")"
in_range "$n" 395 415 || fail "ttft_ms: time from arrival to the first token of request 10, in milliseconds (you wrote: $VALUE)"
need_field decode_ms
n="$(first_number "$VALUE")"
in_range "$n" 7250 7400 || fail "decode_ms: time from the first token to the last token of request 10, in milliseconds (you wrote: $VALUE)"
need_field more_prefill_workers_help
has '^(no|not|nope)' "$(lower "$VALUE")" || fail "more_prefill_workers_help: yes or no; think about which phase more prefill workers speed up (you wrote: $VALUE)"
need_field evidence
has '[0-9]' "$VALUE" || fail "evidence: quote at least one number from the trace"
pass
