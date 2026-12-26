#!/usr/bin/env bash
# Tests for the module 2 check scripts. No Triton and no GPU: the files are built from the supplied solution and
# from lines the probe batch recorded, docker is a stub.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/m2/checks/checks.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LABS="$(cd "$HERE/../.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }

# fresh: a nv-lab folder at the end of the lab: the solution's models, a stand-in encoder file, the supplied data,
# the result files the lab leaves, and a docker stub.
fresh() {
  T="$(mktemp -d)"; L="$T/labs"; N="$L/nv-lab"; mkdir -p "$N/models" "$N/data" "$N/results/m2" "$N/scripts" "$T/bin"
  cp -R "$LABS/m2/solution/models/." "$N/models/"
  mkdir -p "$N/models/embedder_onnx/1"; echo "stand-in encoder file" > "$N/models/embedder_onnx/1/model.onnx"
  cp -R "$LABS/nv-lab/data/classifier" "$N/data/classifier"
  cp "$LABS/nv-lab/scripts/known-predictions.sh" "$LABS/nv-lab/scripts/fault.sh" "$N/scripts/"
  mkdir -p "$L/m2/faults"; cp -R "$LABS/m2/faults/." "$L/m2/faults/"
  echo "TRITON_IMAGE=example.test/triton@sha256:aaa" > "$N/pins.env"
  ln -s "$(command -v jq)" "$T/bin/jq"
  # a right answer for the 20 known inputs, compared by the supplied script
  jq -c '{model_name:"delay_classifier",model_version:"1",outputs:[{name:"output__0",datatype:"FP32",shape:[20],data:.expected}]}' \
    "$N/data/classifier/known_inputs.json" > "$N/results/m2/answer.json"
  (cd "$N" && NV_LAB="$N" bash scripts/known-predictions.sh > /dev/null)
  # an embedding file: 3 unit vectors of width 384
  jq -n '{origin:"learner-run",path:"cpu",gpu:"none",pins_sha:"x",seed:null,started_at:"2026-12-25T10:00:00Z",sample_size:3,errors:0,
          model:"embedder_onnx",width:384,sentences:["a","b","c"],token_lengths:[1,1,1],norms:[1,1,1],batch_max_abs_diff:0,
          vectors:[range(0;3) | [1] + [range(0;383) | 0]]}' > "$N/results/m2/embedding.json"
  cat > "$N/results/m2/lifecycle.log" <<'EOS'
I1225 10:00:01.100000 1 model_lifecycle.cc:478] "loading: delay_classifier:1"
I1225 10:00:01.110000 1 model_lifecycle.cc:854] "successfully loaded 'delay_classifier'"
I1225 10:00:02.100000 1 model_lifecycle.cc:478] "loading: embedder_onnx:1"
I1225 10:00:02.900000 1 model_lifecycle.cc:854] "successfully loaded 'embedder_onnx'"
I1225 10:05:00.100000 1 model_lifecycle.cc:641] "successfully unloaded 'delay_classifier' version 1"
I1225 10:05:00.200000 1 model_lifecycle.cc:641] "successfully unloaded 'embedder_onnx' version 1"
I1225 10:06:00.100000 1 model_lifecycle.cc:854] "successfully loaded 'delay_classifier'"
I1225 10:06:00.200000 1 model_lifecycle.cc:794] "failed to load 'embedder_onnx'"
E1225 10:06:00.300000 1 model_lifecycle.cc:659] "failed to load 'embedder_onnx' version 1: Invalid argument: model 'embedder_onnx', tensor 'input_ids': the model expects 2 dimensions"
I1225 10:08:00.100000 1 model_lifecycle.cc:641] "successfully unloaded 'delay_classifier' version 1"
I1225 10:08:01.100000 1 model_lifecycle.cc:854] "successfully loaded 'delay_classifier'"
I1225 10:08:01.900000 1 model_lifecycle.cc:854] "successfully loaded 'embedder_onnx'"
I1225 10:10:00.100000 1 model_lifecycle.cc:641] "successfully unloaded 'delay_classifier' version 1"
I1225 10:10:01.100000 1 model_lifecycle.cc:854] "successfully loaded 'delay_classifier'"
EOS
  : > "$T/containers"
  printf '#!/usr/bin/env bash\ncase "$1" in ps) cat "%s/containers" ;; *) exit 9 ;; esac\n' "$T" > "$T/bin/docker"; chmod +x "$T/bin/docker"
}
run() { # run <script>   output in $out, exit code in $rc
  out="$(env -i PATH="$T/bin:/usr/bin:/bin" NV_LABS="$L" NV_LAB="$N" bash "$HERE/$1" 2>&1)"; rc=$?
}
okcase() { run "$1"; eq "$2 exit" "$rc" 0; eq "$2 line" "$out" "PASS $3"; }
failcase() { run "$1"; eq "$2 exit" "$rc" 1; has "$2 reason" "$out" "^FAIL $3: .*$4"; }
edit() { sed -i.bak "$1" "$2" && rm -f "$2.bak"; }

# ---- repository-layout ---------------------------------------------------------------------------------------------
fresh; okcase repository-layout.sh "layout ok" m2-repository-layout
fresh; rm "$N/models/embedder_onnx/1/model.onnx"; failcase repository-layout.sh "layout no encoder file" m2-repository-layout "models/embedder_onnx/1/model.onnx is missing"
fresh; echo '{}' > "$N/models/delay_classifier/1/xgboost.json"; failcase repository-layout.sh "layout changed model" m2-repository-layout ".*differs from data/classifier"
fresh; rm -r "$N/models/delay_classifier/1"; failcase repository-layout.sh "layout no version folder" m2-repository-layout "models/delay_classifier/1 is missing"
fresh; rm "$N/models/embedder_onnx/config.pbtxt"; failcase repository-layout.sh "layout no config" m2-repository-layout "config.pbtxt is missing"

# ---- config-classifier ---------------------------------------------------------------------------------------------
fresh; okcase config-classifier.sh "classifier ok" m2-config-classifier
# the same config laid out differently still passes
fresh; cat > "$N/models/delay_classifier/config.pbtxt" <<'EOS'
name: "delay_classifier"  backend: "fil"
max_batch_size: 64
input [ { name: "input__0"
          dims: [ 8 ]
          data_type: TYPE_FP32 } ]
output [ { name: "output__0" data_type: TYPE_FP32 dims: [ 1 ] } ]
instance_group [ { kind: KIND_CPU count: 1 } ]
parameters [ { key: "model_type" value: { string_value: "xgboost_json" } }, { key: "threshold" value: { string_value: "0.5" } } ]
EOS
okcase config-classifier.sh "classifier other layout" m2-config-classifier
fresh; cp "$LABS/m2/edits/classifier-config-broken-dtype.pbtxt" "$N/models/delay_classifier/config.pbtxt"; failcase config-classifier.sh "classifier int32" m2-config-classifier "input__0 should be TYPE_FP32"
fresh; edit 's/dims: \[ 8 \]/dims: [ 7 ]/' "$N/models/delay_classifier/config.pbtxt"; failcase config-classifier.sh "classifier dims 7" m2-config-classifier "input__0 should have dims \[ 8 \]"
fresh; edit '/threshold/d' "$N/models/delay_classifier/config.pbtxt"; failcase config-classifier.sh "classifier no threshold" m2-config-classifier ".*threshold"
fresh; edit 's/backend: "fil"/backend: "onnxruntime"/' "$N/models/delay_classifier/config.pbtxt"; failcase config-classifier.sh "classifier wrong backend" m2-config-classifier "backend should be"
fresh; edit 's/input__0/features/' "$N/models/delay_classifier/config.pbtxt"; failcase config-classifier.sh "classifier input name" m2-config-classifier ".*input__0"
fresh; edit 's/KIND_CPU/KIND_GPU/' "$N/models/delay_classifier/config.pbtxt"; failcase config-classifier.sh "classifier gpu" m2-config-classifier "KIND_CPU"
fresh; edit 's/max_batch_size: 8192/max_batch_size: 0/' "$N/models/delay_classifier/config.pbtxt"; failcase config-classifier.sh "classifier batch 0" m2-config-classifier "max_batch_size"

# ---- config-embedder -----------------------------------------------------------------------------------------------
fresh; okcase config-embedder.sh "encoder ok" m2-config-embedder
fresh; cp "$LABS/m2/edits/embedder-config-broken-dims.pbtxt" "$N/models/embedder_onnx/config.pbtxt"; failcase config-embedder.sh "encoder dims -1,-1" m2-config-embedder "input_ids should have dims"
fresh; edit 's/TYPE_INT64 dims: \[ -1 \] }$/TYPE_INT32 dims: [ -1 ] }/' "$N/models/embedder_onnx/config.pbtxt"; failcase config-embedder.sh "encoder int32 mask" m2-config-embedder "attention_mask should be TYPE_INT64"
fresh; edit 's/dims: \[ 384 \]/dims: [ 768 ]/' "$N/models/embedder_onnx/config.pbtxt"; failcase config-embedder.sh "encoder width" m2-config-embedder "embedding should have dims \[ 384 \]"
fresh; edit 's/max_batch_size: 32/max_batch_size: 0/' "$N/models/embedder_onnx/config.pbtxt"; failcase config-embedder.sh "encoder batch 0" m2-config-embedder "max_batch_size"
fresh; edit 's/backend: "onnxruntime"/backend: "fil"/' "$N/models/embedder_onnx/config.pbtxt"; failcase config-embedder.sh "encoder backend" m2-config-embedder "backend should be"

# ---- known-predictions ---------------------------------------------------------------------------------------------
fresh; okcase known-predictions.sh "known ok" m2-known-predictions
fresh; rm "$N/results/m2/predictions.json"; failcase known-predictions.sh "known no file" m2-known-predictions "no results/m2/predictions.json"
fresh; jq '.rows[3].returned = 0.9' "$N/results/m2/predictions.json" > "$T/p" && mv "$T/p" "$N/results/m2/predictions.json"
failcase known-predictions.sh "known one row off, all_match still true" m2-known-predictions "rows outside 0.0001: 3"
fresh; jq 'del(.pins_sha)' "$N/results/m2/predictions.json" > "$T/p" && mv "$T/p" "$N/results/m2/predictions.json"; failcase known-predictions.sh "known no envelope field" m2-known-predictions ".*pins_sha"
fresh; jq '.rows |= .[0:19] | .sample_size = 19' "$N/results/m2/predictions.json" > "$T/p" && mv "$T/p" "$N/results/m2/predictions.json"; failcase known-predictions.sh "known 19 rows" m2-known-predictions "sample_size should be 20"
fresh; jq '.origin = "somebody"' "$N/results/m2/predictions.json" > "$T/p" && mv "$T/p" "$N/results/m2/predictions.json"; failcase known-predictions.sh "known bad origin" m2-known-predictions ".*origin"
fresh; jq '.errors = 1' "$N/results/m2/predictions.json" > "$T/p" && mv "$T/p" "$N/results/m2/predictions.json"; failcase known-predictions.sh "known with error" m2-known-predictions "errors 0"

# ---- embedding -----------------------------------------------------------------------------------------------------
fresh; okcase embedding.sh "embedding ok" m2-embedding
fresh; rm "$N/results/m2/embedding.json"; failcase embedding.sh "embedding no file" m2-embedding "no results/m2/embedding.json"
fresh; jq '.width = 768' "$N/results/m2/embedding.json" > "$T/e" && mv "$T/e" "$N/results/m2/embedding.json"; failcase embedding.sh "embedding width" m2-embedding "embedding width is 768"
fresh; jq '.vectors[1][0] = 2' "$N/results/m2/embedding.json" > "$T/e" && mv "$T/e" "$N/results/m2/embedding.json"; failcase embedding.sh "embedding not unit" m2-embedding "not unit length"
fresh; jq '.vectors[1] |= .[0:100]' "$N/results/m2/embedding.json" > "$T/e" && mv "$T/e" "$N/results/m2/embedding.json"; failcase embedding.sh "embedding short vector" m2-embedding "not 384 values long"
fresh; jq '.sample_size = 1 | .vectors |= .[0:1]' "$N/results/m2/embedding.json" > "$T/e" && mv "$T/e" "$N/results/m2/embedding.json"; failcase embedding.sh "embedding one sentence" m2-embedding "at least 2 sentences"

# ---- explicit-lifecycle --------------------------------------------------------------------------------------------
fresh; okcase explicit-lifecycle.sh "lifecycle ok" m2-explicit-lifecycle
fresh; rm "$N/results/m2/lifecycle.log"; failcase explicit-lifecycle.sh "lifecycle no file" m2-explicit-lifecycle "no results/m2/lifecycle.log"
fresh; grep -v "failed to load" "$N/results/m2/lifecycle.log" > "$T/l" && mv "$T/l" "$N/results/m2/lifecycle.log"; failcase explicit-lifecycle.sh "lifecycle no failure" m2-explicit-lifecycle "never shows embedder_onnx failing"
fresh; grep -v "unloaded 'delay_classifier'" "$N/results/m2/lifecycle.log" > "$T/l" && mv "$T/l" "$N/results/m2/lifecycle.log"; failcase explicit-lifecycle.sh "lifecycle no unload" m2-explicit-lifecycle "never shows delay_classifier unloaded"
fresh; head -n 12 "$N/results/m2/lifecycle.log" | grep -v "successfully loaded 'embedder_onnx'" > "$T/l"; mv "$T/l" "$N/results/m2/lifecycle.log"; failcase explicit-lifecycle.sh "lifecycle not repaired" m2-explicit-lifecycle "never shows embedder_onnx loaded"
fresh; head -n 11 "$N/results/m2/lifecycle.log" > "$T/l"; sed -i.bak '/I1225 10:06:00.100000/,$!b' "$T/l"; mv "$T/l" "$N/results/m2/lifecycle.log"
run explicit-lifecycle.sh; has "lifecycle missing the final reload still has a verdict" "$out" "^\(PASS\|FAIL\) m2-explicit-lifecycle"
fresh; : > "$N/results/m2/lifecycle.log"; failcase explicit-lifecycle.sh "lifecycle empty" m2-explicit-lifecycle "no results/m2/lifecycle.log"
fresh; echo "nothing useful" > "$N/results/m2/lifecycle.log"; failcase explicit-lifecycle.sh "lifecycle no events" m2-explicit-lifecycle "no load, unload"

# ---- server-stopped ------------------------------------------------------------------------------------------------
fresh; okcase server-stopped.sh "stopped ok" m2-server-stopped
fresh; echo nv-triton > "$T/containers"; failcase server-stopped.sh "stopped container left" m2-server-stopped "docker rm -f nv-triton"
fresh; rm "$T/bin/docker"; run server-stopped.sh; eq "stopped no docker exit" "$rc" 2; has "stopped no docker line" "$out" "^SKIP m2-server-stopped: docker"

# ---- optional: poll-notes ------------------------------------------------------------------------------------------
pollfix() {
  cp "$LABS/m2/edits/poll-notes.md" "$N/results/m2/poll-notes.md"
  cat > "$N/results/m2/poll-lifecycle.log" <<'EOS'
I1225 10:00:01.100000 1 model_lifecycle.cc:478] "loading: embedder_onnx:1"
I1225 10:00:01.900000 1 model_lifecycle.cc:854] "successfully loaded 'embedder_onnx'"
I1225 10:02:05.100000 1 model_lifecycle.cc:478] "loading: embedder_onnx:1"
I1225 10:02:05.200000 1 model_lifecycle.cc:794] "failed to load 'embedder_onnx'"
EOS
}
fresh; pollfix; okcase poll-notes.sh "poll ok" m2-poll-notes
fresh; pollfix; echo one > "$N/results/m2/poll-notes.md"; failcase poll-notes.sh "poll short note" m2-poll-notes "at least three lines"
fresh; pollfix; rm "$N/results/m2/poll-lifecycle.log"; failcase poll-notes.sh "poll no log" m2-poll-notes "poll-lifecycle.log"
fresh; pollfix; grep -v "failed to load" "$N/results/m2/poll-lifecycle.log" > "$T/l"; mv "$T/l" "$N/results/m2/poll-lifecycle.log"; failcase poll-notes.sh "poll no failure" m2-poll-notes "no failed load"
fresh; pollfix; head -n 2 "$N/results/m2/poll-lifecycle.log" > "$T/l"; mv "$T/l" "$N/results/m2/poll-lifecycle.log"; failcase poll-notes.sh "poll one load" m2-poll-notes "loading once"

# ---- optional: hidden-fault-repaired -------------------------------------------------------------------------------
fresh; cp "$LABS/m2/edits/diagnosis.md" "$N/results/m2/diagnosis.md"; okcase hidden-fault-repaired.sh "hidden ok" m2-hidden-fault-repaired
fresh; failcase hidden-fault-repaired.sh "hidden no diagnosis" m2-hidden-fault-repaired "no results/m2/diagnosis.md"
fresh; cp "$LABS/m2/edits/diagnosis.md" "$N/results/m2/diagnosis.md"; cp "$LABS/m2/faults/classifier-wrong-labels/xgboost.json" "$N/models/delay_classifier/1/xgboost.json"
failcase hidden-fault-repaired.sh "hidden file still wrong" m2-hidden-fault-repaired "still differs"
fresh; cp "$LABS/m2/edits/diagnosis.md" "$N/results/m2/diagnosis.md"; (cd "$N" && NV_LAB="$N" NV_LABS="$L" bash scripts/fault.sh hidden --seed 0 --module m2 > /dev/null); cp "$N/data/classifier/xgboost.json" "$N/models/delay_classifier/1/xgboost.json"
failcase hidden-fault-repaired.sh "repaired by hand but the hidden fault is still marked on" m2-hidden-fault-repaired "a fault is still on"
(cd "$N" && NV_LAB="$N" NV_LABS="$L" bash scripts/fault.sh hidden off > /dev/null); okcase hidden-fault-repaired.sh "hidden off after the repair" m2-hidden-fault-repaired

# ---- optional: metrics-counters ------------------------------------------------------------------------------------
metricsfix() {
  for w in before after; do
    n=0; [[ $w == after ]] && n=20
    cat > "$N/results/m2/metrics-$w.txt" <<EOS
nv_inference_request_success{model="delay_classifier",version="1"} $((n / 20))
nv_inference_request_failure{model="delay_classifier",reason="OTHER",version="1"} 0
nv_inference_count{model="delay_classifier",version="1"} $n
nv_inference_exec_count{model="delay_classifier",version="1"} $((n / 20))
EOS
  done
  cp "$LABS/m2/edits/counters.md" "$N/results/m2/counters.md"
}
fresh; metricsfix; okcase metrics-counters.sh "metrics ok" m2-metrics-counters
fresh; metricsfix; cp "$N/results/m2/metrics-before.txt" "$N/results/m2/metrics-after.txt"; failcase metrics-counters.sh "metrics nothing moved" m2-metrics-counters "did not go up"
fresh; metricsfix; rm "$N/results/m2/metrics-after.txt"; failcase metrics-counters.sh "metrics no after" m2-metrics-counters "metrics-after.txt"
fresh; metricsfix; echo one > "$N/results/m2/counters.md"; failcase metrics-counters.sh "metrics short note" m2-metrics-counters "at least two lines"
fresh; metricsfix; echo "unrelated 1" > "$N/results/m2/metrics-after.txt"; failcase metrics-counters.sh "metrics model missing" m2-metrics-counters "not in one of the scrapes"

# ---- no check prints more than its one final line on success -------------------------------------------------------
fresh; for s in repository-layout config-classifier config-embedder known-predictions embedding explicit-lifecycle server-stopped; do
  run "$s.sh"; eq "$s prints exactly one line" "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" 1
done

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
