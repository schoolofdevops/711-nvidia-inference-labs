#!/usr/bin/env bash
# The engine's config.pbtxt: a TensorRT plan, 64-bit integer ids in, one 384-wide vector out, batching up to the profile's maximum.
ID=m4-config-embedder-trt
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/models/embedder_trt/config.pbtxt"
[[ -s "$f" ]] || fail "models/embedder_trt/config.pbtxt is missing or empty"
c="$(compact "$f")"
has() { [[ "$c" == *"$1"* ]]; }
has 'name:"embedder_trt"' || fail "the name is not \"embedder_trt\" (it must equal the folder name)"
has 'platform:"tensorrt_plan"' || fail 'platform should be "tensorrt_plan": an engine is loaded by the TensorRT platform, not a backend name'
mb="$(printf '%s' "$c" | sed -n 's/.*max_batch_size:\([0-9][0-9]*\).*/\1/p' | head -n 1)"
[[ -n "$mb" && "$mb" -gt 0 ]] || fail "max_batch_size should be above 0: the engine was built with a batch dimension"
[[ "$mb" -le 32 ]] || fail "max_batch_size is $mb but the engine's profile allows a batch of 32 at most (the largest batch in its shape profile)"
for n in input_ids attention_mask; do
  t="$(tensor "$c" "$n")"
  [[ -n "$t" ]] || fail "there is no input named \"$n\""
  [[ "$t" == *"data_type:TYPE_INT64"* ]] || fail "$n should be TYPE_INT64 (the engine keeps the ONNX file's 64-bit integers); the config says: $t"
  [[ "$t" == *"dims:[-1]"* ]] || fail "$n should have dims [ -1 ]: the sequence length varies inside the profile and the batch dimension is not written; the config says: $t"
done
t="$(tensor "$c" embedding)"
[[ -n "$t" ]] || fail 'there is no output named "embedding"'
[[ "$t" == *"data_type:TYPE_FP32"* ]] || fail "embedding should be TYPE_FP32; the config says: $t"
[[ "$t" == *"dims:[384]"* ]] || fail "embedding should have dims [ 384 ], the width of this encoder's vectors; the config says: $t"
has 'KIND_GPU' || fail "the instance group should be KIND_GPU: an engine runs only on a GPU"
pass
