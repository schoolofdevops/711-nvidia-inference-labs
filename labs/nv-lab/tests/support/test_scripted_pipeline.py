#!/usr/bin/env python3
"""usage: python test_scripted_pipeline.py MODEL_DIR ENSEMBLE_CONFIG. Prints 'not ok - ...' lines and '<n> tests, <m> failed'."""
import importlib.util
import os
import re
import sys
import types

import numpy as np

d, ens = sys.argv[1], sys.argv[2]
calls = []
EMPTY = {"on": False}


class Tensor:
    def __init__(self, name, arr):
        self.n, self.a = name, np.asarray(arr)

    def as_numpy(self):
        return self.a


class Resp:
    def __init__(self, outs=None, error=None, err=None):
        self.outs, self.error_, self.t = outs or {}, err, {o.n: o.a for o in (error and [] or [])}

    def has_error(self):
        return self.error_ is not None

    def error(self):
        return types.SimpleNamespace(message=lambda: self.error_)


class Req:
    def __init__(self, model_name, requested_output_names, inputs):
        self.m, self.names, self.inputs = model_name, requested_output_names, {i.n: i.a for i in inputs}

    def exec(self):
        calls.append(self.m)
        if self.m == "query_tokenizer":
            o = {"input_ids": np.ones((1, 8), np.int64), "attention_mask": np.ones((1, 8), np.int64)}
        elif self.m == "embedder_trt":
            assert self.inputs["input_ids"].shape == (1, 8)
            o = {"embedding": np.ones((1, 384), np.float32)}
        elif self.m == "index_lookup":
            assert self.inputs["embedding"].shape == (1, 384)
            k = 0 if EMPTY["on"] else 8
            o = {"passage_ids": np.arange(k, dtype=np.int64), "pair_input_ids": np.ones((k, 64), np.int64), "pair_attention_mask": np.ones((k, 64), np.int64)}
        elif self.m == "reranker":
            o = {"score": np.arange(8, dtype=np.float32).reshape(8, 1)}
        else:
            return Resp(err="no such model " + self.m)
        return Resp(outs=o)


class Out:
    def __init__(self, name, arr):
        self.n, self.a = name, arr


class InferenceResponse:
    def __init__(self, output_tensors=None, error=None):
        self.t = {o.n: o.a for o in (output_tensors or [])}
        self.error = error


class Request:
    def __init__(self, text):
        self.q = Tensor("query", np.array([text], dtype=object))


fake = types.ModuleType("triton_python_backend_utils")
fake.Tensor = Tensor
fake.InferenceRequest = Req
fake.InferenceResponse = InferenceResponse
fake.TritonError = lambda m: m
fake.get_input_tensor_by_name = lambda r, n: r.q
fake.get_output_tensor_by_name = lambda resp, n: Tensor(n, resp.outs[n])
sys.modules["triton_python_backend_utils"] = fake

spec = importlib.util.spec_from_file_location("m", os.path.join(d, "1", "model.py"))
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
m = mod.TritonPythonModel()

tests = fails = 0


def check(name, cond):
    global tests, fails
    tests += 1
    if not cond:
        fails += 1
        print("not ok - " + name)


r = m.execute([Request("parcel delayed")])[0]
check("answers", r.error is None)
check("calls in the ensemble's order", calls == ["query_tokenizer", "embedder_trt", "index_lookup", "reranker"])
check("the ensemble's step order is the same", re.findall(r'model_name: "(\w+)"', open(ens).read()) == calls)
check("output shapes", r.t["passage_ids"].shape == (8,) and r.t["scores"].shape == (8, 1))
calls.clear(); EMPTY["on"] = True
r = m.execute([Request("nothing found")])[0]
check("no candidate: the reranker is skipped", "reranker" not in calls and r.error is None)
check("no candidate: padded outputs of the declared shapes", r.t["passage_ids"].shape == (8,) and int(r.t["passage_ids"][0]) == -1 and r.t["scores"].shape == (8, 1))
print("%d tests, %d failed" % (tests, fails))
sys.exit(1 if fails else 0)
