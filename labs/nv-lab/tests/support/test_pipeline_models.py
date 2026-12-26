#!/usr/bin/env python3
"""Runs the two Python models of module 4 (query_tokenizer, index_lookup) against a stand-in for triton_python_backend_utils.
usage: python test_pipeline_models.py MODELS_DIR SEARCH_DIR PREPARED_DIR
  MODELS_DIR    labs/m4/start/models     SEARCH_DIR   a copy of data/search with the tokenizer files, index.npy
Prints 'not ok - ...' for each failure and a last line '<n> tests, <m> failed'."""
import importlib.util
import json
import os
import sys
import time
import types

import numpy as np

models_dir, search_dir = sys.argv[1], sys.argv[2]
sys.path.insert(0, search_dir)


class Tensor:
    def __init__(self, name, arr):
        self.n, self.a = name, np.asarray(arr)

    def name(self):
        return self.n

    def as_numpy(self):
        return self.a


class Request:
    def __init__(self, **inputs):
        self.inputs = {k: Tensor(k, v) for k, v in inputs.items()}


class Response:
    def __init__(self, output_tensors=None, error=None):
        self.t = {o.n: o.a for o in (output_tensors or [])}
        self.error = error


fake = types.ModuleType("triton_python_backend_utils")
fake.Tensor = Tensor
fake.InferenceResponse = Response
fake.TritonError = lambda m: m
fake.get_input_tensor_by_name = lambda r, n: r.inputs[n]
sys.modules["triton_python_backend_utils"] = fake

tests = fails = 0


def check(name, cond):
    global tests, fails
    tests += 1
    if not cond:
        fails += 1
        print("not ok - " + name)


def load(name, tmp):
    folder = os.path.join(models_dir, name)
    spec = importlib.util.spec_from_file_location(name, os.path.join(folder, "1", "model.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    cfg_text = open(os.path.join(folder, "config.pbtxt")).read()
    params = {}
    for line in cfg_text.splitlines():
        line = line.strip()
        if line.startswith('{ key:'):
            k = line.split('"')[1]
            v = line.split('string_value: "')[1].split('"')[0]
            params[k] = {"string_value": v}
    m = mod.TritonPythonModel()
    m.initialize({"model_config": json.dumps({"parameters": params})})
    return m, mod


q = np.array([b"parcel delayed"], dtype=object)

# ---- query_tokenizer
tok, mod = load("query_tokenizer", None)
mod.__dict__  # the model reads its slow_ms file next to its own model.py, which is inside the repository copy
r = tok.execute([Request(query=q)])[0]
check("tokenizer answers", r.error is None)
check("tokenizer pads to 8", r.t["input_ids"].shape == (1, 8) and r.t["attention_mask"].shape == (1, 8))
check("tokenizer mask counts the tokens", int(r.t["attention_mask"].sum()) == 2)
check("tokenizer dtype", r.t["input_ids"].dtype == np.int64)
r = tok.execute([Request(query=np.array([(" ".join(["parcel"] * 300)).encode()], dtype=object))])[0]
check("tokenizer cuts at 128", r.t["input_ids"].shape == (1, 128))
r = tok.execute([Request(query=np.array(["a str query"], dtype=object))])[0]
check("tokenizer accepts a str", r.error is None)
r = tok.execute([Request(query=q), Request(query=q)])
check("tokenizer answers each request", len(r) == 2 and all(x.error is None for x in r))
slow = os.path.join(models_dir, "query_tokenizer", "1", "slow_ms")
open(slow, "w").write("60")
try:
    t0 = time.perf_counter()
    tok.execute([Request(query=q)])
    waited = time.perf_counter() - t0
finally:
    os.remove(slow)
check("the delay file slows each request", waited >= 0.05)
t0 = time.perf_counter()
tok.execute([Request(query=q)])
check("removing the delay file speeds it up again", time.perf_counter() - t0 < 0.05)
r = tok.execute([Request(query=np.array([], dtype=object))])[0]
check("an empty request is an error response, not a crash", r.error is not None)

# ---- index_lookup
look, _ = load("index_lookup", None)
index = np.load(os.path.join(search_dir, "index.npy"))
emb = index[17].reshape(1, -1)
r = look.execute([Request(query=q, embedding=emb)])[0]
check("lookup answers", r.error is None)
check("lookup shapes", r.t["passage_ids"].shape == (8,) and r.t["pair_input_ids"].shape == (8, 64) and r.t["pair_attention_mask"].shape == (8, 64))
check("lookup finds the passage the embedding came from", int(r.t["passage_ids"][0]) == 17)
check("lookup dtypes", r.t["passage_ids"].dtype == np.int64 and r.t["pair_input_ids"].dtype == np.int64)
check("the pair mask marks tokens", int(r.t["pair_attention_mask"][0].sum()) > 0)
r = look.execute([Request(query=q, embedding=np.zeros((1, 7), np.float32)[:, :0])])[0]
check("an empty embedding is an error response", r.error is not None)

print("%d tests, %d failed" % (tests, fails))
sys.exit(1 if fails else 0)
