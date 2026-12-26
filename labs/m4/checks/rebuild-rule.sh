#!/usr/bin/env bash
# results/m4/rebuild-rule.md: the rule names every fact an engine is compiled for.
ID=m4-rebuild-rule
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/results/m4/rebuild-rule.md"
[[ -f "$f" ]] || fail "no results/m4/rebuild-rule.md yet; write the rule (the lab page names the file)"
[[ -s "$f" ]] || fail "results/m4/rebuild-rule.md is empty"
need grep
has() { grep -Eiq -- "$1" "$f"; }
has 'onnx|model file|model weights|the model' || fail "the rule does not mention the model the engine is compiled from (the ONNX file): a changed model needs a new engine"
has 'tensorrt|builder|trtexec|build image|builder image' || fail "the rule does not mention the builder (the TensorRT image or build that compiled it)"
has 'triton|server image|serving image|loads it|loader' || fail "the rule does not mention the server that loads the engine (the Triton image): the engine must be readable by it"
has 'gpu|compute capability|architecture' || fail "the rule does not mention the GPU: an engine is compiled for one GPU model"
has 'profile|shape|batch|sequence length' || fail "the rule does not mention the shape profile: the sizes the engine accepts are fixed at build time"
has 'digest|image|build id|build number|b6[0-9]' || fail "the rule should say how to tell two builds apart (the image digest or build id); two TensorRT builds can print the same version number"
pass
