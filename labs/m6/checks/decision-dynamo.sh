#!/usr/bin/env bash
# decision/dynamo.md has its front matter, a Module 6 section and the outcome of the prediction.
ID=m6-decision-dynamo
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/decision/dynamo.md"
[[ -f "$f" ]] || fail "no decision/dynamo.md yet"
head_block="$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } NR > 1 { print }' "$f")"
[[ -n "$head_block" ]] || fail "decision/dynamo.md has no front matter between two --- lines"
printf '%s\n' "$head_block" | /usr/bin/grep -q '^product: dynamo$' || fail "the front matter needs the line: product: dynamo"
printf '%s\n' "$head_block" | /usr/bin/grep -Eq '^decision: (pending|adopt|adopt-in-part|stay)$' || fail "the front matter needs decision: pending (or adopt, adopt-in-part, stay)"
for m in $(printf '%s\n' "$head_block" | sed -n 's/^  - //p'); do
  [[ -f "$NV_LAB/$m" ]] || fail "the front matter lists $m, which does not exist"
done
printf '%s\n' "$head_block" | /usr/bin/grep -q 'results/m6/routing.json' || fail "the measurements must list results/m6/routing.json"
/usr/bin/grep -Eq '^## Module 6' "$f" || fail "decision/dynamo.md has no heading that starts with: ## Module 6"
r="$NV_LAB/results/m6/routing.json"
[[ -f "$r" ]] || fail "no results/m6/routing.json to take the outcome from"
if [[ "$(jq -r .matched "$r")" == true ]]; then want="Prediction: matched"; else want="Prediction: did not match"; fi
line="$(/usr/bin/grep -E '^Prediction: ' "$f" | tail -n 1)"
[[ -n "$line" ]] || fail "decision/dynamo.md has no line that starts with: Prediction:"
[[ "$line" == "$want" ]] || fail "the record says [$line] but results/m6/routing.json says [$want]"
pass
