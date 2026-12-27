#!/usr/bin/env bash
# Optional: the requests sent while a mock worker was removed, and your notes on what the frontend and the router said.
ID=m6-worker-loss
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m6/loss.json"
envelope "$f" "" mock
[[ "$(jq '.worker_ids | length' "$f")" -ge 20 ]] || fail "results/m6/loss.json has $(jq '.worker_ids | length' "$f") requests, at least 20 are needed"
[[ "$(jq '[.worker_ids[] | select(. != null)] | unique | length' "$f")" -ge 2 ]] || fail "only one worker ever answered: both mock workers must be up before the first request"
[[ "$(jq '[.worker_ids[-5:][] | select(. != null)] | unique | length' "$f")" -eq 1 ]] || fail "the last five requests were not all served by one worker: was a worker removed?"
n="$NV_LAB/results/m6/worker-loss.md"
[[ -f "$n" ]] || fail "no results/m6/worker-loss.md yet"
nonblank_lines "$n" 5 || fail "results/m6/worker-loss.md has fewer than 5 lines of text"
pass
