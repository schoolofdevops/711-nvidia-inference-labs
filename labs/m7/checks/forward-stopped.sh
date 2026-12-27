#!/usr/bin/env bash
# Teardown: no port-forward holds port 8300 and inference-clean holds no graph.
ID=m7-forward-stopped
source "$(dirname "$0")/lib.sh"
need pgrep
pgrep -f 'kubectl.*port-forward.*8300:' > /dev/null && fail "a port-forward on 8300 is still running: bash dynamo/k8s/forward.sh stop"
if command -v kubectl > /dev/null && kubectl --request-timeout=15s get nodes > /dev/null 2>&1; then
  [[ -z "$(kubectl get dynamographdeployments.nvidia.com -n inference-clean --no-headers 2> /dev/null)" ]] || fail "inference-clean still holds a graph"
fi
pass
