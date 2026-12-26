#!/usr/bin/env bash
# The classifier's config.pbtxt describes a tree model on the FIL backend, on CPU, whatever its layout.
ID=m2-config-classifier
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/models/delay_classifier/config.pbtxt"
[[ -s "$f" ]] || fail "models/delay_classifier/config.pbtxt is missing or empty"
c="$(compact "$f")"
has() { [[ "$c" == *"$1"* ]]; }
has 'name:"delay_classifier"' || fail "the name is not \"delay_classifier\" (it must equal the folder name)"
has 'backend:"fil"' || fail 'backend should be "fil", the part of Triton that runs tree models'
printf '%s' "$c" | grep -Eq 'max_batch_size:[1-9][0-9]*' || fail "max_batch_size should be above 0: the classifier takes a batch of rows"
t="$(tensor "$c" input__0)"
[[ -n "$t" ]] || fail 'there is no input named "input__0" (the FIL backend wants exactly that name)'
[[ "$t" == *"data_type:TYPE_FP32"* ]] || fail "input__0 should be TYPE_FP32 (the features are 32-bit floats); the config says: $t"
[[ "$t" == *"dims:[8]"* ]] || fail "input__0 should have dims [ 8 ] (eight features, the batch dimension is not written); the config says: $t"
t="$(tensor "$c" output__0)"
[[ -n "$t" ]] || fail 'there is no output named "output__0"'
[[ "$t" == *"data_type:TYPE_FP32"* ]] || fail "output__0 should be TYPE_FP32; the config says: $t"
has 'key:"threshold"' || fail 'the FIL backend needs a parameter named "threshold"; without it the model does not load'
has 'key:"model_type"' || fail 'there is no "model_type" parameter (xgboost_json for this file)'
has 'KIND_CPU' || fail "the instance group should be KIND_CPU on the CPU path"
pass
