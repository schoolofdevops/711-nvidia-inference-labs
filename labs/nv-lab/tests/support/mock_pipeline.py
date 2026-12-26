#!/usr/bin/env python3
"""A stand-in for Triton's v2 infer address for the module 4 models, for tests only.

Serves POST /v2/models/<model>/infer for embedder_onnx, embedder_trt, embedder_trt_fp16, query_tokenizer, index_lookup, reranker
and search_pipeline. Settings come from the environment:
  MOCK_REFERENCE     path of data/search/reference.json; search_pipeline answers with the reference's ranking
  MOCK_DIFFER        a query id whose first two ranked results the pipeline swaps
  MOCK_NOISE         size of the noise added to the engine embedders' vectors (the ONNX embedder is exact)
  MOCK_SLOW_<model>  milliseconds this model sleeps before it answers
  MOCK_FAIL          a model name that answers HTTP 500
usage: uv run --no-project --with numpy python mock_pipeline.py PORT
"""
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

import numpy as np

REF = json.load(open(os.environ["MOCK_REFERENCE"])) if os.environ.get("MOCK_REFERENCE") else {"queries": []}
BY_TEXT = {q["text"]: q for q in REF["queries"]}


def vec(ids, noise):
    rng = np.random.default_rng(int(np.sum(ids)) + 1)
    v = rng.normal(size=384)
    v = v / np.linalg.norm(v)
    if noise:
        v = v + np.random.default_rng(int(np.sum(ids)) + 2).normal(size=384) * noise
        v = v / np.linalg.norm(v)
    return v.astype(np.float32)


def out(name, dtype, shape, data):
    return {"name": name, "datatype": dtype, "shape": list(shape), "data": np.asarray(data).reshape(-1).tolist()}


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        model = self.path.split("/")[3]
        t = {i["name"]: i for i in body["inputs"]}
        slow = os.environ.get("MOCK_SLOW_" + model)
        if slow:
            time.sleep(float(slow) / 1000.0)
        if os.environ.get("MOCK_FAIL") == model:
            return self.reply(500, {"error": "the stand-in refuses %s" % model})
        if model in ("embedder_onnx", "embedder_trt", "embedder_trt_fp16"):
            ids = np.array(t["input_ids"]["data"], np.int64)
            length = t["input_ids"]["shape"][1]
            if model != "embedder_onnx" and (length < 8 or length > 128):
                return self.reply(500, {"error": "request specifies invalid shape for input 'input_ids'. model expected the shape of dimension 1 to be between 8 and 128 but received %d" % length})
            noise = float(os.environ.get("MOCK_NOISE", "0")) if model != "embedder_onnx" else 0.0
            v = vec(ids, noise)
            return self.reply(200, {"model_name": model, "outputs": [out("embedding", "FP32", [1, 384], v)]})
        if model == "query_tokenizer":
            text = t["query"]["data"][0]
            n = max(len(text.split()) + 2, 8)
            return self.reply(200, {"outputs": [out("input_ids", "INT64", [1, n], np.arange(n) + 5), out("attention_mask", "INT64", [1, n], np.ones(n))]})
        if model == "index_lookup":
            return self.reply(200, {"outputs": [out("passage_ids", "INT64", [8], np.arange(8)), out("pair_input_ids", "INT64", [8, 64], np.ones((8, 64))),
                                                out("pair_attention_mask", "INT64", [8, 64], np.ones((8, 64)))]})
        if model == "reranker":
            return self.reply(200, {"outputs": [out("score", "FP32", [8, 1], np.arange(8, dtype=np.float32))]})
        if model == "search_pipeline":
            q = BY_TEXT.get(t["query"]["data"][0])
            if q is None:
                return self.reply(400, {"error": "unknown query for the stand-in"})
            ranked = list(q["ranked"])
            if os.environ.get("MOCK_DIFFER") == q["id"]:
                ranked[0], ranked[1] = ranked[1], ranked[0]
            cands = list(q["candidates"])
            scores = [float(len(ranked) - ranked.index(c)) for c in cands]
            return self.reply(200, {"outputs": [out("passage_ids", "INT64", [len(cands)], cands), out("scores", "FP32", [len(cands), 1], scores)]})
        return self.reply(404, {"error": "unknown model %s" % model})


HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
