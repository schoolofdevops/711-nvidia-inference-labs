#!/usr/bin/env bash
# The round-robin control ran on the same prefix and the router mode made a visible difference.
ID=m6-routing-control
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m6/routing.json"
[[ -f "$f" ]] || fail "no results/m6/routing.json yet"
jq -e '.control | type == "object"' "$f" > /dev/null 2>&1 || fail "results/m6/routing.json has no control (run bash dynamo/local/route.sh --control ... --into results/m6/routing.json)"
[[ "$(jq -r .control.router_mode "$f")" == round-robin ]] || fail "the control ran with router mode $(jq -r .control.router_mode "$f"), it must be round-robin"
[[ "$(jq -r .control.prefix_id "$f")" == "$(jq -r .prefix_id "$f")" ]] || fail "the control used another prefix than the run"
[[ "$(jq '.control.worker_ids | unique | length' "$f")" -ge 2 ]] || fail "the control used one worker only: both mock workers must be up"
want="$(classify "$(jq -c .control.worker_ids "$f")")"
[[ "$(jq -r .control.observed "$f")" == "$want" ]] || fail "control observed says $(jq -r .control.observed "$f") but its worker ids say $want"
[[ "$want" == alternate ]] || fail "round-robin should alternate the two workers and the control shows $want: read the frontend log"
[[ "$(jq -r .observed "$f")" != "$want" ]] || fail "the KV-aware run looks the same as the control ($want): the router did not use the cache; read 'Selected worker' lines in the frontend log"
pass
