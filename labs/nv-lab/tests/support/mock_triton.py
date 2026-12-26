#!/usr/bin/env python3
"""A stand-in for Triton's v2 infer address for the embedder, for tests only.

Answers POST /v2/models/embedder_onnx/infer with the masked mean of a fixed 100 x 8 table, L2 normalised, as the
prepared model does. MOCK_MODE=error answers HTTP 400 with an error body instead.
usage: uv run --no-project --with numpy python mock_triton.py PORT
"""
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

import numpy as np

table = np.random.default_rng(7).normal(size=(100, 8)).astype(np.float32)


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if os.environ.get("MOCK_MODE") == "error":
            data = json.dumps({"error": "unexpected shape for input 'input_ids'"}).encode()
            self.send_response(400)
        else:
            t = {i["name"]: np.array(i["data"], np.int64).reshape(i["shape"]) for i in body["inputs"]}
            m = t["attention_mask"][:, :, None].astype(np.float32)
            e = (table[t["input_ids"]] * m).sum(1) / np.maximum(m.sum(1), 1e-9)
            e = e / np.linalg.norm(e, axis=1, keepdims=True)
            data = json.dumps({"model_name": "embedder_onnx", "model_version": "1",
                               "outputs": [{"name": "embedding", "datatype": "FP32", "shape": list(e.shape),
                                            "data": e.reshape(-1).tolist()}]}).encode()
            self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
