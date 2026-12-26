#!/usr/bin/env python3
"""Write a tiny stand-in for the sentence encoder's Hugging Face files, for tests only (no large download).

DIR/onnx/model.onnx   a graph with the stock file's three inputs (input_ids, attention_mask, token_type_ids) and a
                      token-level output last_hidden_state [batch, sequence, 8]; token_type_ids must be fed
DIR/tokenizer.json    a word-level tokenizer over a few words
usage: uv run --no-project --with onnx --with numpy --with 'tokenizers<1' python make_toy_files.py DIR
"""
import os
import sys

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper
from tokenizers import Tokenizer, models, normalizers, pre_tokenizers

out = sys.argv[1]
os.makedirs(os.path.join(out, "onnx"), exist_ok=True)

table = np.random.default_rng(7).normal(size=(3000, 8)).astype(np.float32)
ids = helper.make_tensor_value_info("input_ids", TensorProto.INT64, ["batch_size", "sequence_length"])
mask = helper.make_tensor_value_info("attention_mask", TensorProto.INT64, ["batch_size", "sequence_length"])
tti = helper.make_tensor_value_info("token_type_ids", TensorProto.INT64, ["batch_size", "sequence_length"])
hid = helper.make_tensor_value_info("last_hidden_state", TensorProto.FLOAT, ["batch_size", "sequence_length", 8])
nodes = [
    helper.make_node("Gather", ["emb", "input_ids"], ["g"]),
    helper.make_node("Cast", ["token_type_ids"], ["tt"], to=TensorProto.FLOAT),
    helper.make_node("Unsqueeze", ["tt", "ax2"], ["tt3"]),
    helper.make_node("Add", ["g", "tt3"], ["last_hidden_state"]),
]
graph = helper.make_graph(nodes, "toy", [ids, mask, tti], [hid],
                          [numpy_helper.from_array(table, "emb"), numpy_helper.from_array(np.array([2], np.int64), "ax2")])
model = helper.make_model(graph, opset_imports=[helper.make_opsetid("", 13)])
model.ir_version = 8
onnx.checker.check_model(model)
onnx.save(model, os.path.join(out, "onnx", "model.onnx"))

words = ["[UNK]", "parcel", "delayed", "track", "order", "refund", "policy", "for", "damaged", "items"]
tok = Tokenizer(models.WordLevel({w: i for i, w in enumerate(words)}, unk_token="[UNK]"))
tok.normalizer = normalizers.Lowercase()
tok.pre_tokenizer = pre_tokenizers.Whitespace()
tok.save(os.path.join(out, "tokenizer.json"))
print("wrote", out)
