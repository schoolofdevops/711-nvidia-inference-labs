#!/usr/bin/env bash
# Tests for the module 6 check scripts. No server, no GPU: results are built here, docker is a stub.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/m6/checks/checks.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LABS="$(cd "$HERE/../.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }

ENV='{origin:"learner-run", path:"one-gpu", track:"small", gpu:"NVIDIA L4", pins_sha:"x", seed:711, started_at:"2026-12-28T10:00:00Z", sample_size:20, errors:0}'
fresh() {
  T="$(mktemp -d)"; L="$T/labs"; N="$L/nv-lab"; mkdir -p "$N/results/m6" "$N/decision" "$N/dynamo" "$N/llm" "$T/bin" "$N/traces/m6"
  cp -R "$LABS/nv-lab/dynamo/local" "$N/dynamo/local"; rm -rf "$N/dynamo/local/state" "$N/dynamo/local/__pycache__"
  cp "$LABS/m6/solution/dynamo/local/frontend.sh" "$N/dynamo/local/frontend.sh"
  cp "$LABS/nv-lab/llm/tracks.env" "$N/llm/"; cp "$LABS/nv-lab/pins.env" "$N/pins.env"
  ln -s "$(command -v jq)" "$T/bin/jq"
  for w in first:1111 swap:2222; do
    jq -n --arg w "${w#*:}" '{model:"assistant", choices:[{message:{content:"A parcel carrier moves parcels."}, finish_reason:"stop"}], usage:{completion_tokens:7}, nvext:{worker_id:{prefill_worker_id:($w|tonumber), decode_worker_id:($w|tonumber)}}}' > "$N/results/m6/lab-${w%%:*}-1.json"
  done
  printf '15:18:26.402 INFO  request received\n15:18:26.466 INFO  Selected worker          router_mode=round-robin worker_id=1111\n' > "$N/results/m6/trace-hops.txt"
  jq -n "$ENV + {workers:\"real\"}" > "$N/results/m6/trace-hops.txt.meta.json"
  cp "$LABS/m6/edits/trace.md" "$N/results/m6/trace.md"
  jq -n "$ENV + {workers:\"mock\", router_mode:\"kv\", router_mode_reported:\"kv\", prediction:\"same-worker\", observed:\"same-worker\", matched:true, n:20, prefix_id:\"parcel-policy-abcd1234\",
    worker_ids:[range(0;20)|\"1111\"], control:{router_mode:\"round-robin\", observed:\"alternate\", prefix_id:\"parcel-policy-abcd1234\", worker_ids:[range(0;20)|(if .%2==0 then \"1111\" else \"2222\" end)]}, differs_from_control:true}" > "$N/results/m6/routing.json"
  cp "$LABS/m6/edits/decision-dynamo.md" "$N/decision/dynamo.md"; printf '\nPrediction: matched\n' >> "$N/decision/dynamo.md"
  : > "$T/containers"
  printf '#!/usr/bin/env bash\ncase "$1" in ps) cat "%s/containers" ;; *) exit 9 ;; esac\n' "$T" > "$T/bin/docker"; chmod +x "$T/bin/docker"
}
run() { out="$(env -i PATH="$T/bin:/usr/bin:/bin" NV_LABS="$L" NV_LAB="$N" bash "$HERE/$1" 2>&1)"; rc=$?; }
okcase() { run "$1"; eq "$2 exit" "$rc" 0; eq "$2 line" "$out" "PASS $3"; }
failcase() { run "$1"; eq "$2 exit" "$rc" 1; has "$2 reason" "$out" "^FAIL $3: .*$4"; }
skipcase() { run "$1"; eq "$2 exit" "$rc" 2; has "$2 reason" "$out" "^SKIP $3: .*$4"; }
mutate() { jq "$1" "$2" > "$T/m.json" && mv "$T/m.json" "$2"; }

fresh; okcase frontend-start-file.sh "start file ok" m6-frontend-start-file
fresh; rm "$N/dynamo/local/frontend.sh"; failcase frontend-start-file.sh "start file missing" m6-frontend-start-file "no dynamo/local/frontend.sh yet"
fresh; sed -i.bak 's/--discovery-backend file/--discovery-backend etcd/' "$N/dynamo/local/frontend.sh"; failcase frontend-start-file.sh "start file etcd" m6-frontend-start-file "does not set --discovery-backend file"
fresh; sed -i.bak 's/--http-port 8300/--http-port 8000/' "$N/dynamo/local/frontend.sh"; failcase frontend-start-file.sh "start file port" m6-frontend-start-file "8300"
fresh; sed -i.bak '/--router-mode/d' "$N/dynamo/local/frontend.sh"; failcase frontend-start-file.sh "start file no router mode" m6-frontend-start-file "router-mode"

fresh; okcase first-request.sh "first request ok" m6-first-request
fresh; rm "$N/results/m6/lab-first-1.json"; failcase first-request.sh "first request missing" m6-first-request "no results/m6/lab-first-1.json yet"
fresh; mutate '.model = "other"' "$N/results/m6/lab-first-1.json"; failcase first-request.sh "first request wrong model" m6-first-request "not assistant"
fresh; mutate 'del(.nvext)' "$N/results/m6/lab-first-1.json"; failcase first-request.sh "first request no worker" m6-first-request "no nvext.worker_id"
fresh; rm "$N/results/m6/trace-hops.txt"; failcase first-request.sh "no hops" m6-first-request "trace-hops.txt"
fresh; mutate 'del(.pins_sha)' "$N/results/m6/trace-hops.txt.meta.json"; failcase first-request.sh "hops envelope" m6-first-request "pins_sha"

fresh; okcase swap-request.sh "swap ok" m6-swap-same-client
fresh; cp "$N/results/m6/lab-first-1.json" "$N/results/m6/lab-swap-1.json"; failcase swap-request.sh "swap same worker" m6-swap-same-client "same worker id"
fresh; rm "$N/results/m6/lab-swap-1.json"; failcase swap-request.sh "swap missing" m6-swap-same-client "no results/m6/lab-swap-1.json yet"

fresh; okcase trace-annotated.sh "trace ok" m6-trace-annotated
fresh; rm "$N/results/m6/trace.md"; failcase trace-annotated.sh "trace missing" m6-trace-annotated "no results/m6/trace.md yet"
fresh; sed -i.bak 's/lab-first-1/lab-x/g' "$N/results/m6/trace.md"; failcase trace-annotated.sh "trace no request id" m6-trace-annotated "lab-first-1"
fresh; head -n 8 "$N/results/m6/trace.md" > "$T/t" && mv "$T/t" "$N/results/m6/trace.md"; failcase trace-annotated.sh "trace short" m6-trace-annotated "sections"

fresh; okcase routing.sh "routing ok" m6-routing
fresh; mutate '.prediction = "maybe"' "$N/results/m6/routing.json"; failcase routing.sh "routing bad prediction" m6-routing "must be same-worker"
fresh; mutate '.observed = "alternate"' "$N/results/m6/routing.json"; failcase routing.sh "routing hand edited" m6-routing "do not edit"
fresh; mutate '.router_mode_reported = "round-robin"' "$N/results/m6/routing.json"; failcase routing.sh "routing not kv" m6-routing "not a KV-aware run"
fresh; mutate '.worker_ids |= .[0:4]' "$N/results/m6/routing.json"; failcase routing.sh "routing few requests" m6-routing "only 4 requests"
fresh; mutate '.workers = "real"' "$N/results/m6/routing.json"; failcase routing.sh "routing wrong workers" m6-routing "workers real"
fresh; mutate '.prediction = "alternate" | .matched = false' "$N/results/m6/routing.json"; okcase routing.sh "a wrong prediction is a valid result" m6-routing
fresh; mutate '.matched = false' "$N/results/m6/routing.json"; failcase routing.sh "matched disagrees" m6-routing "matched does not follow"

fresh; okcase routing-control.sh "control ok" m6-routing-control
fresh; mutate 'del(.control)' "$N/results/m6/routing.json"; failcase routing-control.sh "no control" m6-routing-control "no control"
fresh; mutate '.control.router_mode = "kv"' "$N/results/m6/routing.json"; failcase routing-control.sh "control not round robin" m6-routing-control "must be round-robin"
fresh; mutate '.control.prefix_id = "other"' "$N/results/m6/routing.json"; failcase routing-control.sh "control other prefix" m6-routing-control "another prefix"
fresh; mutate '.control.worker_ids = [range(0;20)|"1111"] | .control.observed = "same-worker"' "$N/results/m6/routing.json"; failcase routing-control.sh "control one worker" m6-routing-control "one worker only"
fresh; mutate '.observed = "alternate" | .worker_ids = .control.worker_ids' "$N/results/m6/routing.json"; failcase routing-control.sh "run equals control" m6-routing-control "same as the control"

fresh; okcase decision-dynamo.sh "decision ok" m6-decision-dynamo
fresh; rm "$N/decision/dynamo.md"; failcase decision-dynamo.sh "decision missing" m6-decision-dynamo "no decision/dynamo.md yet"
fresh; sed -i.bak 's/^product: dynamo/product: triton/' "$N/decision/dynamo.md"; failcase decision-dynamo.sh "decision wrong product" m6-decision-dynamo "product: dynamo"
fresh; sed -i.bak 's/^## Module 6/## Module 7/' "$N/decision/dynamo.md"; failcase decision-dynamo.sh "decision no module 6" m6-decision-dynamo "Module 6"
fresh; sed -i.bak 's/^Prediction: matched/Prediction: did not match/' "$N/decision/dynamo.md"; failcase decision-dynamo.sh "decision wrong outcome" m6-decision-dynamo "says"
fresh; sed -i.bak '/^Prediction/d' "$N/decision/dynamo.md"; failcase decision-dynamo.sh "decision no outcome" m6-decision-dynamo "Prediction:"

fresh; okcase containers-stopped.sh "containers stopped" m6-containers-stopped
fresh; echo nv-dynamo-frontend > "$T/containers"; failcase containers-stopped.sh "container left" m6-containers-stopped "nv-dynamo-frontend"

# optional: the worker loss
mkloss() { jq -n "$ENV + {workers:\"mock\", sample_size:25, worker_ids:([range(0;8)|(if .%2==0 then \"1111\" else \"2222\" end)] + [null,null] + [range(0;15)|\"2222\"])}" > "$N/results/m6/loss.json"; cp "$LABS/m6/edits/worker-loss.md" "$N/results/m6/worker-loss.md"; }
fresh; mkloss; okcase worker-loss.sh "loss ok" m6-worker-loss
fresh; mkloss; mutate '.worker_ids |= .[0:10]' "$N/results/m6/loss.json"; failcase worker-loss.sh "loss few" m6-worker-loss "at least 20"
fresh; mkloss; mutate '.worker_ids |= map(if . == "1111" then "2222" else . end)' "$N/results/m6/loss.json"; failcase worker-loss.sh "loss one worker" m6-worker-loss "only one worker"
fresh; mkloss; mutate '.worker_ids |= (.[0:20] + ["1111","2222","1111","2222","1111"])' "$N/results/m6/loss.json"; failcase worker-loss.sh "loss none removed" m6-worker-loss "last five"
fresh; mkloss; rm "$N/results/m6/worker-loss.md"; failcase worker-loss.sh "loss no notes" m6-worker-loss "no results/m6/worker-loss.md"

# optional: the supplied traces wait for the shared batch
fresh; skipcase trace-reading.sh "trace reading waits" m6-trace-reading "waits for the multi-GPU session"
fresh; skipcase split-reading.sh "split reading waits" m6-split-reading "waits for the multi-GPU session"
mktrace() {
  for x in routing-kv routing-round-robin; do jq -n "$ENV + {origin:\"instructor-trace\", path:\"multi-gpu\", workers:\"real\", ttft_ms:[range(0;20)|40.0]}" > "$N/traces/m6/$x.json"; done
  for x in disagg-aggregated:aggregated disagg-split:split; do jq -n --arg t "${x#*:}" "$ENV + {origin:\"instructor-trace\", path:\"multi-gpu\", workers:\"real\", topology:\$t, ttft_ms_median:50, itl_ms_median:12}" > "$N/traces/m6/${x%%:*}.json"; done
  echo "calibration" > "$N/traces/m6/calibration.md"
}
fresh; mktrace; cp "$LABS/m6/edits/trace-reading.md" "$N/results/m6/trace-reading.md"; okcase trace-reading.sh "trace reading ok" m6-trace-reading
fresh; mktrace; failcase trace-reading.sh "trace reading no notes" m6-trace-reading "no results/m6/trace-reading.md"
fresh; mktrace; cp "$LABS/m6/edits/trace-reading.md" "$N/results/m6/trace-reading.md"; mutate '.origin = "learner-run"' "$N/traces/m6/routing-kv.json"; failcase trace-reading.sh "trace reading origin" m6-trace-reading "origin learner-run"
fresh; mktrace; cp "$LABS/m6/edits/split-notes.md" "$N/results/m6/split-notes.md"; okcase split-reading.sh "split reading ok" m6-split-reading
fresh; mktrace; cp "$LABS/m6/edits/split-notes.md" "$N/results/m6/split-notes.md"; mutate 'del(.topology)' "$N/traces/m6/disagg-split.json"; failcase split-reading.sh "split reading no topology" m6-split-reading "topology"

echo "m6 checks: $tests tests, $fails failed"
[[ $fails -eq 0 ]]
