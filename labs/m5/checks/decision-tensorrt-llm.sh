#!/usr/bin/env bash
# decision/tensorrt-llm.md has its front matter, a Module 5 section, and the verdict of results/m5/comparison.json.
ID=m5-decision-tensorrt-llm
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/decision/tensorrt-llm.md"
[[ -f "$f" ]] || fail "no decision/tensorrt-llm.md yet"
head_block="$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } NR > 1 { print }' "$f")"
[[ -n "$head_block" ]] || fail "decision/tensorrt-llm.md has no front matter between two --- lines"
printf '%s\n' "$head_block" | /usr/bin/grep -q '^product: tensorrt-llm$' || fail "the front matter needs the line: product: tensorrt-llm"
printf '%s\n' "$head_block" | /usr/bin/grep -Eq '^decision: (pending|adopt|adopt-in-part|stay)$' || fail "the front matter needs decision: pending (or adopt, adopt-in-part, stay)"
for m in $(printf '%s\n' "$head_block" | sed -n 's/^  - //p'); do
  [[ -f "$NV_LAB/$m" ]] || fail "the front matter lists $m, which does not exist"
done
printf '%s\n' "$head_block" | /usr/bin/grep -q 'results/m5/comparison.json' || fail "the measurements must list results/m5/comparison.json"
/usr/bin/grep -Eq '^## Module 5' "$f" || fail "decision/tensorrt-llm.md has no heading that starts with: ## Module 5"
c="$NV_LAB/results/m5/comparison.json"
[[ -f "$c" ]] || fail "no results/m5/comparison.json to take the verdict from"
want="$(jq -r .verdict "$c")"
line="$(/usr/bin/grep -E '^Verdict: ' "$f" | tail -n 1)"
[[ -n "$line" ]] || fail "decision/tensorrt-llm.md has no line that starts with: Verdict:"
[[ "$line" == "Verdict: $want" ]] || fail "the record says [$line] but results/m5/comparison.json says $want"
pass
