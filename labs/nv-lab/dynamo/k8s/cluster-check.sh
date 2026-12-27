#!/usr/bin/env bash
# dynamo/k8s/cluster-check.sh: is the cluster the Setup page builds there, with the Dynamo operator running?
# Prints one line per thing and a last line `cluster: READY` or `cluster: NOT READY`. Exit 0 ready, 1 something is missing,
# 2 kubectl is not installed or does not reach a cluster.
set -uo pipefail
command -v kubectl > /dev/null || { echo "cluster: kubectl is not installed (Setup page, install the tools)"; exit 2; }
kubectl --request-timeout=15s get nodes > /dev/null 2>&1 || { echo "cluster: kubectl does not reach a cluster (Setup page: create the cluster; is KUBECONFIG set?)"; exit 2; }
bad=0
no() { echo "FAIL $*"; bad=1; }
kubectl get nodes --no-headers 2> /dev/null | awk '{print $2}' | grep -qx Ready && echo "ok   a node is Ready" || no "no node is Ready"
kubectl get crd dynamographdeployments.nvidia.com > /dev/null 2>&1 && echo "ok   the DynamoGraphDeployment CRD is installed" || no "no DynamoGraphDeployment CRD: install the dynamo-platform chart (Setup page)"
op="$(kubectl get pods -n dynamo-system --no-headers 2> /dev/null | grep -c 'operator.*Running')"
[[ "$op" -ge 1 ]] && echo "ok   the Dynamo operator pod is Running in dynamo-system" || no "no running operator pod in dynamo-system (Setup page)"
for ns in inference inference-clean; do
  kubectl get ns "$ns" > /dev/null 2>&1 && echo "ok   namespace $ns exists" || no "namespace $ns is missing (Setup page: kubectl create namespace $ns)"
done
if [[ $bad -eq 0 ]]; then echo "cluster: READY"; else echo "cluster: NOT READY"; exit 1; fi
