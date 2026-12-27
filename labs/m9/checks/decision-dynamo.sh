#!/usr/bin/env bash
# decision/dynamo.md is finished: right product, a decision from the enum, listed measurements.
ID=m9-decision-dynamo
source "$(dirname "$0")/lib.sh"
decision_ok dynamo
grep -Eq '^## Module 9' "$NV_LAB/decision/dynamo.md" || fail "decision/dynamo.md has no appended heading that starts with: ## Module 9"
grep -Eq '^## Module [6-8]' "$NV_LAB/decision/dynamo.md" || fail "the earlier Module 6 to 8 paragraphs are gone: append to decision/dynamo.md, never replace it"
pass
