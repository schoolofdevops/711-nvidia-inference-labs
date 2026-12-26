#!/usr/bin/env python3
"""Write tiny stand-ins for the encoder's and the reranker's Hugging Face files, for tests only (no download).

DIR/embedder/onnx/model.onnx, DIR/embedder/tokenizer.json   the stock layout: three inputs, token-level output [b, s, 8]
DIR/reranker/onnx/model.onnx, DIR/reranker/tokenizer.json   three inputs, output logits [b, 1]
Both tokenizers are word-level over the words of corpus.jsonl, so queries and passages share a vocabulary.
usage: uv run --no-project --with onnx --with numpy --with 'tokenizers<1' python make_toy_search.py DIR CORPUS
"""
import json
import os
import re
import sys

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper
from tokenizers import Tokenizer, models, normalizers, pre_tokenizers

out, corpus = sys.argv[1], sys.argv[2]
words = {"[UNK]": 0, "[PAD]": 1}
for line in open(corpus):
    for w in re.findall(r"\w+|[^\w\s]+", json.loads(line)["text"].lower()):
        words.setdefault(w, len(words))
for w in re.findall(r"\w+", open(os.path.join(os.path.dirname(corpus), "queries.json")).read().lower()):
    words.setdefault(w, len(words))
V = max(len(words), 3000)  # prepare_onnx.py probes the graph with ids between 1000 and 2000


def tokenizer(path):
    tok = Tokenizer(models.WordLevel(words, unk_token="[UNK]"))
    tok.normalizer = normalizers.Lowercase()
    tok.pre_tokenizer = pre_tokenizers.Whitespace()
    tok.save(path)


def three_inputs():
    return [helper.make_tensor_value_info(n, TensorProto.INT64, ["batch_size", "sequence_length"])
            for n in ("input_ids", "attention_mask", "token_type_ids")]


def save(model, path):
    model.ir_version = 8
    onnx.checker.check_model(model)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    onnx.save(model, path)


rng = np.random.default_rng(7)
# embedder: Gather(table) + token_type_ids as float
table = rng.normal(size=(V, 8)).astype(np.float32)
hid = helper.make_tensor_value_info("last_hidden_state", TensorProto.FLOAT, ["batch_size", "sequence_length", 8])
g = helper.make_graph([
    helper.make_node("Gather", ["emb", "input_ids"], ["g"]),
    helper.make_node("Cast", ["token_type_ids"], ["tt"], to=TensorProto.FLOAT),
    helper.make_node("Unsqueeze", ["tt", "ax2"], ["tt3"]),
    helper.make_node("Add", ["g", "tt3"], ["last_hidden_state"]),
], "toy-embedder", three_inputs(), [hid],
    [numpy_helper.from_array(table, "emb"), numpy_helper.from_array(np.array([2], np.int64), "ax2")])
save(helper.make_model(g, opset_imports=[helper.make_opsetid("", 13)]), os.path.join(out, "embedder/onnx/model.onnx"))
tokenizer(os.path.join(out, "embedder/tokenizer.json"))

# reranker: score = sum over the unmasked tokens of a learned number, plus the token types
w = rng.normal(size=(V, 1)).astype(np.float32)
logits = helper.make_tensor_value_info("logits", TensorProto.FLOAT, ["batch_size", 1])
g = helper.make_graph([
    helper.make_node("Gather", ["w", "input_ids"], ["g"]),
    helper.make_node("Cast", ["attention_mask"], ["mf"], to=TensorProto.FLOAT),
    helper.make_node("Unsqueeze", ["mf", "ax2"], ["m3"]),
    helper.make_node("Mul", ["g", "m3"], ["gm"]),
    helper.make_node("Cast", ["token_type_ids"], ["tf"], to=TensorProto.FLOAT),
    helper.make_node("Unsqueeze", ["tf", "ax2"], ["t3"]),
    helper.make_node("Add", ["gm", "t3"], ["gt"]),
    helper.make_node("ReduceSum", ["gt", "ax1"], ["logits"], keepdims=0),
], "toy-reranker", three_inputs(), [logits],
    [numpy_helper.from_array(w, "w"), numpy_helper.from_array(np.array([2], np.int64), "ax2"),
     numpy_helper.from_array(np.array([1], np.int64), "ax1")])
save(helper.make_model(g, opset_imports=[helper.make_opsetid("", 13)]), os.path.join(out, "reranker/onnx/model.onnx"))
tokenizer(os.path.join(out, "reranker/tokenizer.json"))
print("wrote", out)
