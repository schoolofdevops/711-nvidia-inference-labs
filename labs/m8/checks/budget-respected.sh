#!/usr/bin/env bash
# the timeline never uses more GPUs than planner.max_num_gpus.
ID=m8-budget-respected
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/results/m8/planner-timeline.csv"; [[ -s "$f" ]] || fail "no results/m8/planner-timeline.csv yet"
g="$(cfgval max_num_gpus)"; [[ "$g" =~ ^[0-9]+$ ]] || fail "no planner.max_num_gpus in dynamo/k8s/planner.yaml"
awk -F, -v g="$g" 'NR>1 && $2+$3 > g { bad=1 } END { exit bad }' "$f" || fail "a timeline row uses more than $g GPUs: the timeline and the config are from different runs"
pass
