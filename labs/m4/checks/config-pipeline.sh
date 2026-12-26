#!/usr/bin/env bash
# The ensemble's config.pbtxt: one text query in, K passage ids and scores out, four steps in order, every tensor connected.
ID=m4-config-pipeline
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/models/search_pipeline/config.pbtxt"
[[ -s "$f" ]] || fail "models/search_pipeline/config.pbtxt is missing or empty"
c="$(compact "$f")"
has() { [[ "$c" == *"$1"* ]]; }
has 'name:"search_pipeline"' || fail "the name is not \"search_pipeline\" (it must equal the folder name)"
has 'platform:"ensemble"' || fail 'platform should be "ensemble"'
printf '%s' "$c" | grep -Eq 'max_batch_size:0' || fail "max_batch_size should be 0 for the ensemble: the tokenizer and the lookup take one query at a time, the batch dimension appears inside the pipeline"
t="$(tensor "$c" query)"
[[ "$t" == *"data_type:TYPE_STRING"* && "$t" == *"dims:[1]"* ]] || fail "the input query should be TYPE_STRING with dims [ 1 ]; the config says: $t"
t="$(tensor "$c" passage_ids)"
[[ "$t" == *"data_type:TYPE_INT64"* && "$t" == *"dims:[8]"* ]] || fail "the output passage_ids should be TYPE_INT64 with dims [ 8 ] (K = 8 candidates); the config says: $t"
t="$(tensor "$c" scores)"
[[ "$t" == *"data_type:TYPE_FP32"* && "$t" == *"dims:[8,1]"* ]] || fail "the output scores should be TYPE_FP32 with dims [ 8, 1 ] (one score for each candidate); the config says: $t"
# the steps, in order
steps="$(printf '%s' "$c" | grep -o 'model_name:"[a-z_]*"' | sed 's/model_name:"\(.*\)"/\1/' | tr '\n' ' ')"
want=("query_tokenizer" "embedder_trt" "index_lookup" "reranker")
read -r -a have <<< "$steps"
for i in 0 1 2 3; do
  [[ "${have[$i]:-}" == "${want[$i]}" ]] || fail "step $((i + 1)) should be ${want[$i]}; the steps in the file are: ${steps:-none} (the second step must be embedder_trt, the engine, not embedder_onnx)"
done
[[ ${#have[@]} -eq 4 ]] || fail "the pipeline should have exactly 4 steps; the file has ${#have[@]}: $steps"
# every tensor a step reads is either the ensemble's input or the output of an earlier step
produced=" query "
body="$(printf '%s' "$c" | sed 's/{model_name/\n{model_name/g' | grep '^{model_name')"
n=0
while IFS= read -r step; do
  n=$((n + 1))
  for v in $(printf '%s' "$step" | grep -o 'input_map{key:"[a-z_]*"value:"[a-z_]*"' | sed 's/.*value:"\(.*\)"/\1/'); do
    [[ "$produced" == *" $v "* ]] || fail "step $n reads the tensor \"$v\" but no earlier step produces it (a name in value: must match an earlier output_map value); check pair_mask and pair_ids especially"
  done
  for v in $(printf '%s' "$step" | grep -o 'output_map{key:"[a-z_]*"value:"[a-z_]*"' | sed 's/.*value:"\(.*\)"/\1/'); do produced="$produced$v "; done
done <<< "$body"
for out in passage_ids scores; do
  [[ "$produced" == *" $out "* ]] || fail "no step produces the ensemble output \"$out\"; an output_map value must equal the ensemble's output name"
done
pass
