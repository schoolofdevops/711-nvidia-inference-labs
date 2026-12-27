#!/usr/bin/env bash
# dynamo/k8s/forward.sh: reach the graph's frontend at localhost:8300, the same address as on one machine.
#
#   bash dynamo/k8s/forward.sh start <namespace>    port-forward the frontend Service and wait until /live answers
#   bash dynamo/k8s/forward.sh stop                 end the port-forward
#
# A port-forward is tied to the pod the Service picked when it started. After the frontend pod is replaced (a new
# DYN_MIGRATION_LIMIT, a deleted graph) start it again.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
STATE="$HERE/state"; PIDF="$STATE/forward.pid"; SVC="${DYN_FRONTEND_SVC:-assistant-graph-frontend}"
stop() {
  [[ -f "$PIDF" ]] && kill "$(cat "$PIDF")" 2> /dev/null; rm -f "$PIDF"
  pkill -f 'kubectl.*port-forward.*8300:' 2> /dev/null; return 0
}
case "${1:-}" in
  stop) stop; echo "port-forward stopped" ;;
  start)
    ns="${2:-}"; [[ -n "$ns" ]] || { echo "usage: forward.sh start <namespace>" >&2; exit 2; }
    stop; mkdir -p "$STATE"
    port="$(kubectl get svc "$SVC" -n "$ns" -o jsonpath='{.spec.ports[0].port}' 2> /dev/null)"
    [[ -n "$port" ]] || { echo "no Service $SVC in namespace $ns: apply the graph first"; exit 1; }
    nohup kubectl port-forward -n "$ns" "svc/$SVC" "8300:$port" > "$STATE/forward.log" 2>&1 &
    echo $! > "$PIDF"
    for _ in $(seq 1 30); do
      curl -fsS -o /dev/null --max-time 3 http://localhost:8300/live 2> /dev/null && { echo "the frontend of $ns answers on localhost:8300"; exit 0; }
      sleep 2
    done
    echo "no answer on localhost:8300 after 60 s"; cat "$STATE/forward.log"; exit 1 ;;
  *) echo "usage: forward.sh start <namespace> | stop" >&2; exit 2 ;;
esac
