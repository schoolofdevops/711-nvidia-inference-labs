#!/usr/bin/env bash
# The ownership worksheet has at least five table rows with every cell filled.
ID=m9-ownership
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/decision/ownership.md"
[[ -f "$f" ]] || fail "no decision/ownership.md yet"
n="$(awk -F'|' '/^\|/ && $0 !~ /^\|[ :-]+\|/ { ok = 1; for (i = 2; i < NF; i++) { c = $i; gsub(/[ \t]/, "", c); if (c == "") ok = 0 } if (ok) k++ } END { print k + 0 }' "$f")"
[[ "$n" -ge 6 ]] || fail "the worksheet has $((n > 0 ? n - 1 : 0)) filled rows besides the header; it needs at least five"
pass
