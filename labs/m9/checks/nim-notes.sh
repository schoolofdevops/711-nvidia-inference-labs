#!/usr/bin/env bash
# The NIM comparison notes exist. Without an NGC key the section cannot run: SKIP, never PASS.
ID=m9-nim-notes
source "$(dirname "$0")/lib.sh"
[[ -n "${NGC_API_KEY:-}" || -f "$NV_LAB/results/m9/nim-notes.md" ]] || skip "no NGC_API_KEY and no notes: the NIM section needs a key"
f="$NV_LAB/results/m9/nim-notes.md"
[[ -f "$f" ]] || fail "no results/m9/nim-notes.md yet"
[[ "$(grep -c '[^[:space:]]' "$f")" -ge 3 ]] || fail "results/m9/nim-notes.md needs at least three lines"
pass
