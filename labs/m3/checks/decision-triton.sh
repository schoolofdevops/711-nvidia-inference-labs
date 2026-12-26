#!/usr/bin/env bash
# decision/triton.md is started: front matter with product triton, a decision that is one of the three verdicts, and a list
# of measurement files that exist and carry an origin and a path (including the table); and a dated paragraph for module 3.
ID=m3-decision-triton
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/decision/triton.md"
[[ -s "$f" ]] || fail "no decision/triton.md yet; write the first decision record for Triton"
[[ "$(sed -n 1p "$f")" == "---" ]] || fail "decision/triton.md must start with front matter between two lines of ---"
end="$(awk 'NR > 1 && $0 == "---" { print NR; exit }' "$f")"
[[ -n "$end" ]] || fail "the front matter of decision/triton.md has no closing ---"
front="$(sed -n "2,$((end - 1))p" "$f")"
body="$(sed -n "$((end + 1)),\$p" "$f")"
product="$(sed -n 's/^product:[[:space:]]*//p' <<<"$front" | head -n 1 | tr -d '\r ')"
[[ "$product" == triton ]] || fail "front matter should say product: triton (it says \"$product\")"
decision="$(sed -n 's/^decision:[[:space:]]*//p' <<<"$front" | head -n 1 | tr -d '\r ')"
case "$decision" in adopt|adopt-in-part|stay) ;; *) fail "decision must be adopt, adopt-in-part or stay (it says \"$decision\")" ;; esac
[[ "$(grep -c . <<<"$body")" -ge 3 ]] || fail "the record needs at least three lines under the front matter"
grep -Eq '[0-9]{4}-[0-9]{2}-[0-9]{2}' <<<"$body" || fail "the paragraph for module 3 must be dated (YYYY-MM-DD)"
grep -qi 'module 3' <<<"$body" || fail "the record has no paragraph for module 3 (a heading or a line that says module 3)"
meas="$(awk '/^measurements:/ { on = 1; next } on && /^[[:space:]]*-[[:space:]]/ { sub(/^[[:space:]]*-[[:space:]]*/, ""); print; next } on { exit }' <<<"$front" | tr -d '\r')"
grep -qx 'results/m3/configs.csv' <<<"$meas" || fail "measurements must include results/m3/configs.csv"
while IFS= read -r p; do
  [[ -z "$p" ]] && continue
  [[ -e "$NV_LAB/$p" ]] || fail "$p does not exist, but decision/triton.md lists it as a measurement"
  case "$p" in
    *.json) src="$NV_LAB/$p" ;;
    *) src="$NV_LAB/$p.meta.json" ;;
  esac
  if [[ ! -s "$src" ]] || ! jq -e 'has("origin") and has("path")' "$src" > /dev/null 2>&1; then
    fail "$p does not carry an origin and a path (expected in ${src#"$NV_LAB"/})"
  fi
done <<<"$meas"
pass
