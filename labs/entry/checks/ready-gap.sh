#!/usr/bin/env bash
# Task 2: the answer gives the two moments, names the probe as the cause and a probe on /health as the fix.
ID=entry-ready-gap
ANSWER=ready-gap.md
source "$(dirname "$0")/lib.sh"
need_field ready_at
has '14:12:0[3-9]' "$VALUE" || fail "ready_at: the pod's Ready condition changed within seconds of the status server starting; find the time in rollout-events.txt (you wrote: $VALUE)"
need_field model_ready_at
has '14:13:(2[89]|3[0-9]|4[0-9]|50)' "$VALUE" || fail "model_ready_at: find the line in worker.log where the model is registered, or the first answered request (you wrote: $VALUE)"
need_field cause
has 'tcp|socket|port|9090' "$VALUE" || fail "cause: name the kind of readiness probe the pod uses (see worker-deploy.yaml)"
has 'health|503|model|regist|engine|load' "$VALUE" || fail "cause: say what that probe does not check"
need_field fix
has '/health|httpget|http get|startup ?probe' "$VALUE" || fail "fix: name a probe that stays failing until the model is ready"
need_field evidence
pass
