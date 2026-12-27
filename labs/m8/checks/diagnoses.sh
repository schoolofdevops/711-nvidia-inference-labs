#!/usr/bin/env bash
# results/m8/diagnoses.md explains both flawed runs and names the setting that caused each.
ID=m8-diagnoses
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/results/m8/diagnoses.md"; [[ -f "$f" ]] || fail "no results/m8/diagnoses.md yet"
sec() { awk -v h="$1" 'tolower($0) ~ "^## " h {on=1; next} /^## / {on=0} on' "$f"; }
s1="$(sec 'flawed run 1')"; s2="$(sec 'flawed run 2')"
[[ -n "$s1" && -n "$s2" ]] || fail "the file needs two headings: ## Flawed run 1 and ## Flawed run 2"
[[ "$(echo "$s1" | /usr/bin/grep -c '[^[:space:]]')" -ge 3 && "$(echo "$s2" | /usr/bin/grep -c '[^[:space:]]')" -ge 3 ]] || fail "each section needs at least three lines of explanation"
echo "$s1" | /usr/bin/grep -q 'target' || fail "run 1: name the setting that made the targets do nothing (a planner setting)"
echo "$s2" | /usr/bin/grep -q 'max_num_gpus' || fail "run 2: name the setting that ran out"
pass
