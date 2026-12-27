#!/usr/bin/env bash
# decision/dynamo.md has a dated Module 8 paragraph with the rejection criterion as a sentence, and names results/m8/goodput.json
# (module 8 appends its paragraph; module 9 moves the path into the front matter when it finishes the record).
ID=m8-decision-dynamo
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/decision/dynamo.md"; [[ -f "$f" ]] || fail "no decision/dynamo.md yet"
/usr/bin/grep -Eq '^## Module 8' "$f" || fail "no heading that starts with: ## Module 8"
/usr/bin/grep -Eq 'results/m8/goodput.json' "$f" || fail "decision/dynamo.md does not name results/m8/goodput.json: the Module 8 paragraph cites it"
sec="$(awk '/^## Module 8/ {on=1; next} /^## / {on=0} on' "$f")"
echo "$sec" | /usr/bin/grep -Eq '^Date: *[0-9]{4}-[0-9]{2}-[0-9]{2}' || fail "the Module 8 paragraph needs a line: Date: YYYY-MM-DD"
echo "$sec" | /usr/bin/grep -Eq '^Rejection criterion: Reject the planner when[ ,].{20,}' || fail "the Module 8 paragraph needs a line: Rejection criterion: Reject the planner when ... (one measurable condition)"
pass
