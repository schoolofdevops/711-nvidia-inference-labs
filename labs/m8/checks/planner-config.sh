#!/usr/bin/env bash
# dynamo/k8s/planner.yaml: latency-target mode, targets, a budget above the start, and a reason line above every planner and evaluation setting.
ID=m8-planner-config
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/dynamo/k8s/planner.yaml"; [[ -f "$f" ]] || fail "no dynamo/k8s/planner.yaml yet"
/usr/bin/grep -Eq '^  policy: enabled' "$f" || fail "planner.policy is not enabled"
/usr/bin/grep -Eq '^  target: sla' "$f" || fail "planner.target is not sla: in any other mode the latency targets are ignored"
/usr/bin/grep -Eq 'sla: *\{ttft_ms: *[0-9.]+, *itl_ms: *[0-9.]+\}' "$f" || fail "evaluation.sla needs ttft_ms and itl_ms"
g="$(cfgval max_num_gpus)"; [[ "$g" =~ ^[0-9]+$ ]] || fail "planner.max_num_gpus is missing"
start="$(/usr/bin/grep -o 'replicas: [0-9]*' "$f" | head -n 2 | awk '{s+=$2} END{print s}')"
[[ "$g" -gt "$start" ]] || fail "max_num_gpus ($g) is not above the $start GPUs the pool starts with: the planner could never add a worker"
# a reason line (a # comment) must sit directly above every setting under planner: and evaluation:
bad="$(awk '/^(planner|evaluation):/ {inb=1; prev="#"; next} /^[a-z]/ {inb=0} inb && /^  [a-z_]+:/ { if (prev !~ /^ *#/) print $1 } {prev=$0}' "$f")"
[[ -z "$bad" ]] || fail "no reason comment on the line above: $(echo $bad | tr '\n' ' ')"
pass
