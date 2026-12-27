#!/usr/bin/env bash
# Tests for the module 7 check scripts. No cluster, no GPU: results are built here, kubectl is a stub.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/m7/checks/checks.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LABS="$(cd "$HERE/../.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }
ENV='{origin:"learner-run", path:"cpu", track:"small", workers:"mock", gpu:"none", pins_sha:"x", seed:null, started_at:"2026-12-28T10:00:00Z", sample_size:1, errors:0}'
SOFF='{mode:"off",status:200,error:null,n_content_chunks:203,expected_tokens:1500,finish_reason:null,done_seen:true,workers_in_order:["1"]}'
SON='{mode:"on",status:200,error:null,n_content_chunks:1495,expected_tokens:1500,finish_reason:"length",done_seen:true,workers_in_order:["1","2"]}'
mklog() { # <file> <summary json filter>
  printf '# started\n+ 0.1s chunk 1 worker=1 content="a" finish=None\nSUMMARY %s\n' "$(jq -nc "$2")" > "$1"
  jq -n "$ENV + {summary: ($2)}" > "$1.meta.json"
}
fresh() {
  T="$(mktemp -d)"; L="$T/labs"; N="$L/nv-lab"; mkdir -p "$N/results/m7" "$N/dynamo/k8s" "$N/traces/m7" "$T/bin"
  cp "$LABS/nv-lab/pins.env" "$N/pins.env"; cp "$LABS/m7/solution/dynamo/k8s/graph.yaml" "$N/dynamo/k8s/graph.yaml"
  ln -s "$(command -v jq)" "$T/bin/jq"
  mklog "$N/results/m7/client-migration-off.log" "$SOFF"; mklog "$N/results/m7/client-migration-on.log" "$SON"
  mklog "$N/results/m7/client-structured-output.log" "$SON"
  echo x > "$N/results/m7/killed-pod-off.txt"; cp "$N/results/m7/killed-pod-off.txt" "$N/results/m7/killed-pod-on.txt"; cp "$N/results/m7/killed-pod-off.txt" "$N/results/m7/killed-pod-structured.txt"
  printf 'NAME\ndynamographdeployment.nvidia.com/assistant-graph\ndynamocomponentdeployment.nvidia.com/x\ndeployment.apps/x\nreplicaset.apps/x\npod/a\npod/b\npod/c\nservice/s\n' > "$N/results/m7/resources.txt"
  jq -n '{model:"assistant", choices:[{message:{content:"hi"}}], nvext:{worker_id:{decode_worker_id:5}}}' > "$N/results/m7/first.json"
  cp "$N/results/m7/first.json" "$N/results/m7/clean.json"; cp "$N/results/m7/first.json" "$N/results/m7/real.json"
  echo '{"pull_s":10,"load_s":20,"warmup_s":3}' > "$N/traces/m7/cold-start.json"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$T/bin/kubectl"; chmod +x "$T/bin/kubectl"   # a cluster that does not answer
}
run() { out="$(env -i PATH="$T/bin:/usr/bin:/bin" NV_LABS="$L" NV_LAB="$N" bash "$HERE/$1" 2>&1)"; rc=$?; }
okcase() { run "$1"; eq "$2 exit" "$rc" 0; eq "$2 line" "$out" "PASS $3"; }
failcase() { run "$1"; eq "$2 exit" "$rc" 1; has "$2 reason" "$out" "^FAIL $3: .*$4"; }
skipcase() { run "$1"; eq "$2 exit" "$rc" 2; has "$2 reason" "$out" "^SKIP $3: .*$4"; }
mutate() { jq "$1" "$2" > "$T/m.json" && mv "$T/m.json" "$2"; }

fresh; okcase graph-file.sh "graph ok" m7-graph-file
fresh; rm "$N/dynamo/k8s/graph.yaml"; failcase graph-file.sh "graph missing" m7-graph-file "no dynamo/k8s/graph.yaml"
fresh; sed -i.bak 's/replicas: 2/replicas: 1/' "$N/dynamo/k8s/graph.yaml"; failcase graph-file.sh "graph replicas" m7-graph-file "replicas: 2"
fresh; sed -i.bak 's/DYN_MIGRATION_LIMIT/OTHER/' "$N/dynamo/k8s/graph.yaml"; failcase graph-file.sh "graph no limit" m7-graph-file "DYN_MIGRATION_LIMIT"
fresh; sed -i.bak 's/@sha256:[0-9a-f]*/:1.8.0/' "$N/dynamo/k8s/graph.yaml"; failcase graph-file.sh "graph unpinned" m7-graph-file "pins.env"

fresh; okcase resources.sh "resources ok" m7-resources
fresh; sed -i.bak '/replicaset/d' "$N/results/m7/resources.txt"; failcase resources.sh "resources no replicaset" m7-resources "replicaset"
fresh; rm "$N/results/m7/resources.txt"; failcase resources.sh "resources missing" m7-resources "no results/m7/resources.txt"

fresh; okcase first-request.sh "first ok" m7-first-request
fresh; mutate 'del(.nvext)' "$N/results/m7/first.json"; failcase first-request.sh "first no worker" m7-first-request "nvext.worker_id"

fresh; okcase migration-off.sh "off ok" m7-migration-off
fresh; mklog "$N/results/m7/client-migration-off.log" "$SON"; failcase migration-off.sh "off completed" m7-migration-off "not cut short"
fresh; sed -i.bak '/^SUMMARY/d' "$N/results/m7/client-migration-off.log"; failcase migration-off.sh "off no summary" m7-migration-off "no SUMMARY"
fresh; rm "$N/results/m7/client-migration-off.log.meta.json"; failcase migration-off.sh "off no envelope" m7-migration-off "meta.json"
fresh; rm "$N/results/m7/killed-pod-off.txt"; failcase migration-off.sh "off no kill" m7-migration-off "lose-worker"

fresh; okcase migration-on.sh "on ok" m7-migration-on
fresh; mklog "$N/results/m7/client-migration-on.log" "$SOFF"; failcase migration-on.sh "on cut" m7-migration-on "did not complete"
fresh; mklog "$N/results/m7/client-migration-on.log" "$SON | .workers_in_order = [\"1\"]"; failcase migration-on.sh "on one worker" m7-migration-on "did not complete"

fresh; okcase migration-changes-outcome.sh "outcome ok" m7-migration-changes-outcome
fresh; cp "$N/results/m7/client-migration-on.log" "$N/results/m7/client-migration-off.log"; failcase migration-changes-outcome.sh "outcome same" m7-migration-changes-outcome "more chunks"
fresh; mklog "$N/results/m7/client-migration-off.log" "$SOFF | .finish_reason = \"stop\""; failcase migration-changes-outcome.sh "outcome off finished" m7-migration-changes-outcome "finish reason"
fresh; rm "$N/results/m7/client-migration-on.log"; failcase migration-changes-outcome.sh "outcome on missing" m7-migration-changes-outcome "no results/m7/client-migration-on.log"

fresh; skipcase cluster-ready.sh "cluster none" m7-cluster-ready "does not reach"
fresh; skipcase recreate-clean.sh "recreate none" m7-recreate-clean "does not reach"
fresh; okcase structured-output-log.sh "structured ok" m7-structured-output-log
fresh; rm "$N/results/m7/client-structured-output.log"; skipcase structured-output-log.sh "structured none" m7-structured-output-log "optional"
fresh; okcase real-worker.sh "real ok" m7-real-worker
fresh; rm "$N/results/m7/real.json"; skipcase real-worker.sh "real none" m7-real-worker "optional"
fresh; okcase cold-start-reading.sh "cold ok" m7-cold-start-reading
fresh; rm "$N/traces/m7/cold-start.json"; skipcase cold-start-reading.sh "cold none" m7-cold-start-reading "not supplied"
fresh; echo '{"pull_s":1}' > "$N/traces/m7/cold-start.json"; failcase cold-start-reading.sh "cold partial" m7-cold-start-reading "lacks"

printf '%d tests, %d failed\n' "$tests" "$fails"; [[ $fails -eq 0 ]]
