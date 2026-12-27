#!/usr/bin/env bash
# dynamo/k8s/graph.yaml describes assistant-graph: a frontend, two mock workers, the pinned image, a migration setting.
ID=m7-graph-file
source "$(dirname "$0")/lib.sh"
g="$NV_LAB/dynamo/k8s/graph.yaml"
[[ -f "$g" ]] || fail "no dynamo/k8s/graph.yaml yet"
grep -q '^kind: DynamoGraphDeployment' "$g" || fail "graph.yaml is not a DynamoGraphDeployment"
grep -q 'name: assistant-graph' "$g" || fail "the graph is not named assistant-graph"
grep -q 'DYN_MIGRATION_LIMIT' "$g" || fail "graph.yaml does not set DYN_MIGRATION_LIMIT on the frontend"
grep -q 'replicas: 2' "$g" || fail "the decode component does not have replicas: 2"
grep -q 'dynamo.mocker' "$g" || fail "the workers do not run dynamo.mocker"
pin="$(source "$NV_LAB/pins.env" > /dev/null 2>&1; printf '%s' "$DYNAMO_PLANNER_IMAGE")"
[[ -n "$pin" ]] && grep -qF "$pin" "$g" || fail "graph.yaml does not use the DYNAMO_PLANNER_IMAGE of pins.env"
pass
