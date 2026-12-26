#!/usr/bin/env bash
# Optional: the flawed queue delay was measured and repaired, the repair is smaller and better, the diagnosis is written, and
# no fault is left on.
ID=m3-delay-diagnosis
source "$(dirname "$0")/lib.sh"
need jq
[[ -s "$TABLE" ]] || fail "no results/m3/configs.csv yet"
rows="$(table_json "$TABLE")"
for id in flawed-delay flawed-delay-repaired; do
  [[ -n "$(row_field "$rows" "$id" config_id)" ]] || fail "no row named $id in the table yet; measure it with scripts/measure-config.sh --id $id"
done
d1="$(row_field "$rows" flawed-delay max_queue_delay_us)"; d2="$(row_field "$rows" flawed-delay-repaired max_queue_delay_us)"
[[ "$d2" -lt "$d1" ]] || fail "flawed-delay-repaired still has a queue delay of $d2 microseconds, not smaller than flawed-delay's $d1"
p1="$(row_field "$rows" flawed-delay p99_ms)"; p2="$(row_field "$rows" flawed-delay-repaired p99_ms)"
awk -v a="$p1" -v b="$p2" 'BEGIN { exit !(a > b) }' || fail "the p99 of flawed-delay ($p1 ms) is not above the repaired row's ($p2 ms); the long delay should have made the tail worse"
d="$NV_LAB/results/m3/delay-diagnosis.md"
[[ -s "$d" ]] || fail "no results/m3/delay-diagnosis.md yet; write the symptom, the cause and the repair"
[[ "$(grep -c . "$d")" -ge 3 ]] || fail "results/m3/delay-diagnosis.md should have at least three lines"
st="$(bash "$NV_LAB/scripts/fault.sh" status 2>&1)" || fail "scripts/fault.sh status failed: $st"
if printf '%s\n' "$st" | grep -q ': on$'; then fail "a fault is still on; run scripts/fault.sh batcher-long-queue-delay off"; fi
pass
