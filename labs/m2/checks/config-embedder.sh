#!/usr/bin/env bash
# The encoder's config.pbtxt describes an ONNX Runtime model on CPU with token ids in and one vector out.
ID=m2-config-embedder
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/models/embedder_onnx/config.pbtxt"
[[ -s "$f" ]] || fail "models/embedder_onnx/config.pbtxt is missing or empty"
c="$(compact "$f")"
has() { [[ "$c" == *"$1"* ]]; }
has 'name:"embedder_onnx"' || fail "the name is not \"embedder_onnx\" (it must equal the folder name)"
has 'backend:"onnxruntime"' || fail 'backend should be "onnxruntime"'
printf '%s' "$c" | grep -Eq 'max_batch_size:[1-9][0-9]*' || fail "max_batch_size should be above 0: the encoder takes a batch of sentences"
for n in input_ids attention_mask; do
  t="$(tensor "$c" "$n")"
  [[ -n "$t" ]] || fail "there is no input named \"$n\""
  [[ "$t" == *"data_type:TYPE_INT64"* ]] || fail "$n should be TYPE_INT64 (the file takes 64-bit integers); the config says: $t"
  [[ "$t" == *"dims:[-1]"* ]] || fail "$n should have dims [ -1 ]: one dimension of any length, because the batch dimension is not written; the config says: $t"
done
t="$(tensor "$c" embedding)"
[[ -n "$t" ]] || fail 'there is no output named "embedding"'
[[ "$t" == *"data_type:TYPE_FP32"* ]] || fail "embedding should be TYPE_FP32; the config says: $t"
[[ "$t" == *"dims:[384]"* ]] || fail "embedding should have dims [ 384 ], the width of this encoder's vectors; the config says: $t"
has 'KIND_CPU' || fail "the instance group should be KIND_CPU on the CPU path"
pass
