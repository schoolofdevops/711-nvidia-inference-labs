#!/usr/bin/env bash
# results/m2/embedding.json holds vectors from the served encoder: width 384, one unit-length vector a sentence.
ID=m2-embedding
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m2/embedding.json"
[[ -s "$f" ]] || fail "no results/m2/embedding.json yet; run data/embedder/embed.py against the running server"
envelope "$f"
jq -e '.path == "cpu"' "$f" > /dev/null 2>&1 || fail "path is $(jq -r .path "$f"), this module's results are made on the cpu path"
jq -e '.model == "embedder_onnx"' "$f" > /dev/null 2>&1 || fail "the vectors are not from embedder_onnx"
jq -e '.width == 384' "$f" > /dev/null 2>&1 || fail "the embedding width is $(jq .width "$f"), the encoder's width is 384"
jq -e '.sample_size >= 2 and .errors == 0 and (.vectors | length) == .sample_size' "$f" > /dev/null 2>&1 \
  || fail "the file should hold at least 2 sentences, no errors, and one vector for each sentence"
jq -e 'all(.vectors[]; length == 384)' "$f" > /dev/null 2>&1 || fail "a vector is not 384 values long"
jq -e '[.vectors[] | (map(. * .) | add | sqrt) | (. - 1) | fabs] | max < 0.001' "$f" > /dev/null 2>&1 \
  || fail "a vector is not unit length (its norm is more than 0.001 from 1): the pooling and normalisation are part of the served model"
pass
