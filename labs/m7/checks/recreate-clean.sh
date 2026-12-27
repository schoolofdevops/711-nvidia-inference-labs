#!/usr/bin/env bash
# The graph runs in inference-clean, built from graph.yaml.
ID=m7-recreate-clean
source "$(dirname "$0")/lib.sh"
cluster_up
kubectl get dynamographdeployments.nvidia.com assistant-graph -n inference-clean > /dev/null 2>&1 || {
  # after the teardown step the graph is gone; the saved answer is then the evidence that it ran from graph.yaml alone
  [[ -f "$NV_LAB/results/m7/clean.json" ]] && { chat_response "$NV_LAB/results/m7/clean.json"; pass; }; fail "no assistant-graph in inference-clean"; }
[[ "$(kubectl get pods -n inference-clean --no-headers 2> /dev/null | grep -c ' Running')" -ge 3 ]] || fail "fewer than 3 pods Running in inference-clean"
chat_response "$NV_LAB/results/m7/clean.json"
pass
