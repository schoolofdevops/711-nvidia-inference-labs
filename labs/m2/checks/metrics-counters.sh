#!/usr/bin/env bash
# Optional: two scrapes of the metrics address around a batch of requests, with the counters that moved.
ID=m2-metrics-counters
source "$(dirname "$0")/lib.sh"
b="$NV_LAB/results/m2/metrics-before.txt"; a="$NV_LAB/results/m2/metrics-after.txt"; c="$NV_LAB/results/m2/counters.md"
[[ -s "$b" ]] || fail "no results/m2/metrics-before.txt yet; scrape the metrics address before you send the requests"
[[ -s "$a" ]] || fail "no results/m2/metrics-after.txt yet; scrape the metrics address after you send the requests"
val() { # the sum of a counter's series for delay_classifier; fails when the scrape has none
  local lines; lines="$(grep -E "^$2\{[^}]*model=\"delay_classifier\"" "$1")" || return 1
  printf '%s\n' "$lines" | awk '{s += $NF} END {printf "%s", s}'
}
for metric in nv_inference_request_success nv_inference_count; do
  x="$(val "$b" "$metric")" && y="$(val "$a" "$metric")" || fail "$metric of delay_classifier is not in one of the scrapes"
  awk -v x="$x" -v y="$y" 'BEGIN { exit !(y > x) }' || fail "$metric did not go up between the scrapes ($x then $y); were the requests sent in between?"
done
[[ -s "$c" && "$(grep -c . "$c")" -ge 2 ]] || fail "results/m2/counters.md should have at least two lines: what moved and what did not"
pass
