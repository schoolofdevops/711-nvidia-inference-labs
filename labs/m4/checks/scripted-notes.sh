#!/usr/bin/env bash
# results/m4/scripted-notes.md: a few lines on how the scripted pipeline differs from the ensemble.
ID=m4-scripted-notes
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/results/m4/scripted-notes.md"
[[ -s "$f" ]] || fail "no results/m4/scripted-notes.md yet; write the note after reading the scripted pipeline"
has() { grep -Eiq -- "$1" "$f"; }
has 'BLS|business logic scripting' || fail "the note does not mention BLS, the way the scripted model calls the other models"
has 'ensemble' || fail "the note does not compare with the ensemble"
has 'branch|loop|condition|decide|if |skip|retry|control flow' || fail "the note does not say what a script can do that the ensemble's fixed graph cannot (branch, loop, skip a step)"
[[ "$(grep -c '[^[:space:]]' "$f")" -ge 3 ]] || fail "the note should have at least three lines"
pass
