#!/usr/bin/env bash
# results/m7/resources.txt lists what the operator created.
ID=m7-resources
source "$(dirname "$0")/lib.sh"
r="$NV_LAB/results/m7/resources.txt"
[[ -f "$r" ]] || fail "no results/m7/resources.txt yet"
for k in dynamographdeployment dynamocomponentdeployment deployment.apps replicaset.apps pod/ service/ assistant-graph; do
  grep -q "$k" "$r" || fail "results/m7/resources.txt does not mention $k (rerun the command that builds it)"
done
[[ "$(grep -c 'pod/' "$r")" -ge 3 ]] || fail "results/m7/resources.txt lists fewer than 3 pods"
pass
