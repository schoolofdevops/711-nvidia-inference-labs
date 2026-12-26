#!/usr/bin/env bash
# Tests for the module 4 check scripts. No Triton and no GPU: the files are built from the supplied solution and from stand-in
# result files, docker and nvidia-smi are stubs, and the real build log of the probe batch stands in for the log of trtexec.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/m4/checks/checks.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LABS="$(cd "$HERE/../.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }

# fresh: a nv-lab folder at the end of the lab: the solution's models, stand-in model and engine files, a manifest made by
# the real scripts/build-manifest.sh, the result files the lab leaves, and docker and nvidia-smi stubs.
fresh() {
  T="$(mktemp -d)"; L="$T/labs"; N="$L/nv-lab"; mkdir -p "$N/models" "$N/data/search" "$N/results/m4" "$N/scripts" "$N/engines" "$N/decision" "$T/bin"
  cp -R "$LABS/m4/solution/models/." "$N/models/"
  mkdir -p "$N/models/embedder_onnx/1" "$N/models/embedder_trt/1" "$N/models/reranker/1"
  echo "stand-in encoder file" > "$N/models/embedder_onnx/1/model.onnx"; echo "stand-in engine file" > "$N/models/embedder_trt/1/model.plan"
  cp "$N/models/embedder_trt/1/model.plan" "$N/engines/embedder_fp32.plan"; echo "stand-in reranker" > "$N/models/reranker/1/model.onnx"
  cp "$LABS/nv-lab/scripts/"{build-manifest.sh,engine-check.sh} "$N/scripts/"; cp "$LABS/nv-lab/data/search/pipeline.json" "$N/data/search/"
  mkdir -p "$L/m4/faults"; cp -R "$LABS/m4/faults/." "$L/m4/faults/"; cp "$LABS/nv-lab/scripts/fault.sh" "$N/scripts/"
  printf 'TRITON_IMAGE=example.test/triton@sha256:aaa\nTENSORRT_IMAGE=example.test/tensorrt@sha256:bbb\n' > "$N/pins.env"
  cp "$LABS/nv-lab/tests/support/trtexec-build-b63.log" "$N/results/m4/build.log"
  printf '#!/usr/bin/env bash\ncase "$*" in *compute_cap*) echo "NVIDIA L4, 8.9, 580.196.07" ;; *) echo "NVIDIA L4" ;; esac\n' > "$T/bin/nvidia-smi"; chmod +x "$T/bin/nvidia-smi"
  ln -s "$(command -v jq)" "$T/bin/jq"
  (cd "$N" && env -i PATH="$T/bin:/usr/bin:/bin" NV_LAB="$N" bash scripts/build-manifest.sh > /dev/null)
  local env='{origin:"learner-run",path:"one-gpu",gpu:"NVIDIA L4",pins_sha:"x",seed:null,started_at:"2026-12-25T10:00:00Z"}'
  jq -n "$env + {sample_size:16,errors:0,reference:\"embedder_onnx\",model:\"embedder_trt\",tolerance:{max_abs_diff:0.001,min_cosine:0.9999},max_abs_diff:0.0001,min_cosine:0.9999998,passed:true,rows:[range(0;16)|{n:.}]}" > "$N/results/m4/agreement.json"
  jq -n "$env + {sample_size:10,errors:0,model:\"search_pipeline\",top:3,rule:\"r\",matches:10,all_match:true,queries:[range(0;10)|{id:\"q\(.)\",match:true}]}" > "$N/results/m4/retrieval.json"
  printf 'step,mean_ms,p95_ms,share,sample_size\nquery_tokenizer,0.600,0.900,0.0900,200\nembedder_trt,1.100,1.500,0.1650,200\nindex_lookup,1.500,2.000,0.2250,200\nreranker,3.500,4.200,0.5200,200\nsearch_pipeline,6.100,7.500,,200\n' > "$N/results/m4/steps.csv"
  jq -n "$env + {sample_size:200,errors:0,file:\"steps.csv\",warmup:20}" > "$N/results/m4/steps.csv.meta.json"
  printf 'step,mean_ms,p95_ms,share,sample_size\nquery_tokenizer,41.200,42.000,0.8300,200\nembedder_trt,1.100,1.500,0.0220,200\nindex_lookup,1.500,2.000,0.0300,200\nreranker,3.500,4.200,0.0700,200\nsearch_pipeline,47.100,48.500,,200\n' > "$N/results/m4/steps-slow.csv"
  jq -n "$env + {sample_size:200,errors:0,file:\"steps-slow.csv\",warmup:20}" > "$N/results/m4/steps-slow.csv.meta.json"
  cat > "$N/results/m4/rebuild-rule.md" <<'EOS'
# When the embedder engine must be rebuilt

Rebuild when any one of these changes, because the engine is compiled for exactly that combination:

- the ONNX model file (its hash), since the engine is a compiled copy of it
- the TensorRT image that builds it (compare the image digest, not the version number: two builds print the same version)
- the Triton server image that loads it, which must be the build that can read the file
- the GPU model (a different compute capability needs a different engine)
- the shape profile or the precision, which are fixed at build time
EOS
  cat > "$N/decision/triton.md" <<'EOS'
---
product: triton
measurements:
  - results/m3/configs.csv
  - results/m4/agreement.json
  - results/m4/retrieval.json
  - results/m4/steps.csv
---
# Triton decision record

## Module 3

(written by module 3)

## Module 4

The embedder compiled to a TensorRT engine agrees with the ONNX model within 0.001 (results/m4/agreement.json).
The search pipeline is a Triton ensemble and its top 3 matches the reference on 10 queries (results/m4/retrieval.json).
In the measured run the reranker owns the largest share of the pipeline's time (results/m4/steps.csv).
Rule: rebuild the engine when the model, the builder image, the server image, the GPU, the profile or the precision changes
(results/m4/rebuild-rule.md).
EOS
  : > "$T/containers"
  printf '#!/usr/bin/env bash\ncase "$1" in ps) cat "%s/containers" ;; *) exit 9 ;; esac\n' "$T" > "$T/bin/docker"; chmod +x "$T/bin/docker"
}
run() { # run <script>   output in $out, exit code in $rc
  out="$(env -i PATH="$T/bin:/usr/bin:/bin" NV_LABS="$L" NV_LAB="$N" bash "$HERE/$1" 2>&1)"; rc=$?
}
okcase() { run "$1"; eq "$2 exit" "$rc" 0; eq "$2 line" "$out" "PASS $3"; }
failcase() { run "$1"; eq "$2 exit" "$rc" 1; has "$2 reason" "$out" "^FAIL $3: .*$4"; }
skipcase() { run "$1"; eq "$2 exit" "$rc" 2; has "$2 reason" "$out" "^SKIP $3: .*$4"; }
edit() { sed -i.bak "$1" "$2" && rm -f "$2.bak"; }
jedit() { jq "$1" "$2" > "$2.tmp" && mv "$2.tmp" "$2"; }

# ---- engine-manifest -----------------------------------------------------------------------------------------------
fresh; okcase engine-manifest.sh "manifest ok" m4-engine-manifest
fresh; rm "$N/engines/build-manifest.json"; skipcase engine-manifest.sh "manifest missing" m4-engine-manifest "no engines/build-manifest.json"
fresh; jedit '.built = false' "$N/engines/build-manifest.json"; skipcase engine-manifest.sh "manifest recipe only" m4-engine-manifest "recipe"
fresh; echo "another model" > "$N/models/embedder_onnx/1/model.onnx"; failcase engine-manifest.sh "manifest onnx changed" m4-engine-manifest "differs onnx: the model file has changed"
fresh; echo "tampered" > "$N/engines/embedder_fp32.plan"; failcase engine-manifest.sh "manifest engine changed" m4-engine-manifest "REBUILD"
fresh; rm "$N/models/embedder_trt/1/model.plan"; failcase engine-manifest.sh "manifest engine not in the model folder" m4-engine-manifest "models/embedder_trt/1/model.plan is missing"
fresh; echo "other" > "$N/models/embedder_trt/1/model.plan"; failcase engine-manifest.sh "manifest model folder holds another file" m4-engine-manifest "is not the engine"

# ---- config-embedder-trt -------------------------------------------------------------------------------------------
fresh; okcase config-embedder-trt.sh "trt config ok" m4-config-embedder-trt
fresh; cat > "$N/models/embedder_trt/config.pbtxt" <<'EOS'
name: "embedder_trt" platform: "tensorrt_plan" max_batch_size: 32
input [ { name: "input_ids" data_type: TYPE_INT64 dims: [ -1 ] }, { name: "attention_mask" data_type: TYPE_INT64 dims: [ -1 ] } ]
output [ { name: "embedding" data_type: TYPE_FP32 dims: [ 384 ] } ]
instance_group [ { count: 1 kind: KIND_GPU } ]
EOS
okcase config-embedder-trt.sh "trt config laid out differently" m4-config-embedder-trt
fresh; rm "$N/models/embedder_trt/config.pbtxt"; failcase config-embedder-trt.sh "trt config missing" m4-config-embedder-trt "config.pbtxt is missing"
fresh; edit 's/tensorrt_plan/onnxruntime_onnx/' "$N/models/embedder_trt/config.pbtxt"; failcase config-embedder-trt.sh "trt config wrong platform" m4-config-embedder-trt "platform"
fresh; edit 's/name: "input_ids" data_type: TYPE_INT64/name: "input_ids" data_type: TYPE_INT32/;/input_ids/,/}/s/TYPE_INT64/TYPE_INT32/' "$N/models/embedder_trt/config.pbtxt"; failcase config-embedder-trt.sh "trt config int32 ids" m4-config-embedder-trt "input_ids should be TYPE_INT64"
fresh; edit 's/dims: \[ 384 \]/dims: [ 768 ]/' "$N/models/embedder_trt/config.pbtxt"; failcase config-embedder-trt.sh "trt config wrong width" m4-config-embedder-trt "embedding should have dims"
fresh; edit 's/KIND_GPU/KIND_CPU/' "$N/models/embedder_trt/config.pbtxt"; failcase config-embedder-trt.sh "trt config cpu instance" m4-config-embedder-trt "KIND_GPU"
fresh; edit 's/max_batch_size: 32/max_batch_size: 0/' "$N/models/embedder_trt/config.pbtxt"; failcase config-embedder-trt.sh "trt config no batching" m4-config-embedder-trt "max_batch_size"
fresh; edit 's/max_batch_size: 32/max_batch_size: 64/' "$N/models/embedder_trt/config.pbtxt"; failcase config-embedder-trt.sh "trt config batch above the profile" m4-config-embedder-trt "profile"
fresh; edit 's/name: "embedder_trt"/name: "embedder"/' "$N/models/embedder_trt/config.pbtxt"; failcase config-embedder-trt.sh "trt config wrong name" m4-config-embedder-trt "folder name"

# ---- config-pipeline -----------------------------------------------------------------------------------------------
fresh; okcase config-pipeline.sh "pipeline config ok" m4-config-pipeline
fresh; rm "$N/models/search_pipeline/config.pbtxt"; failcase config-pipeline.sh "pipeline config missing" m4-config-pipeline "config.pbtxt is missing"
fresh; edit 's/platform: "ensemble"/platform: "onnxruntime_onnx"/' "$N/models/search_pipeline/config.pbtxt"; failcase config-pipeline.sh "pipeline wrong platform" m4-config-pipeline "ensemble"
fresh; edit 's/model_name: "reranker"/model_name: "embedder_onnx"/' "$N/models/search_pipeline/config.pbtxt"; failcase config-pipeline.sh "pipeline wrong step" m4-config-pipeline "step 4"
fresh; edit 's/model_name: "embedder_trt"/model_name: "embedder_onnx"/' "$N/models/search_pipeline/config.pbtxt"; failcase config-pipeline.sh "pipeline uses the ONNX encoder" m4-config-pipeline "embedder_trt"
fresh; edit 's/dims: \[ 8, 1 \]/dims: [ 8 ]/' "$N/models/search_pipeline/config.pbtxt"; failcase config-pipeline.sh "pipeline scores dims" m4-config-pipeline "scores should be"
fresh; edit 's/max_batch_size: 0/max_batch_size: 8/' "$N/models/search_pipeline/config.pbtxt"; failcase config-pipeline.sh "pipeline batched" m4-config-pipeline "max_batch_size"
fresh; edit 's/data_type: TYPE_STRING dims: \[ 1 \]/data_type: TYPE_STRING dims: [ -1 ]/' "$N/models/search_pipeline/config.pbtxt"; failcase config-pipeline.sh "pipeline query dims" m4-config-pipeline "query"
fresh; edit 's/input_map { key: "pair_attention_mask" value: "pair_mask" }/input_map { key: "pair_attention_mask" value: "pair_masks" }/' "$N/models/search_pipeline/config.pbtxt"; failcase config-pipeline.sh "pipeline unmatched tensor" m4-config-pipeline "pair_mask"

# ---- agreement -----------------------------------------------------------------------------------------------------
fresh; okcase agreement.sh "agreement ok" m4-agreement
fresh; rm "$N/results/m4/agreement.json"; failcase agreement.sh "agreement missing" m4-agreement "no results/m4/agreement.json"
fresh; jedit 'del(.origin)' "$N/results/m4/agreement.json"; failcase agreement.sh "agreement envelope" m4-agreement "origin"
fresh; jedit '.path = "cpu"' "$N/results/m4/agreement.json"; failcase agreement.sh "agreement wrong path" m4-agreement "one-gpu"
fresh; jedit '.passed = false' "$N/results/m4/agreement.json"; failcase agreement.sh "agreement not passed" m4-agreement "passed"
fresh; jedit '.max_abs_diff = 0.01' "$N/results/m4/agreement.json"; failcase agreement.sh "agreement outside tolerance although marked passed" m4-agreement "outside the tolerance"
fresh; jedit '.min_cosine = 0.99' "$N/results/m4/agreement.json"; failcase agreement.sh "agreement cosine outside" m4-agreement "outside the tolerance"
fresh; jedit '.tolerance.max_abs_diff = 0.1' "$N/results/m4/agreement.json"; failcase agreement.sh "agreement loosened tolerance" m4-agreement "looser"
fresh; jedit '.model = "embedder_onnx"' "$N/results/m4/agreement.json"; failcase agreement.sh "agreement wrong model" m4-agreement "embedder_trt"
fresh; jedit '.sample_size = 2' "$N/results/m4/agreement.json"; failcase agreement.sh "agreement too few sentences" m4-agreement "sentences"
fresh; jedit '.errors = 1' "$N/results/m4/agreement.json"; failcase agreement.sh "agreement errors" m4-agreement "errors"
fresh; jedit '.max_abs_diff = 0' "$N/results/m4/agreement.json"; failcase agreement.sh "agreement exactly zero" m4-agreement "exactly 0"

# ---- rebuild-rule --------------------------------------------------------------------------------------------------
fresh; okcase rebuild-rule.sh "rule ok" m4-rebuild-rule
fresh; rm "$N/results/m4/rebuild-rule.md"; failcase rebuild-rule.sh "rule missing" m4-rebuild-rule "no results/m4/rebuild-rule.md"
fresh; : > "$N/results/m4/rebuild-rule.md"; failcase rebuild-rule.sh "rule empty" m4-rebuild-rule "empty"
fresh; edit '/GPU/d' "$N/results/m4/rebuild-rule.md"; failcase rebuild-rule.sh "rule without the GPU" m4-rebuild-rule "GPU"
fresh; edit '/TensorRT image/d' "$N/results/m4/rebuild-rule.md"; failcase rebuild-rule.sh "rule without the builder" m4-rebuild-rule "builder"
fresh; edit '/Triton server image/d' "$N/results/m4/rebuild-rule.md"; failcase rebuild-rule.sh "rule without the server" m4-rebuild-rule "server"
fresh; edit '/ONNX/d' "$N/results/m4/rebuild-rule.md"; failcase rebuild-rule.sh "rule without the model" m4-rebuild-rule "model"
fresh; edit '/shape profile/d' "$N/results/m4/rebuild-rule.md"; failcase rebuild-rule.sh "rule without the profile" m4-rebuild-rule "profile"
fresh; printf 'Rebuild when the TensorRT version number changes.\n' > "$N/results/m4/rebuild-rule.md"; failcase rebuild-rule.sh "rule that keys on the version number only" m4-rebuild-rule "the model the engine is compiled from"

# ---- retrieval -----------------------------------------------------------------------------------------------------
fresh; okcase retrieval.sh "retrieval ok" m4-retrieval
fresh; rm "$N/results/m4/retrieval.json"; failcase retrieval.sh "retrieval missing" m4-retrieval "no results/m4/retrieval.json"
fresh; jedit '.all_match = false | .matches = 9 | .queries[2].match = false' "$N/results/m4/retrieval.json"; failcase retrieval.sh "retrieval one differs" m4-retrieval "q2"
fresh; jedit '.path = "cpu"' "$N/results/m4/retrieval.json"; failcase retrieval.sh "retrieval wrong path" m4-retrieval "one-gpu"
fresh; jedit '.sample_size = 3 | .queries = .queries[0:3]' "$N/results/m4/retrieval.json"; failcase retrieval.sh "retrieval too few queries" m4-retrieval "10 queries"
fresh; jedit '.model = "embedder_trt"' "$N/results/m4/retrieval.json"; failcase retrieval.sh "retrieval not the pipeline" m4-retrieval "search_pipeline"
fresh; jedit '.errors = 2' "$N/results/m4/retrieval.json"; failcase retrieval.sh "retrieval errors" m4-retrieval "errors"
fresh; jedit '.top = 1' "$N/results/m4/retrieval.json"; failcase retrieval.sh "retrieval top one only" m4-retrieval "top"

# ---- steps ---------------------------------------------------------------------------------------------------------
fresh; okcase steps.sh "steps ok" m4-steps
fresh; rm "$N/results/m4/steps.csv"; failcase steps.sh "steps missing" m4-steps "no results/m4/steps.csv"
fresh; edit 's/^step,mean_ms,p95_ms,share,sample_size/step,mean,p95,share,n/' "$N/results/m4/steps.csv"; failcase steps.sh "steps header" m4-steps "header"
fresh; edit '/^reranker/d' "$N/results/m4/steps.csv"; failcase steps.sh "steps missing a step" m4-steps "reranker"
fresh; edit 's/,200$/,10/' "$N/results/m4/steps.csv"; failcase steps.sh "steps few samples" m4-steps "samples"
fresh; edit 's/0.5200/0.9000/' "$N/results/m4/steps.csv"; failcase steps.sh "steps shares do not add up" m4-steps "add up"
fresh; edit 's/^embedder_trt,1.100,1.500/embedder_trt,1.100,0.500/' "$N/results/m4/steps.csv"; failcase steps.sh "steps p95 below the mean" m4-steps "p95"
fresh; rm "$N/results/m4/steps.csv.meta.json"; failcase steps.sh "steps no envelope" m4-steps "steps.csv.meta.json"
fresh; jedit '.path = "cpu"' "$N/results/m4/steps.csv.meta.json"; failcase steps.sh "steps wrong path" m4-steps "one-gpu"

# ---- slow-step-found -----------------------------------------------------------------------------------------------
fresh; okcase slow-step-found.sh "slow step ok" m4-slow-step-found
fresh; rm "$N/results/m4/steps-slow.csv"; failcase slow-step-found.sh "slow step missing" m4-slow-step-found "no results/m4/steps-slow.csv"
fresh; printf 'step,mean_ms,p95_ms,share,sample_size\nquery_tokenizer,0.600,0.900,0.0900,200\nembedder_trt,1.100,1.500,0.1650,200\nindex_lookup,1.500,2.000,0.2250,200\nreranker,3.500,4.200,0.5200,200\nsearch_pipeline,6.100,7.500,,200\n' > "$N/results/m4/steps-slow.csv"; failcase slow-step-found.sh "slow step same as normal" m4-slow-step-found "query_tokenizer"
fresh; mkdir -p "$N/models/query_tokenizer/1"; echo 40 > "$N/models/query_tokenizer/1/slow_ms"; failcase slow-step-found.sh "slow step fault still on" m4-slow-step-found "fault.sh pipeline-slow-tokenizer off"
fresh; rm "$N/results/m4/steps.csv"; failcase slow-step-found.sh "slow step no normal run" m4-slow-step-found "steps.csv"
fresh; rm "$N/results/m4/steps-slow.csv.meta.json"; failcase slow-step-found.sh "slow step no envelope" m4-slow-step-found "steps-slow.csv.meta.json"
fresh; printf 'step,mean_ms,p95_ms,share,sample_size\nquery_tokenizer,5.000,6.000,0.4000,200\nembedder_trt,1.100,1.500,0.1000,200\nindex_lookup,1.500,2.000,0.1000,200\nreranker,3.500,4.200,0.4000,200\nsearch_pipeline,11.100,12.500,,200\n' > "$N/results/m4/steps-slow.csv"; failcase slow-step-found.sh "slow step only a little slower" m4-slow-step-found "20 ms"

# ---- decision-triton -----------------------------------------------------------------------------------------------
fresh; okcase decision-triton.sh "decision ok" m4-decision-triton
fresh; rm "$N/decision/triton.md"; failcase decision-triton.sh "decision missing" m4-decision-triton "no decision/triton.md"
fresh; edit '/^## Module 4/,$d' "$N/decision/triton.md"; failcase decision-triton.sh "decision no section" m4-decision-triton "## Module 4"
fresh; edit 's/reranker owns/another step owns/' "$N/decision/triton.md"; failcase decision-triton.sh "decision names the wrong step" m4-decision-triton "reranker"
fresh; edit '/^Rule:/,/rebuild-rule.md/d' "$N/decision/triton.md"; failcase decision-triton.sh "decision without the rule" m4-decision-triton "rebuild"
fresh; edit 's#results/m4/agreement.json#the file#' "$N/decision/triton.md"; failcase decision-triton.sh "decision does not cite the agreement" m4-decision-triton "agreement.json"
fresh; edit 's/within 0.001//' "$N/decision/triton.md"; failcase decision-triton.sh "decision without the tolerance" m4-decision-triton "tolerance"
fresh; edit '/^## Module 3/,/^(written by module 3)/d' "$N/decision/triton.md"; okcase decision-triton.sh "decision file without the module 3 section" m4-decision-triton
fresh; printf '## Module 4\n\nThe reranker owns the most time.\n' > "$N/decision/triton.md"; failcase decision-triton.sh "decision section too thin" m4-decision-triton "agreement.json"
# The page's own text lists all four steps in its first paragraph; only the "Time per step" paragraph may satisfy the owner test.
decision_page() { printf '## Module 4\n\nThe embedder agrees within 0.001 (results/m4/agreement.json). The pipeline is an ensemble of tokenizer, embedder, index\nlookup and reranker (results/m4/retrieval.json).\n\nTime per step (results/m4/steps.csv): the %s owns the largest share of the pipeline time.\n\nRule: rebuild the engine when the model, the builder, the server, the GPU or the profile changes.\n' "$1" > "$N/decision/triton.md"; }
swap_owner() { edit 's/^index_lookup,1.500,2.000,0.2250/index_lookup,3.500,4.200,0.5200/; s/^reranker,3.500,4.200,0.5200/reranker,1.500,2.000,0.2250/' "$N/results/m4/steps.csv"; }
fresh; swap_owner; decision_page "reranker"; failcase decision-triton.sh "decision names the reranker, the lookup owns the time" m4-decision-triton "index_lookup"
fresh; swap_owner; decision_page "index lookup"; okcase decision-triton.sh "decision names the index lookup, which owns the time" m4-decision-triton

# ---- server-stopped ------------------------------------------------------------------------------------------------
fresh; okcase server-stopped.sh "stopped ok" m4-server-stopped
fresh; echo "nv-triton" > "$T/containers"; failcase server-stopped.sh "stopped container left" m4-server-stopped "docker rm -f nv-triton"
fresh; rm "$T/bin/docker"; skipcase server-stopped.sh "stopped no docker" m4-server-stopped "docker is not installed"

# ---- optional: scripted-notes --------------------------------------------------------------------------------------
fresh; cat > "$N/results/m4/scripted-notes.md" <<'EOS'
The supplied scripted pipeline (search_pipeline_scripted) is one Python model that calls the four models with BLS.
Difference from the ensemble: the control flow is code, so it can branch or loop (for example, skip the reranker when the
lookup finds no candidate), where the ensemble is a fixed graph that Triton schedules without a Python step.
Cost: a Python model sits in the request path and holds the GIL; the ensemble does not.
EOS
okcase scripted-notes.sh "scripted ok" m4-scripted-notes
fresh; failcase scripted-notes.sh "scripted missing" m4-scripted-notes "no results/m4/scripted-notes.md"
fresh; printf 'It is another way to do it.\n' > "$N/results/m4/scripted-notes.md"; failcase scripted-notes.sh "scripted thin" m4-scripted-notes "BLS"

# ---- optional: profile-bounds --------------------------------------------------------------------------------------
fresh; cat > "$N/results/m4/profile-bounds.txt" <<'EOS'
length 64 batch 8 -> HTTP 200
output shape [8, 384]
length 129 batch 1 -> HTTP 500
unexpected shape for input 'input_ids' of model 'embedder_trt'. model expected the shape of dimension 1 to be between 8 and 128 but received 129
length 5 batch 1 -> HTTP 500
unexpected shape for input 'input_ids' of model 'embedder_trt'. model expected the shape of dimension 1 to be between 8 and 128 but received 5
length 64 batch 33 -> HTTP 400
inference request batch-size must be <= 32 for 'embedder_trt'
EOS
okcase profile-bounds.sh "bounds ok" m4-profile-bounds
fresh; failcase profile-bounds.sh "bounds missing" m4-profile-bounds "no results/m4/profile-bounds.txt"
fresh; printf 'length 64 batch 8 -> HTTP 200\nlength 129 batch 1 -> HTTP 200\n' > "$N/results/m4/profile-bounds.txt"; failcase profile-bounds.sh "bounds accepted a long input" m4-profile-bounds "129"
fresh; printf 'length 64 batch 8 -> HTTP 500\nlength 129 batch 1 -> HTTP 500\nlength 64 batch 33 -> HTTP 400\n' > "$N/results/m4/profile-bounds.txt"; failcase profile-bounds.sh "bounds refused an input inside the profile" m4-profile-bounds "64"

# ---- optional: prev-engine-refused ---------------------------------------------------------------------------------
fresh; cat > "$N/results/m4/prev-engine.log" <<'EOS'
I1225 10:00:01.100000 1 model_lifecycle.cc:478] "loading: embedder_prev:1"
E1225 10:00:01.900000 1 model_lifecycle.cc:654] "failed to load 'embedder_prev' version 1: Internal: unable to load plan file to auto complete config: /models/embedder_prev/1/model.plan"
EOS
okcase prev-engine-refused.sh "prev engine ok" m4-prev-engine-refused
fresh; failcase prev-engine-refused.sh "prev engine missing" m4-prev-engine-refused "no results/m4/prev-engine.log"
fresh; printf 'I1225 10:00:01 "successfully loaded '"'"'embedder_prev'"'"'"\n' > "$N/results/m4/prev-engine.log"; failcase prev-engine-refused.sh "prev engine loaded" m4-prev-engine-refused "unable to load plan file"

# ---- optional: fp16-agreement --------------------------------------------------------------------------------------
fresh; head -c 10 "$N/engines/embedder_fp32.plan" > /dev/null; echo "stand-in engine file, twice as long as the other one is not" > "$N/engines/embedder_fp32.plan"; echo "half" > "$N/engines/embedder_fp16.plan"
jq '.model = "embedder_trt_fp16" | .tolerance = {max_abs_diff: 0.002, min_cosine: 0.999} | .max_abs_diff = 0.00042 | .min_cosine = 0.999997' "$N/results/m4/agreement.json" > "$N/results/m4/agreement-fp16.json"
okcase fp16-agreement.sh "fp16 ok" m4-fp16-agreement
fresh; failcase fp16-agreement.sh "fp16 missing" m4-fp16-agreement "no results/m4/agreement-fp16.json"
fresh; echo "stand-in engine file, long" > "$N/engines/embedder_fp32.plan"; echo "half" > "$N/engines/embedder_fp16.plan"
jq '.model = "embedder_trt_fp16" | .tolerance = {max_abs_diff: 0.002, min_cosine: 0.999} | .max_abs_diff = 0.05 | .min_cosine = 0.999997' "$N/results/m4/agreement.json" > "$N/results/m4/agreement-fp16.json"; failcase fp16-agreement.sh "fp16 outside tolerance" m4-fp16-agreement "outside the tolerance"
jq '.max_abs_diff = 0.0004 | .tolerance.max_abs_diff = 0.5' "$N/results/m4/agreement-fp16.json" > "$N/x" && mv "$N/x" "$N/results/m4/agreement-fp16.json"; failcase fp16-agreement.sh "fp16 loosened tolerance" m4-fp16-agreement "looser"
jq '.tolerance.max_abs_diff = 0.002' "$N/results/m4/agreement-fp16.json" > "$N/x" && mv "$N/x" "$N/results/m4/agreement-fp16.json"; echo "a much longer stand-in for the half precision engine file, bigger than fp32" > "$N/engines/embedder_fp16.plan"; failcase fp16-agreement.sh "fp16 engine not smaller" m4-fp16-agreement "smaller"

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
