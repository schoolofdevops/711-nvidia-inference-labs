#!/usr/bin/env bash
# dynamo/k8s/lose-worker.sh: the second terminal of module 7. Wait until the stream's first chunk has arrived, find the worker
# pod that is serving it, and delete that pod with no grace period (the node loses a worker with output already sent).
#
#   bash dynamo/k8s/lose-worker.sh <off|on|structured> [namespace]
#
# Identification: the stream's first chunk carries the worker id (nvext). The pod whose log mentions that id, as a decimal or
# as hex, is the one serving. If no log names it, the pod with the most log lines in the last 6 seconds is taken; if that fails
# too, the first worker pod. The evidence is saved to results/m7/killed-pod-<mode>.txt.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/../.." && pwd)}"
mode="${1:-}"; ns="${2:-inference}"
[[ "$mode" == off || "$mode" == on || "$mode" == structured ]] || { echo "usage: lose-worker.sh <off|on|structured> [namespace]" >&2; exit 2; }
marker="$NV_LAB/results/m7/first-chunk-$mode.json"; ev="$NV_LAB/results/m7/killed-pod-$mode.txt"
mkdir -p "$NV_LAB/results/m7"; : > "$ev"
t=0; until [[ -s "$marker" ]]; do sleep 0.5; t=$((t + 1)); [[ $t -gt 240 ]] && { echo "no first chunk within 120 s: is the stream running in the other terminal?"; exit 1; }; done
sleep 2
w="$(jq -r '.worker // empty' "$marker")"; echo "first chunk from worker $w" | tee -a "$ev"
pods="$(kubectl get pods -n "$ns" -o name | grep -vi frontend)"
best=""; bestn=0; how=""
if [[ -n "$w" ]]; then
  wx="$(printf '%x' "$w" 2> /dev/null || echo "$w")"
  for p in $pods; do
    n="$(kubectl logs "$p" -n "$ns" --tail=-1 2> /dev/null | grep -cE "$w|$wx")"; echo "$p mentions the worker id: $n" >> "$ev"
    [[ $n -gt $bestn ]] && { best="$p"; bestn=$n; how="the worker id is in the pod's log"; }
  done
fi
if [[ -z "$best" ]]; then
  for p in $pods; do
    n="$(kubectl logs "$p" -n "$ns" --since=6s 2> /dev/null | wc -l | tr -d ' ')"; echo "$p log lines in the last 6 s: $n" >> "$ev"
    [[ $n -gt $bestn ]] && { best="$p"; bestn=$n; how="most log lines in the last 6 s"; }
  done
fi
[[ -n "$best" ]] || { best="$(echo "$pods" | head -1)"; how="NOT identified: the first worker pod"; }
echo "serving pod: $best ($how)" | tee -a "$ev"
echo "+ kubectl delete $best --grace-period=0 --force --wait=false" | tee -a "$ev"
kubectl delete "$best" -n "$ns" --grace-period=0 --force --wait=false 2>&1 | tee -a "$ev"
