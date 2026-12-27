#!/usr/bin/env bash
# The cluster, the Dynamo operator and the two namespaces are there (Setup pages).
ID=m7-cluster-ready
source "$(dirname "$0")/lib.sh"
cluster_up
out="$(bash "$NV_LAB/dynamo/k8s/cluster-check.sh" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] || fail "$(grep '^FAIL' <<<"$out" | head -n 1 | sed 's/^FAIL //')"
pass
