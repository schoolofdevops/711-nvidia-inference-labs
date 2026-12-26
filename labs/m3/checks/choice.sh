#!/usr/bin/env bash
# results/m3/choice.json agrees with a recomputation from the table: the chosen configuration is accepted and the cheapest
# accepted one at the stated load, or none is chosen and no row at that load is accepted ("none qualifies" is valid).
ID=m3-choice
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m3/choice.json"
[[ -s "$f" ]] || fail "no results/m3/choice.json yet; run scripts/choose-config.sh"
[[ -s "$TABLE" && -s "$COST_MODEL" ]] || skip "missing the table or the cost model"
load="$(jq -r .load "$COST_MODEL")"
rows="$(table_json "$TABLE")"
chosen="$(jq -r '.chosen // empty' "$f" 2> /dev/null)" || fail "results/m3/choice.json is not JSON"
at_load="$(jq --arg load "$load" '[.[] | select(.load == $load)]' <<<"$rows")"
cheapest="$(jq -r '[.[] | select(.verdict == "accepted" and .cost_per_million_ok != "") | {id: .config_id, cost: (.cost_per_million_ok | tonumber)}] | sort_by(.cost) | .[0].id // empty' <<<"$at_load")"
if [[ -z "$chosen" ]]; then
  [[ -z "$cheapest" ]] || fail "choice.json chose none, but $cheapest is accepted at $load and the cheapest accepted row"
  pass
fi
[[ "$(jq -r --arg id "$chosen" '[.[] | select(.config_id == $id)] | length' <<<"$at_load")" -gt 0 ]] || fail "$chosen is not a row of the table at $load"
[[ "$(row_field "$at_load" "$chosen" verdict)" == accepted ]] || fail "$chosen is not accepted in the table at $load, so it cannot be chosen; run scripts/choose-config.sh again"
[[ "$cheapest" == "$chosen" ]] || fail "the cheapest accepted row at $load is $cheapest, not $chosen"
pass
