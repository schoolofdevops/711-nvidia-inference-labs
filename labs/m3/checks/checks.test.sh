#!/usr/bin/env bash
# Tests for the module 3 check scripts. No Triton and no GPU: the result files are built by the supplied scripts and by
# hand, docker is a stub.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/m3/checks/checks.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LABS="$(cd "$HERE/../.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }

HEADER="config_id,served_by,instance_kind,instance_count,max_batch_size,max_queue_delay_us,load,throughput_infer_per_s,achieved_batch,p50_ms,p95_ms,p99_ms,sample_size,errors,host_price_per_hour,cost_per_million_ok,verdict"

# raw ID COUNT EXEC KIND COUNT_INSTANCES DELAY: the files a measurement leaves in results/m3/raw
raw() {
  local id="$1" inf="$2" ex="$3" kind="$4" n="$5" delay="$6" r="$N/results/m3/raw"
  mkdir -p "$r"
  printf 'nv_inference_request_success{model="delay_classifier",version="1"} 0\nnv_inference_count{model="delay_classifier",version="1"} 0\nnv_inference_exec_count{model="delay_classifier",version="1"} 0\n' > "$r/$id.before.prom"
  printf 'nv_inference_request_success{model="delay_classifier",version="1"} %s\nnv_inference_count{model="delay_classifier",version="1"} %s\nnv_inference_exec_count{model="delay_classifier",version="1"} %s\n' "$inf" "$inf" "$ex" > "$r/$id.after.prom"
  if [[ "$delay" == none ]]; then
    jq -n --arg k "$kind" --argjson c "$n" '{name:"delay_classifier",max_batch_size:8192,instance_group:[{count:$c,kind:$k,gpus:[]}]}' > "$r/$id.config.json"
  else
    jq -n --arg k "$kind" --argjson c "$n" --argjson d "$delay" '{name:"delay_classifier",max_batch_size:8192,instance_group:[{count:$c,kind:$k,gpus:[]}],dynamic_batching:{max_queue_delay_microseconds:$d,preferred_batch_size:[8192]}}' > "$r/$id.config.json"
  fi
}

# fresh: an nv-lab folder at the end of the core path, with the supplied scripts and data, a docker stub, and the result
# files the lab leaves. Times: the prediction is older than the table.
fresh() {
  T="$(mktemp -d)"; L="$T/labs"; N="$L/nv-lab"; mkdir -p "$N/results/m3" "$N/decision" "$N/scripts" "$N/data" "$N/models/delay_classifier/1" "$T/bin"
  cp "$LABS/nv-lab/scripts/known-predictions.sh" "$LABS/nv-lab/scripts/choose-config.sh" "$LABS/nv-lab/scripts/crossover.sh" "$LABS/nv-lab/scripts/fault.sh" "$LABS/nv-lab/scripts/preflight.sh" "$N/scripts/"
  cp -R "$LABS/nv-lab/data/classifier" "$N/data/classifier"; cp -R "$LABS/nv-lab/data/triton" "$N/data/triton"
  cp "$LABS/m3/solution/models/delay_classifier/config.pbtxt" "$N/models/delay_classifier/config.pbtxt"
  mkdir -p "$L/m3/faults"; cp -R "$LABS/m3/faults/." "$L/m3/faults/"
  echo "TRITON_IMAGE=example.test/triton@sha256:aaa" > "$N/pins.env"
  ln -s "$(command -v jq)" "$T/bin/jq"
  cp "$LABS/m3/edits/prediction.md" "$N/results/m3/prediction.md"; touch -t 202612251000 "$N/results/m3/prediction.md"
  # the raw files of five measurements: the four of the core path at concurrency 32 and the lone client
  raw single-nobatch 9000 9000 KIND_CPU 1 none
  raw dyn-1x 54281 1754 KIND_CPU 1 5000
  raw dyn-2x 70000 2500 KIND_CPU 2 5000
  raw reference 15000 15000 KIND_CPU 1 none
  raw dyn-1x-alone 2576 2576 KIND_CPU 1 5000
  { echo "$HEADER"
    echo "single-nobatch,triton,cpu,1,8192,0,concurrency 32,900.00,1.00,30.000,38.000,42.000,9000,0,0.60,,rejected"
    echo "dyn-1x,triton,cpu,1,8192,5000,concurrency 32,3750.53,30.95,7.243,17.318,20.423,54281,0,0.60,0.0444,accepted"
    echo "dyn-2x,triton,cpu,2,8192,5000,concurrency 32,5200.00,28.00,6.000,12.000,15.000,70000,0,0.60,0.0321,accepted"
    echo "reference,reference,cpu,1,8192,0,concurrency 32,1500.00,1.00,20.000,24.000,26.000,15000,0,0.60,,rejected"
    echo "dyn-1x-alone,triton,cpu,1,8192,5000,concurrency 1,178.77,1.00,5.579,5.722,5.809,2576,0,0.60,0.9318,accepted"
  } > "$N/results/m3/configs.csv"
  jq -n '{origin:"learner-run",path:"cpu",gpu:"none",pins_sha:"x",seed:null,started_at:"2026-12-25T10:05:00Z",sample_size:150857,errors:0,table:"configs.csv",rows:5,p99_budget_ms:25,cost_model_load:"concurrency 32"}' > "$N/results/m3/configs.csv.meta.json"
  touch -t 202612251100 "$N/results/m3/configs.csv"
  # the 20 known inputs answered by the reference service (the right values)
  jq -c '{model_name:"delay_classifier",model_version:"1",outputs:[{name:"output__0",datatype:"FP32",shape:[20],data:.expected}]}' "$N/data/classifier/known_inputs.json" > "$N/results/m3/reference-answer.json"
  (cd "$N" && NV_LAB="$N" bash scripts/known-predictions.sh --answer results/m3/reference-answer.json --out results/m3/reference-predictions.json > /dev/null)
  (cd "$N" && NV_LAB="$N" bash scripts/choose-config.sh > /dev/null)
  cp "$LABS/m3/edits/decision-triton.md" "$N/decision/triton.md"
  : > "$T/containers"
  printf '#!/usr/bin/env bash\ncase "$1" in ps) cat "%s/containers" ;; *) exit 9 ;; esac\n' "$T" > "$T/bin/docker"; chmod +x "$T/bin/docker"
}
run() { # run <script>   output in $out, exit code in $rc
  out="$(env -i PATH="$T/bin:/usr/bin:/bin" NV_LABS="$L" NV_LAB="$N" bash "$HERE/$1" 2>&1)"; rc=$?
}
okcase() { run "$1"; eq "$2 exit" "$rc" 0; eq "$2 line" "$out" "PASS $3"; }
failcase() { run "$1"; eq "$2 exit" "$rc" 1; has "$2 reason" "$out" "^FAIL $3: .*$4"; }
skipcase() { run "$1"; eq "$2 exit" "$rc" 2; has "$2 reason" "$out" "^SKIP $3: .*$4"; }
setrow() { # setrow <config_id> <column number> <value>: change one field of one row of the table
  awk -F, -v OFS=, -v id="$1" -v col="$2" -v val="$3" '$1 == id { $col = val } { print }' "$N/results/m3/configs.csv" > "$N/results/m3/configs.csv.new" && mv "$N/results/m3/configs.csv.new" "$N/results/m3/configs.csv"
  touch -t 202612251100 "$N/results/m3/configs.csv"
}
rechoose() { (cd "$N" && NV_LAB="$N" bash scripts/choose-config.sh > /dev/null); }

# ---- prediction-written ----------------------------------------------------------------------------------------------
fresh; okcase prediction-written.sh "prediction ok" m3-prediction-written
fresh; rm "$N/results/m3/prediction.md"; failcase prediction-written.sh "prediction missing" m3-prediction-written "no results/m3/prediction.md"
fresh; head -n 2 "$LABS/m3/edits/prediction.md" > "$N/results/m3/prediction.md"; touch -t 202612251000 "$N/results/m3/prediction.md"
failcase prediction-written.sh "prediction short" m3-prediction-written "at least three lines"
fresh; touch -t 202612251200 "$N/results/m3/prediction.md"; failcase prediction-written.sh "prediction after the table" m3-prediction-written "written before"
fresh; rm "$N/results/m3/configs.csv"; okcase prediction-written.sh "prediction without a table yet" m3-prediction-written

# ---- configs-table ---------------------------------------------------------------------------------------------------
fresh; okcase configs-table.sh "table ok" m3-configs-table
fresh; rm "$N/results/m3/configs.csv"; failcase configs-table.sh "table missing" m3-configs-table "no results/m3/configs.csv"
fresh; sed -i.bak '1s/^config_id,/id,/' "$N/results/m3/configs.csv"; failcase configs-table.sh "table wrong header" m3-configs-table "columns"
fresh; grep -v '^dyn-2x,' "$N/results/m3/configs.csv" > "$T/c" && mv "$T/c" "$N/results/m3/configs.csv"; failcase configs-table.sh "table lacks a row" m3-configs-table "no row named dyn-2x"
fresh; setrow reference 2 triton; failcase configs-table.sh "reference row must say reference" m3-configs-table "reference row"
fresh; rm "$N/results/m3/configs.csv.meta.json"; failcase configs-table.sh "table no envelope" m3-configs-table "meta.json"
fresh; jq '.origin = "simulation"' "$N/results/m3/configs.csv.meta.json" > "$T/m" && mv "$T/m" "$N/results/m3/configs.csv.meta.json"; failcase configs-table.sh "table wrong origin" m3-configs-table "origin"
fresh; jq '.path = "one-gpu"' "$N/results/m3/configs.csv.meta.json" > "$T/m" && mv "$T/m" "$N/results/m3/configs.csv.meta.json"; failcase configs-table.sh "table wrong path" m3-configs-table "path is one-gpu"
fresh; setrow dyn-1x 17 rejected; failcase configs-table.sh "verdict that disagrees with the numbers" m3-configs-table "dyn-1x: the verdict is rejected"
fresh; setrow dyn-1x 12 40.000; failcase configs-table.sh "p99 over the budget but accepted" m3-configs-table "dyn-1x: the verdict is accepted"
fresh; setrow dyn-1x 16 ""; failcase configs-table.sh "accepted without a cost" m3-configs-table "dyn-1x: an accepted row needs a cost"
fresh; setrow dyn-1x 16 0.5000; failcase configs-table.sh "cost does not follow from the numbers" m3-configs-table "dyn-1x: the cost"
fresh; setrow single-nobatch 16 0.0500; failcase configs-table.sh "rejected row with a cost" m3-configs-table "single-nobatch: a rejected row has no cost"
fresh; setrow dyn-1x 15 0.10; failcase configs-table.sh "wrong host price" m3-configs-table "dyn-1x: the host price"
fresh; setrow dyn-1x 14 2; setrow dyn-1x 17 rejected; failcase configs-table.sh "errors in a row that says accepted" m3-configs-table "dyn-1x"
# a table where nothing qualifies is a valid table
fresh; setrow dyn-1x 17 rejected; setrow dyn-1x 12 30.000; setrow dyn-1x 16 ""; setrow dyn-2x 17 rejected; setrow dyn-2x 12 30.000; setrow dyn-2x 16 ""; okcase configs-table.sh "nothing qualifies is valid" m3-configs-table

# ---- batching-evidence -----------------------------------------------------------------------------------------------
fresh; okcase batching-evidence.sh "evidence ok" m3-batching-evidence
fresh; rm "$N/results/m3/raw/dyn-1x.after.prom"; failcase batching-evidence.sh "evidence no scrape" m3-batching-evidence "dyn-1x.after.prom"
fresh; raw dyn-1x 54281 54281 KIND_CPU 1 5000; failcase batching-evidence.sh "batcher that did not batch" m3-batching-evidence "dyn-1x did not batch"
fresh; raw single-nobatch 9000 3000 KIND_CPU 1 none; failcase batching-evidence.sh "no-batching config that batched" m3-batching-evidence "single-nobatch ran batches of"
fresh; setrow dyn-1x 9 12.00; failcase batching-evidence.sh "table disagrees with the scrapes" m3-batching-evidence "dyn-1x: the table says"
fresh; raw dyn-1x 0 0 KIND_CPU 1 5000; failcase batching-evidence.sh "no executions" m3-batching-evidence "no executions"

# ---- where-it-ran ----------------------------------------------------------------------------------------------------
fresh; okcase where-it-ran.sh "where ok" m3-where-it-ran
fresh; rm "$N/results/m3/raw/dyn-2x.config.json"; failcase where-it-ran.sh "where no config" m3-where-it-ran "dyn-2x.config.json"
fresh; raw dyn-2x 70000 2500 KIND_CPU 1 5000; failcase where-it-ran.sh "dyn-2x with one instance" m3-where-it-ran "dyn-2x: the server reported 1 instance"
fresh; raw dyn-1x 54281 1754 KIND_CPU 1 20000; failcase where-it-ran.sh "dyn-1x with another delay" m3-where-it-ran "dyn-1x: the server reported a queue delay of 20000"
fresh; raw single-nobatch 9000 9000 KIND_CPU 1 1000; failcase where-it-ran.sh "single-nobatch with a delay" m3-where-it-ran "single-nobatch: the server reported a queue delay of 1000"
fresh; raw dyn-1x 54281 1754 KIND_GPU 1 5000; failcase where-it-ran.sh "a GPU instance on the cpu path" m3-where-it-ran "KIND_GPU"
fresh; setrow dyn-1x 3 gpu; failcase where-it-ran.sh "table says gpu" m3-where-it-ran "dyn-1x: the table says"

# ---- reference-agrees ------------------------------------------------------------------------------------------------
fresh; okcase reference-agrees.sh "reference ok" m3-reference-agrees
fresh; rm "$N/results/m3/reference-predictions.json"; failcase reference-agrees.sh "reference no file" m3-reference-agrees "no results/m3/reference-predictions.json"
fresh; jq '.rows[3].returned = 0.5' "$N/results/m3/reference-predictions.json" > "$T/p" && mv "$T/p" "$N/results/m3/reference-predictions.json"; failcase reference-agrees.sh "reference one row off" m3-reference-agrees "rows outside 0.0001: 3"
fresh; jq '.rows |= .[0:10]' "$N/results/m3/reference-predictions.json" > "$T/p" && mv "$T/p" "$N/results/m3/reference-predictions.json"; failcase reference-agrees.sh "reference ten rows" m3-reference-agrees "10 rows"
fresh; jq '.path = "one-gpu"' "$N/results/m3/reference-predictions.json" > "$T/p" && mv "$T/p" "$N/results/m3/reference-predictions.json"; failcase reference-agrees.sh "reference wrong path" m3-reference-agrees "path is one-gpu"

# ---- choice ----------------------------------------------------------------------------------------------------------
fresh; okcase choice.sh "choice ok" m3-choice
fresh; rm "$N/results/m3/choice.json"; failcase choice.sh "choice missing" m3-choice "no results/m3/choice.json"
fresh; jq '.chosen = "dyn-1x"' "$N/results/m3/choice.json" > "$T/c" && mv "$T/c" "$N/results/m3/choice.json"; failcase choice.sh "choice not the cheapest" m3-choice "the cheapest accepted row at concurrency 32 is dyn-2x"
fresh; jq '.chosen = "reference"' "$N/results/m3/choice.json" > "$T/c" && mv "$T/c" "$N/results/m3/choice.json"; failcase choice.sh "choice a rejected row" m3-choice "reference is not accepted"
fresh; jq '.chosen = null' "$N/results/m3/choice.json" > "$T/c" && mv "$T/c" "$N/results/m3/choice.json"; failcase choice.sh "none chosen but a row qualifies" m3-choice "chose none, but"
fresh; jq '.chosen = "nosuchrow"' "$N/results/m3/choice.json" > "$T/c" && mv "$T/c" "$N/results/m3/choice.json"; failcase choice.sh "choice an unknown row" m3-choice "nosuchrow is not a row"
# none qualifies is a valid choice
fresh; for id in dyn-1x dyn-2x; do setrow $id 17 rejected; setrow $id 12 30.000; setrow $id 16 ""; done; rechoose; okcase choice.sh "none is a valid choice" m3-choice
fresh; for id in dyn-1x dyn-2x; do setrow $id 17 rejected; setrow $id 12 30.000; setrow $id 16 ""; done; rechoose; jq '.chosen = "dyn-1x"' "$N/results/m3/choice.json" > "$T/c" && mv "$T/c" "$N/results/m3/choice.json"
failcase choice.sh "choice but none qualifies" m3-choice "dyn-1x is not accepted"
fresh; setrow dyn-2x 12 40.000; setrow dyn-2x 17 rejected; setrow dyn-2x 16 ""; failcase choice.sh "choice stale after the table changed" m3-choice "dyn-2x is not accepted"

# ---- decision-triton -------------------------------------------------------------------------------------------------
fresh; okcase decision-triton.sh "decision ok" m3-decision-triton
fresh; rm "$N/decision/triton.md"; failcase decision-triton.sh "decision missing" m3-decision-triton "no decision/triton.md"
fresh; sed -i.bak 's/^product: triton/product: dynamo/' "$N/decision/triton.md"; failcase decision-triton.sh "decision wrong product" m3-decision-triton "product"
fresh; sed -i.bak 's/^decision: .*/decision: maybe/' "$N/decision/triton.md"; failcase decision-triton.sh "decision not a verdict" m3-decision-triton "adopt, adopt-in-part or stay"
fresh; sed -i.bak 's/^decision: .*/decision: stay/' "$N/decision/triton.md"; okcase decision-triton.sh "decision stay is valid" m3-decision-triton
fresh; sed -i.bak 's/^decision: .*/decision: adopt/' "$N/decision/triton.md"; okcase decision-triton.sh "decision adopt is valid" m3-decision-triton
fresh; rm "$N/results/m3/choice.json"; failcase decision-triton.sh "decision measurement missing" m3-decision-triton "results/m3/choice.json does not exist"
fresh; sed -i.bak '/results\/m3\/configs.csv/d' "$N/decision/triton.md"; failcase decision-triton.sh "decision omits the table" m3-decision-triton "results/m3/configs.csv"
fresh; rm "$N/results/m3/configs.csv.meta.json"; failcase decision-triton.sh "decision measurement without envelope" m3-decision-triton "origin and a path"
fresh; sed -i.bak 's/2026-12-25/today/' "$N/decision/triton.md"; failcase decision-triton.sh "decision no date" m3-decision-triton "dated"
fresh; sed -i.bak 's/module 3/chapter 3/' "$N/decision/triton.md"; failcase decision-triton.sh "decision no module 3 paragraph" m3-decision-triton "module 3"
fresh; head -n 8 "$LABS/m3/edits/decision-triton.md" > "$N/decision/triton.md"; failcase decision-triton.sh "decision paragraph too short" m3-decision-triton "at least three lines"
fresh; sed -i.bak '1d' "$N/decision/triton.md"; failcase decision-triton.sh "decision no front matter" m3-decision-triton "front matter"

# ---- servers-stopped -------------------------------------------------------------------------------------------------
fresh; okcase servers-stopped.sh "stopped ok" m3-servers-stopped
fresh; echo nv-reference > "$T/containers"; failcase servers-stopped.sh "reference left" m3-servers-stopped "nv-reference"
fresh; echo nv-triton > "$T/containers"; failcase servers-stopped.sh "triton left" m3-servers-stopped "nv-triton"
fresh; echo nv-pa > "$T/containers"; failcase servers-stopped.sh "analyzer left" m3-servers-stopped "nv-pa"
fresh; rm "$T/bin/docker"; skipcase servers-stopped.sh "no docker" m3-servers-stopped "docker is not installed"

# ---- model-analyzer-notes (optional) -----------------------------------------------------------------------------------
fresh; mkdir -p "$N/results/m3/model-analyzer/results"; echo "x" > "$N/results/m3/model-analyzer/results/metrics.csv"; cp "$LABS/m3/edits/analyzer-notes.md" "$N/results/m3/analyzer-notes.md"
okcase model-analyzer-notes.sh "analyzer ok" m3-model-analyzer-notes
fresh; cp "$LABS/m3/edits/analyzer-notes.md" "$N/results/m3/analyzer-notes.md"; failcase model-analyzer-notes.sh "analyzer wrote nothing" m3-model-analyzer-notes "results/m3/model-analyzer"
fresh; mkdir -p "$N/results/m3/model-analyzer"; failcase model-analyzer-notes.sh "analyzer folder empty" m3-model-analyzer-notes "empty"
fresh; mkdir -p "$N/results/m3/model-analyzer/results"; echo "x" > "$N/results/m3/model-analyzer/results/metrics.csv"; failcase model-analyzer-notes.sh "analyzer no notes" m3-model-analyzer-notes "analyzer-notes.md"
fresh; mkdir -p "$N/results/m3/model-analyzer/results"; echo "x" > "$N/results/m3/model-analyzer/results/metrics.csv"; echo one > "$N/results/m3/analyzer-notes.md"; failcase model-analyzer-notes.sh "analyzer short notes" m3-model-analyzer-notes "two lines"

# ---- gpu-crossover (optional) ------------------------------------------------------------------------------------------
cross_fixture() {
  mkdir -p "$N/traces/m3"
  jq -n '{origin:"instructor-trace",path:"one-gpu",gpu:"NVIDIA L4",pins_sha:"y",seed:null,started_at:"2026-12-25T12:00:00Z",sample_size:1000,errors:0}' > "$N/traces/m3/gpu-configs.csv.meta.json"
  { echo "$HEADER"
    echo "cpu-1,triton,cpu,1,8192,5000,concurrency 1,180.00,1.00,5.5,5.7,5.8,1000,0,0.60,0.9259,accepted"
    echo "gpu-1,triton,gpu,1,8192,1000,concurrency 1,100.00,1.00,9.0,9.5,9.9,1000,0,1.15,3.1944,accepted"
    echo "cpu-1,triton,cpu,1,8192,5000,concurrency 128,9000.00,60.00,11.0,20.0,29.0,1000,0,0.60,,rejected"
    echo "gpu-1,triton,gpu,1,8192,1000,concurrency 128,22000.00,100.00,5.0,6.0,7.0,1000,0,1.15,0.0145,accepted"
  } > "$N/traces/m3/gpu-configs.csv"
}
fresh; cross_fixture; (cd "$N" && NV_LAB="$N" bash scripts/crossover.sh > /dev/null); cp "$LABS/m3/edits/gpu-crossover.md" "$N/results/m3/gpu-crossover.md"
okcase gpu-crossover.sh "crossover ok" m3-gpu-crossover
fresh; cp "$LABS/m3/edits/gpu-crossover.md" "$N/results/m3/gpu-crossover.md"; skipcase gpu-crossover.sh "crossover no trace" m3-gpu-crossover "supplied trace"
fresh; cross_fixture; cp "$LABS/m3/edits/gpu-crossover.md" "$N/results/m3/gpu-crossover.md"; failcase gpu-crossover.sh "crossover not run" m3-gpu-crossover "no results/m3/gpu-crossover.json"
fresh; cross_fixture; (cd "$N" && NV_LAB="$N" bash scripts/crossover.sh > /dev/null); jq '.crossover_load = "concurrency 1"' "$N/results/m3/gpu-crossover.json" > "$T/g" && mv "$T/g" "$N/results/m3/gpu-crossover.json"
cp "$LABS/m3/edits/gpu-crossover.md" "$N/results/m3/gpu-crossover.md"; failcase gpu-crossover.sh "crossover disagrees with the trace" m3-gpu-crossover "the trace gives concurrency 128"
fresh; cross_fixture; (cd "$N" && NV_LAB="$N" bash scripts/crossover.sh > /dev/null); echo one > "$N/results/m3/gpu-crossover.md"; failcase gpu-crossover.sh "crossover short note" m3-gpu-crossover "two lines"
fresh; cross_fixture; (cd "$N" && NV_LAB="$N" bash scripts/crossover.sh > /dev/null); jq '.origin = "learner-run"' "$N/results/m3/gpu-crossover.json" > "$T/g" && mv "$T/g" "$N/results/m3/gpu-crossover.json"; cp "$LABS/m3/edits/gpu-crossover.md" "$N/results/m3/gpu-crossover.md"
failcase gpu-crossover.sh "crossover must stay instructor-trace" m3-gpu-crossover "origin"

# ---- delay-diagnosis (optional) ----------------------------------------------------------------------------------------
delay_fixture() {
  raw flawed-delay 3200 3200 KIND_CPU 1 100000; raw flawed-delay-repaired 54281 1754 KIND_CPU 1 5000
  { echo "flawed-delay,triton,cpu,1,8192,100000,concurrency 32,300.00,1.00,102.000,104.000,108.000,3200,0,0.60,,rejected"
    echo "flawed-delay-repaired,triton,cpu,1,8192,5000,concurrency 32,3700.00,30.00,7.000,17.000,21.000,54281,0,0.60,0.0450,accepted"
  } >> "$N/results/m3/configs.csv"
  cp "$LABS/m3/edits/delay-diagnosis.md" "$N/results/m3/delay-diagnosis.md"
}
fresh; delay_fixture; okcase delay-diagnosis.sh "delay ok" m3-delay-diagnosis
fresh; cp "$LABS/m3/edits/delay-diagnosis.md" "$N/results/m3/delay-diagnosis.md"; failcase delay-diagnosis.sh "delay no rows" m3-delay-diagnosis "flawed-delay"
fresh; delay_fixture; rm "$N/results/m3/delay-diagnosis.md"; failcase delay-diagnosis.sh "delay no diagnosis" m3-delay-diagnosis "delay-diagnosis.md"
fresh; delay_fixture; head -n 2 "$LABS/m3/edits/delay-diagnosis.md" > "$N/results/m3/delay-diagnosis.md"; failcase delay-diagnosis.sh "delay short diagnosis" m3-delay-diagnosis "three lines"
fresh; delay_fixture; setrow flawed-delay-repaired 6 200000; failcase delay-diagnosis.sh "delay not repaired" m3-delay-diagnosis "flawed-delay-repaired still has a queue delay of 200000"
fresh; delay_fixture; setrow flawed-delay 12 5.000; failcase delay-diagnosis.sh "delay flawed row not worse" m3-delay-diagnosis "p99 of flawed-delay"
fresh; delay_fixture; (cd "$N" && NV_LAB="$N" bash scripts/fault.sh batcher-long-queue-delay on > /dev/null 2>&1); failcase delay-diagnosis.sh "delay fault left on" m3-delay-diagnosis "fault is still on"

printf '%s tests, %s failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
