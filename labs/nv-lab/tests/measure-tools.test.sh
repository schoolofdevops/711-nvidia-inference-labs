#!/usr/bin/env bash
# Tests for the module 3 measuring tools: achieved-batch.sh, measure-config.sh (with data/triton/config_row.py),
# choose-config.sh and crossover.sh. No Triton, no GPU, no Docker daemon: docker is a stub and the server is a mock.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/measure-tools.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
lacks() { if grep -q -- "$3" <<<"$2"; then bad "$1: unexpected line matching [$3] in: $2"; else ok; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }
command -v uv > /dev/null || { echo "uv is needed to run these tests"; exit 2; }

TMP="$(mktemp -d)"; cleanup() { [[ -n "${MOCK_PID:-}" ]] && kill "$MOCK_PID" 2> /dev/null; rm -rf "$TMP"; }; trap cleanup EXIT

# prom FILE COUNT EXEC [FAIL] [QUEUE_US]: a scrape of Triton's metrics address for delay_classifier
prom() {
  cat > "$1" <<EOS
# HELP nv_inference_request_success Number of successful inference requests, all batch sizes
nv_inference_request_success{model="delay_classifier",version="1"} $2
nv_inference_request_failure{model="delay_classifier",reason="OTHER",version="1"} ${4:-0}
nv_inference_request_failure{model="delay_classifier",reason="BACKEND",version="1"} 0
nv_inference_count{model="delay_classifier",version="1"} $2
nv_inference_exec_count{model="delay_classifier",version="1"} $3
nv_inference_queue_duration_us{model="delay_classifier",version="1"} ${5:-0}
nv_inference_count{model="embedder_onnx",version="1"} $(($2 * 2))
nv_inference_exec_count{model="embedder_onnx",version="1"} $3
EOS
}

# ---- achieved-batch.sh ---------------------------------------------------------------------------------------------
AB="$NV/scripts/achieved-batch.sh"
prom "$TMP/b1.prom" 0 0; prom "$TMP/a1.prom" 3000 100 0 6000000
out="$(bash "$AB" "$TMP/b1.prom" "$TMP/a1.prom" 2>&1)"; rc=$?
eq "achieved-batch exit" "$rc" 0
has "achieved-batch inferences" "$out" "^inferences: 3000$"
has "achieved-batch executions" "$out" "^executions: 100$"
has "achieved-batch ratio" "$out" "^achieved batch: 30\.00$"
has "achieved-batch queue" "$out" "^average time in the queue: 2000 microseconds a request$"
eq "achieved-batch last line" "$(tail -n 1 <<<"$out")" "PASS achieved-batch"
# another model's counters in the same scrape are ignored; the model name is a third argument
out="$(bash "$AB" "$TMP/b1.prom" "$TMP/a1.prom" embedder_onnx 2>&1)"
has "achieved-batch other model" "$out" "^achieved batch: 60\.00$"
# unbatched: the counters move together
prom "$TMP/a2.prom" 2576 2576
out="$(bash "$AB" "$TMP/b1.prom" "$TMP/a2.prom" 2>&1)"; eq "achieved-batch one exit" "$?" 0
has "achieved-batch one" "$out" "^achieved batch: 1\.00$"
# no traffic between the scrapes
out="$(bash "$AB" "$TMP/b1.prom" "$TMP/b1.prom" 2>&1)"; rc=$?
eq "achieved-batch no traffic exit" "$rc" 1
has "achieved-batch no traffic" "$out" "^FAIL achieved-batch: .*no executions"
# a missing file and bad usage
out="$(bash "$AB" "$TMP/none.prom" "$TMP/a1.prom" 2>&1)"; rc=$?
eq "achieved-batch missing exit" "$rc" 2
has "achieved-batch missing" "$out" "^SKIP achieved-batch: "
out="$(bash "$AB" 2>&1)"; eq "achieved-batch usage exit" "$?" 2
# a scrape with no counter for the model (wrong model name)
out="$(bash "$AB" "$TMP/b1.prom" "$TMP/a1.prom" nosuchmodel 2>&1)"; rc=$?
eq "achieved-batch wrong model exit" "$rc" 1
has "achieved-batch wrong model" "$out" "^FAIL achieved-batch: .*nosuchmodel"

# ---- measure-config.sh and data/triton/config_row.py ----------------------------------------------------------------
# A lab folder with the supplied files, a Docker stub, and a mock server that plays Triton's HTTP and metrics addresses.
newlab() {
  LAB="$TMP/lab-$1"; rm -rf "$LAB"; mkdir -p "$LAB/scripts" "$LAB/data/triton" "$LAB/bin"
  cp "$NV/scripts/measure-config.sh" "$LAB/scripts/"; cp "$NV/data/triton/config_row.py" "$NV/data/triton/cost-model.json" "$LAB/data/triton/"
  echo 'TRITON_SDK_IMAGE=example.test/sdk@sha256:bbb' > "$LAB/pins.env"
  cat > "$LAB/bin/docker" <<'EOS'
#!/usr/bin/env bash
# a Docker stub: "run" plays Performance Analyzer (it sends traffic to the mock server), "cp" hands over the CSV
case "$1" in
  network|rm) exit 0 ;;
  cp) [[ "${STUB_MODE:-ok}" == nocsv ]] && exit 1; cp "$STUB_CSV" "$3"; exit 0 ;;
  run) echo "*** Measurement Settings ***"; echo "Request concurrency: stub"
       curl -s -X POST "http://$STUB_MOCK/__traffic?$STUB_TRAFFIC" > /dev/null
       [[ "${STUB_MODE:-ok}" == fail ]] && { echo "Failed to obtain stable measurement."; exit 1; }
       echo "Inferences/Second vs. Client Average Batch Latency"; exit 0 ;;
  *) exit 9 ;;
esac
EOS
  chmod +x "$LAB/bin/docker"
}
# start the mock server on a free port with the given config file; sets PORT
start_mock() {
  [[ -n "${MOCK_PID:-}" ]] && kill "$MOCK_PID" 2> /dev/null
  PORT=$((20000 + RANDOM % 20000))
  python3 "$HERE/support/mock_triton_m3.py" "$PORT" "$1" > /dev/null 2>&1 & MOCK_PID=$!
  local i; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do curl -sf -o /dev/null "http://127.0.0.1:$PORT/v2/models/delay_classifier/ready" && return 0; sleep 0.25; done
  echo "mock server did not start"; exit 2
}
cfg() { # cfg FILE KIND COUNT DELAY_OR_none
  if [[ "$4" == none ]]; then
    jq -n --arg k "$2" --argjson c "$3" '{name:"delay_classifier",max_batch_size:8192,instance_group:[{count:$c,kind:$k,gpus:[]}]}' > "$1"
  else
    jq -n --arg k "$2" --argjson c "$3" --argjson d "$4" '{name:"delay_classifier",max_batch_size:8192,instance_group:[{count:$c,kind:$k,gpus:[]}],
      dynamic_batching:{max_queue_delay_microseconds:$d,preferred_batch_size:[8192]}}' > "$1"
  fi
}
pacsv() { # pacsv FILE CONCURRENCY THROUGHPUT P50 P95 P99 (microseconds); p90 is set equal to p95
  printf 'Concurrency,Inferences/Second,Client Send,Network+Server Send/Recv,Server Queue,Server Compute Input,Server Compute Infer,Server Compute Output,Client Recv,p50 latency,p90 latency,p95 latency,p99 latency\n%s,%s,68,2437,3474,27,1825,687,0,%s,%s,%s,%s\n' \
    "$2" "$3" "$4" "$5" "$5" "$6" > "$1"
}
measure() { # measure LAB ARGS...: runs measure-config.sh with the stub; output in $out, exit code in $rc
  local lab="$1"; shift
  out="$(cd "$lab" && env -i HOME="$HOME" PATH="$lab/bin:$PATH" NV_LAB="$lab" NV_TRITON_HTTP="127.0.0.1:$PORT" NV_TRITON_METRICS="127.0.0.1:$PORT" \
          NV_REFERENCE_HTTP="127.0.0.1:$PORT" STUB_MOCK="127.0.0.1:$PORT" STUB_CSV="$TMP/pa.csv" STUB_TRAFFIC="${STUB_TRAFFIC:-}" STUB_MODE="${STUB_MODE:-ok}" \
          bash "$lab/scripts/measure-config.sh" "$@" 2>&1)"; rc=$?
}
col() { # col TABLE ID FIELD: the value of one field of one row
  jq -Rr --arg id "$2" --arg f "$3" -s 'split("\n") | map(select(length>0) | split(",")) as $t | ($t[0] | index($f)) as $i | ($t[1:][] | select(.[0]==$id) | .[$i])' "$1"
}

# the first run: dynamic batching, 5 ms delay, one instance, under the budget (25 ms p99)
newlab one; cfg "$TMP/cfg.json" KIND_CPU 1 5000; start_mock "$TMP/cfg.json"
pacsv "$TMP/pa.csv" 32 3750.53 7243 17318 20423
STUB_TRAFFIC="inferences=54281&executions=1754&queue_us=188600000"; export STUB_TRAFFIC
measure "$LAB" --id dyn-1x
eq "measure exit" "$rc" 0
eq "measure last line" "$(tail -n 1 <<<"$out")" "PASS measure-config"
has "measure prints the command" "$out" '^+ docker run --name nv-pa --network nv-net .*perf_analyzer -m delay_classifier -u nv-triton:8000 -i http -b 1 --concurrency-range 32 --shape input__0:8'
has "measure summary" "$out" "achieved batch 30.95"
T="$LAB/results/m3/configs.csv"
eq "header" "$(head -n 1 "$T")" "config_id,served_by,instance_kind,instance_count,max_batch_size,max_queue_delay_us,load,throughput_infer_per_s,achieved_batch,p50_ms,p95_ms,p99_ms,sample_size,errors,host_price_per_hour,cost_per_million_ok,verdict"
eq "row served_by" "$(col "$T" dyn-1x served_by)" "triton"
eq "row kind" "$(col "$T" dyn-1x instance_kind)" "cpu"
eq "row count" "$(col "$T" dyn-1x instance_count)" "1"
eq "row delay" "$(col "$T" dyn-1x max_queue_delay_us)" "5000"
eq "row max batch" "$(col "$T" dyn-1x max_batch_size)" "8192"
eq "row load" "$(col "$T" dyn-1x load)" "concurrency 32"
eq "row throughput" "$(col "$T" dyn-1x throughput_infer_per_s)" "3750.53"
eq "row achieved" "$(col "$T" dyn-1x achieved_batch)" "30.95"
eq "row p50" "$(col "$T" dyn-1x p50_ms)" "7.243"
eq "row p99" "$(col "$T" dyn-1x p99_ms)" "20.423"
eq "row sample" "$(col "$T" dyn-1x sample_size)" "54281"
eq "row errors" "$(col "$T" dyn-1x errors)" "0"
eq "row price" "$(col "$T" dyn-1x host_price_per_hour)" "0.60"
eq "row verdict" "$(col "$T" dyn-1x verdict)" "accepted"
# 0.60 / (3750.53 * 3600) * 1e6 = 0.0444
eq "row cost" "$(col "$T" dyn-1x cost_per_million_ok)" "0.0444"
for f in dyn-1x.config.json dyn-1x.before.prom dyn-1x.after.prom dyn-1x.pa.csv dyn-1x.pa.txt; do [[ -s "$LAB/results/m3/raw/$f" ]] && ok || bad "raw file $f is missing"; done
eq "raw before is zero" "$(awk '/^nv_inference_count/ {print $2}' "$LAB/results/m3/raw/dyn-1x.before.prom")" "0"
eq "raw after" "$(awk '/^nv_inference_count/ {print $2}' "$LAB/results/m3/raw/dyn-1x.after.prom")" "54281"
M="$T.meta.json"
eq "meta origin" "$(jq -r .origin "$M")" "learner-run"
eq "meta path" "$(jq -r .path "$M")" "cpu"
eq "meta gpu" "$(jq -r .gpu "$M")" "none"
eq "meta has seed" "$(jq 'has("seed")' "$M")" "true"
eq "meta sample" "$(jq -r .sample_size "$M")" "54281"
eq "meta errors" "$(jq -r .errors "$M")" "0"
eq "meta pins_sha is a hash" "$(jq -r '.pins_sha | length' "$M")" "64"
eq "meta has started_at" "$(jq -r '.started_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T")' "$M")" "true"
# the achieved-batch script reads the saved scrapes and agrees with the row
out="$(bash "$AB" "$LAB/results/m3/raw/dyn-1x.before.prom" "$LAB/results/m3/raw/dyn-1x.after.prom" 2>&1)"
has "scrapes agree with the row" "$out" "^achieved batch: 30\.95$"
has "queue from the scrapes" "$out" "^average time in the queue: 3475 microseconds a request$"

# a second row; the same id replaces its row; the table keeps one header
cfg "$TMP/cfg.json" KIND_CPU 1 none; start_mock "$TMP/cfg.json"
pacsv "$TMP/pa.csv" 32 900 31000 38000 42000
STUB_TRAFFIC="inferences=9000&executions=9000"; measure "$LAB" --id single-nobatch
eq "second exit" "$rc" 0
eq "no dynamic_batching: delay 0" "$(col "$T" single-nobatch max_queue_delay_us)" "0"
eq "no batching: achieved 1" "$(col "$T" single-nobatch achieved_batch)" "1.00"
eq "p99 over the budget: rejected" "$(col "$T" single-nobatch verdict)" "rejected"
eq "rejected has no cost" "$(col "$T" single-nobatch cost_per_million_ok)" ""
eq "two rows and a header" "$(wc -l < "$T" | tr -d ' ')" "3"
has "rejected is said" "$out" "verdict rejected against a p99 budget of 25 ms, no cost"
STUB_TRAFFIC="inferences=9000&executions=9000"; measure "$LAB" --id single-nobatch
eq "same id again: still two rows" "$(wc -l < "$T" | tr -d ' ')" "3"
eq "meta counts both rows" "$(jq -r .rows "$M")" "2"

# two instances; a failed request makes the row rejected even under the budget
cfg "$TMP/cfg.json" KIND_CPU 2 5000; start_mock "$TMP/cfg.json"
pacsv "$TMP/pa.csv" 32 5000 6000 9000 12000
STUB_TRAFFIC="inferences=20000&executions=500&fail=3"; measure "$LAB" --id dyn-2x
eq "two instances" "$(col "$T" dyn-2x instance_count)" "2"
eq "errors counted" "$(col "$T" dyn-2x errors)" "3"
eq "errors reject" "$(col "$T" dyn-2x verdict)" "rejected"
eq "success count excludes failures" "$(col "$T" dyn-2x sample_size)" "19997"

# a GPU instance is priced as a GPU host, and the reference target is a row of its own
cfg "$TMP/cfg.json" KIND_GPU 1 1000; start_mock "$TMP/cfg.json"
pacsv "$TMP/pa.csv" 32 7000 3000 4000 5000
STUB_TRAFFIC="inferences=70000&executions=4000"; measure "$LAB" --id gpu-1x
eq "gpu kind" "$(col "$T" gpu-1x instance_kind)" "gpu"
eq "gpu price" "$(col "$T" gpu-1x host_price_per_hour)" "1.15"
cfg "$TMP/cfg.json" KIND_CPU 1 none; start_mock "$TMP/cfg.json"
pacsv "$TMP/pa.csv" 32 1500 20000 24000 30000
STUB_TRAFFIC="inferences=15000&executions=15000"; measure "$LAB" --id reference --target reference
eq "reference exit" "$rc" 0
eq "reference served_by" "$(col "$T" reference served_by)" "reference"
has "reference is measured at its own address" "$out" "-u nv-reference:8400 "
eq "reference p99 30 ms: rejected" "$(col "$T" reference verdict)" "rejected"

# failures of the run
STUB_MODE=nocsv; STUB_TRAFFIC="inferences=10&executions=10"; measure "$LAB" --id broken
eq "no CSV: exit" "$rc" 1
has "no CSV: reason" "$out" "^FAIL measure-config: Performance Analyzer wrote no CSV"
eq "no CSV: no row" "$(col "$T" broken config_id)" ""
STUB_MODE=fail; measure "$LAB" --id broken
eq "analyzer fails: exit" "$rc" 1
has "analyzer fails: reason" "$out" "^FAIL measure-config: Performance Analyzer exited with 1"
STUB_MODE=ok; STUB_TRAFFIC="inferences=0&executions=0"; measure "$LAB" --id broken
eq "no traffic: exit" "$rc" 1
has "no traffic: reason" "$out" "^FAIL measure-config: could not build the row"
has "no traffic: the builder says why" "$out" "no executions of delay_classifier between the two scrapes"
# no server, bad arguments, no SDK image
kill "$MOCK_PID" 2> /dev/null; MOCK_PID=""; sleep 0.3
measure "$LAB" --id nothing-running
eq "no server: exit" "$rc" 2
has "no server: says how to start" "$out" "^SKIP measure-config: no server answers for delay_classifier at .*start it with scripts/triton-serve.sh"
measure "$LAB" --id Bad_Id; eq "bad id: exit" "$rc" 2
measure "$LAB" --id ok --target nonsense; eq "bad target: exit" "$rc" 2
measure "$LAB"; eq "no id: exit" "$rc" 2
cfg "$TMP/cfg.json" KIND_CPU 1 none; start_mock "$TMP/cfg.json"
sed -i.bak 's/^TRITON_SDK_IMAGE=.*//' "$LAB/pins.env"; rm -f "$LAB/pins.env.bak"
measure "$LAB" --id x; eq "no sdk image pinned: exit" "$rc" 2
has "no sdk image pinned: reason" "$out" "^SKIP measure-config: pins.env does not name TRITON_SDK_IMAGE"


# ---- choose-config.sh ----------------------------------------------------------------------------------------------
CH="$NV/scripts/choose-config.sh"
HEADER="config_id,served_by,instance_kind,instance_count,max_batch_size,max_queue_delay_us,load,throughput_infer_per_s,achieved_batch,p50_ms,p95_ms,p99_ms,sample_size,errors,host_price_per_hour,cost_per_million_ok,verdict"
newchoose() { # newchoose NAME: a lab folder with the cost model and an empty results folder
  CL="$TMP/choose-$1"; rm -rf "$CL"; mkdir -p "$CL/data/triton" "$CL/results/m3"; cp "$NV/data/triton/cost-model.json" "$CL/data/triton/"
  jq -n '{origin:"learner-run",path:"cpu",gpu:"none",pins_sha:"x",seed:null,started_at:"2026-12-25T10:00:00Z",sample_size:100,errors:0}' > "$CL/results/m3/configs.csv.meta.json"
}
runchoose() { out="$(NV_LAB="$CL" bash "$CH" "$@" 2>&1)"; rc=$?; }
newchoose a
{ echo "$HEADER"
  echo "single-nobatch,triton,cpu,1,8192,0,concurrency 32,900.00,1.00,30.000,38.000,42.000,9000,0,0.60,,rejected"
  echo "dyn-1x,triton,cpu,1,8192,5000,concurrency 32,3750.53,30.95,7.243,17.318,20.423,54281,0,0.60,0.0444,accepted"
  echo "dyn-2x,triton,cpu,2,8192,5000,concurrency 32,5200.00,28.00,6.000,12.000,15.000,70000,0,0.60,0.0321,accepted"
  echo "reference,reference,cpu,1,8192,0,concurrency 32,1500.00,1.00,20.000,24.000,26.000,15000,0,0.60,,rejected"
  echo "dyn-1x-alone,triton,cpu,1,8192,5000,concurrency 1,178.77,1.00,5.579,5.722,5.809,2576,0,0.60,0.9318,accepted"
} > "$CL/results/m3/configs.csv"
runchoose
eq "choose exit" "$rc" 0
has "choose says dyn-2x" "$out" "^chosen: dyn-2x (the cheapest of the accepted rows at concurrency 32, 0.0321 USD for a million inferences)$"
eq "choose last line" "$(tail -n 1 <<<"$out")" "PASS choose-config"
has "choose table lists the reference" "$out" "^reference  *reference "
lacks "choose ignores another load" "$out" "dyn-1x-alone"
C="$CL/results/m3/choice.json"
eq "choice chosen" "$(jq -r .chosen "$C")" "dyn-2x"
eq "choice load" "$(jq -r .load "$C")" "concurrency 32"
eq "choice budget" "$(jq -r .p99_budget_ms "$C")" "25"
eq "choice origin from the table" "$(jq -r .origin "$C")" "learner-run"
eq "choice path" "$(jq -r .path "$C")" "cpu"
eq "choice compares four rows" "$(jq '.compared | length' "$C")" "4"
# none qualifies: valid, exit 0
newchoose b
{ echo "$HEADER"
  echo "single-nobatch,triton,cpu,1,8192,0,concurrency 32,900.00,1.00,30.000,38.000,42.000,9000,0,0.60,,rejected"
  echo "reference,reference,cpu,1,8192,0,concurrency 32,1500.00,1.00,20.000,24.000,30.000,15000,0,0.60,,rejected"
} > "$CL/results/m3/configs.csv"
runchoose
eq "none: exit" "$rc" 0
has "none: said" "$out" "^chosen: none (every row measured at concurrency 32 is over the p99 budget of 25 ms or had failed requests)$"
eq "none: null" "$(jq '.chosen' "$CL/results/m3/choice.json")" "null"
eq "none: last line" "$(tail -n 1 <<<"$out")" "PASS choose-config"
# nothing at the stated load, no table, no meta
newchoose c
{ echo "$HEADER"; echo "dyn-1x-alone,triton,cpu,1,8192,5000,concurrency 1,178.77,1.00,5.579,5.722,5.809,2576,0,0.60,0.9318,accepted"; } > "$CL/results/m3/configs.csv"
runchoose; eq "wrong load: exit" "$rc" 2; has "wrong load: reason" "$out" "^SKIP choose-config: no row of .* was measured at \"concurrency 32\""
newchoose d; runchoose; eq "no table: exit" "$rc" 2; has "no table: reason" "$out" "^SKIP choose-config: no table at "
newchoose e; echo "$HEADER" > "$CL/results/m3/configs.csv"; rm "$CL/results/m3/configs.csv.meta.json"; runchoose; eq "no meta: exit" "$rc" 2
newchoose f; { echo "$HEADER"; echo "x,triton,cpu,1,8192,0,concurrency 32,abc,1.00,1,2,xyz,9,0,0.60,,rejected"; } > "$CL/results/m3/configs.csv"
runchoose; eq "unreadable number: exit" "$rc" 1; has "unreadable number: reason" "$out" "^FAIL choose-config: no readable p99 or throughput in: x"
runchoose --bogus; eq "usage: exit" "$rc" 2
# a tie goes to the first row; a row accepted with no cost is not a candidate
newchoose g
{ echo "$HEADER"
  echo "a,triton,cpu,1,8192,5000,concurrency 32,1000.00,10.00,1,2,3.000,100,0,0.60,0.1667,accepted"
  echo "b,triton,cpu,2,8192,5000,concurrency 32,1000.00,10.00,1,2,3.000,100,0,0.60,0.1667,accepted"
} > "$CL/results/m3/configs.csv"
runchoose; eq "tie: first row" "$(jq -r .chosen "$CL/results/m3/choice.json")" "a"

# ---- crossover.sh --------------------------------------------------------------------------------------------------
CR="$NV/scripts/crossover.sh"
newcross() { CRL="$TMP/cross-$1"; rm -rf "$CRL"; mkdir -p "$CRL/traces/m3" "$CRL/results/m3"
  jq -n '{origin:"instructor-trace",path:"one-gpu",gpu:"NVIDIA L4",pins_sha:"y",seed:null,started_at:"2026-12-25T12:00:00Z",sample_size:1000,errors:0}' > "$CRL/traces/m3/gpu-configs.csv.meta.json"; }
runcross() { out="$(NV_LAB="$CRL" bash "$CR" "$@" 2>&1)"; rc=$?; }
newcross a
{ echo "$HEADER"
  echo "cpu-1,triton,cpu,1,8192,5000,concurrency 1,180.00,1.00,5.5,5.7,5.8,1000,0,0.60,0.9259,accepted"
  echo "gpu-1,triton,gpu,1,8192,1000,concurrency 1,100.00,1.00,9.0,9.5,9.9,1000,0,1.15,3.1944,accepted"
  echo "cpu-1,triton,cpu,1,8192,5000,concurrency 32,3750.00,30.00,7.0,17.0,20.0,1000,0,0.60,0.0444,accepted"
  echo "gpu-1,triton,gpu,1,8192,1000,concurrency 32,7000.00,15.00,2.0,3.0,4.0,1000,0,1.15,0.0456,accepted"
  echo "cpu-1,triton,cpu,1,8192,5000,concurrency 128,9000.00,60.00,11.0,20.0,29.0,1000,0,0.60,0.0185,rejected"
  echo "gpu-1,triton,gpu,1,8192,1000,concurrency 128,22000.00,100.00,5.0,6.0,7.0,1000,0,1.15,0.0145,accepted"
} | sed 's/0.0185,rejected/,rejected/' > "$CRL/traces/m3/gpu-configs.csv"
runcross
eq "cross exit" "$rc" 0
has "cross: GPU first pays at 128" "$out" "^crossover: concurrency 128$"
eq "cross: last line" "$(tail -n 1 <<<"$out")" "PASS crossover"
R="$CRL/results/m3/gpu-crossover.json"
eq "cross json load" "$(jq -r .crossover_load "$R")" "concurrency 128"
eq "cross json origin from the trace" "$(jq -r .origin "$R")" "instructor-trace"
eq "cross json path" "$(jq -r .path "$R")" "one-gpu"
eq "cross json three loads" "$(jq '.loads | length' "$R")" "3"
eq "cross json cpu at 128 is none" "$(jq '.loads[2].cpu' "$R")" "null"
eq "cross json loads in numeric order" "$(jq -r '[.loads[].load] | join(",")' "$R")" "concurrency 1,concurrency 32,concurrency 128"
# never pays
newcross b
{ echo "$HEADER"
  echo "cpu-1,triton,cpu,1,8192,5000,concurrency 1,180.00,1.00,5.5,5.7,5.8,1000,0,0.60,0.9259,accepted"
  echo "gpu-1,triton,gpu,1,8192,1000,concurrency 1,500.00,1.00,1.9,2.0,2.1,1000,0,1.15,1.2000,accepted"
  echo "cpu-1,triton,cpu,1,8192,5000,concurrency 32,3750.00,30.00,7.0,17.0,20.0,1000,0,0.60,0.0444,accepted"
  echo "gpu-1,triton,gpu,1,8192,1000,concurrency 32,7000.00,15.00,2.0,3.0,40.0,1000,0,1.15,,rejected"
} > "$CRL/traces/m3/gpu-configs.csv"
runcross
eq "never pays: exit" "$rc" 0
has "never pays: said" "$out" "^crossover: none in the tested range (concurrency 1 to concurrency 32)$"
eq "never pays: null" "$(jq '.crossover_load' "$CRL/results/m3/gpu-crossover.json")" "null"
# missing trace, missing meta, no loads of the right form
newcross c; rm "$CRL/traces/m3/gpu-configs.csv.meta.json"; echo "$HEADER" > "$CRL/traces/m3/gpu-configs.csv"; runcross; eq "no meta: exit" "$rc" 2
newcross d; runcross; eq "no trace: exit" "$rc" 2; has "no trace: reason" "$out" "^SKIP crossover: no supplied trace at "
newcross e; { echo "$HEADER"; echo "x,triton,cpu,1,8192,0,rate 200,200,1,1,2,3,10,0,0.6,0.8,accepted"; } > "$CRL/traces/m3/gpu-configs.csv"
runcross; eq "no concurrency loads: exit" "$rc" 1; has "no concurrency loads: reason" "$out" "^FAIL crossover: .*no rows with a load of the form"

printf '%s tests, %s failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
