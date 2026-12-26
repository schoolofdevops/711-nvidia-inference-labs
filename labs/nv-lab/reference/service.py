#!/usr/bin/env python3
"""The plain reference service for the parcel-delay classifier.

This is what a team writes before it has a model server: load the model file with the library that made it, put an
HTTP address in front, and call predict once for every request. Read it; it is short on purpose. Everything Triton
gives you that is NOT here is the point of module 3:

  - no batching: a request is predicted alone, even when twenty more are waiting for the same model
  - no instance groups: one copy of the model, and a lock around it, because one Booster is shared by every thread
  - no model control, no versions, no health beyond "answers"

Two things are here only so that the SAME measuring tool can talk to it as to Triton: it answers the v2 inference
protocol (the model's metadata, config and statistics, and the inference call with the binary tensor extension that
Performance Analyzer uses), and it counts requests under the names Triton's metrics address uses
(nv_inference_count, nv_inference_exec_count and the others), so one script reads both. Here the two counts are
always equal, because nothing is ever batched, and the queue time is the time a request waited for the lock.

    python3 service.py --model /data/xgboost.json --port 8400

Addresses: GET /v2/health/live, /v2/health/ready, /v2/models/delay_classifier, .../ready, .../config, .../stats,
/metrics; POST /v2/models/delay_classifier/infer. One input, input__0, FP32, shape [rows, 8]; one output, output__0,
FP32, shape [rows]: the probability of each row, as the classifier on Triton returns it.
"""
import argparse
import json
import struct
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import numpy as np
import xgboost as xgb

MODEL = "delay_classifier"
FEATURES = 8
MAX_BATCH = 8192
LAB = 'model="%s",version="1"' % MODEL


class Counters:
    def __init__(self):
        self.lock = threading.Lock()
        self.success = 0
        self.failure = 0
        self.inferences = 0
        self.executions = 0
        self.queue_ns = 0
        self.compute_infer_ns = 0
        self.last_inference_ms = 0

    def metrics(self):
        with self.lock:
            return "\n".join([
                "# HELP nv_inference_request_success Requests answered (the same name Triton uses)",
                "nv_inference_request_success{%s} %d" % (LAB, self.success),
                'nv_inference_request_failure{model="%s",reason="OTHER",version="1"} %d' % (MODEL, self.failure),
                'nv_inference_request_failure{model="%s",reason="BACKEND",version="1"} 0' % MODEL,
                "nv_inference_count{%s} %d" % (LAB, self.inferences),
                "nv_inference_exec_count{%s} %d" % (LAB, self.executions),
                "nv_inference_queue_duration_us{%s} %d" % (LAB, self.queue_ns // 1000),
                "nv_inference_compute_infer_duration_us{%s} %d" % (LAB, self.compute_infer_ns // 1000), ""])

    def stats(self):
        with self.lock:
            def d(count, ns):
                return {"count": count, "ns": ns}
            return {"model_stats": [{
                "name": MODEL, "version": "1", "last_inference": self.last_inference_ms,
                "inference_count": self.inferences, "execution_count": self.executions,
                "inference_stats": {
                    "success": d(self.success, self.queue_ns + self.compute_infer_ns), "fail": d(self.failure, 0),
                    "queue": d(self.success, self.queue_ns), "compute_input": d(self.success, 0),
                    "compute_infer": d(self.success, self.compute_infer_ns), "compute_output": d(self.success, 0),
                    "cache_hit": d(0, 0), "cache_miss": d(0, 0)},
                "batch_stats": []}]}


class Refused(Exception):
    pass


def parse_infer(body, header_len):
    """The rows of the request as a float32 array. JSON header, then the binary tensor data if the header says so."""
    try:
        head = json.loads(body[:header_len].decode() if header_len else body.decode())
    except ValueError:
        raise Refused("the request is not valid JSON")
    tail = body[header_len:] if header_len else b""
    inputs = head.get("inputs") or []
    if len(inputs) != 1 or inputs[0].get("name") != "input__0":
        raise Refused("expected exactly one input named 'input__0' for model '%s'" % MODEL)
    inp = inputs[0]
    if inp.get("datatype") != "FP32":
        raise Refused("inference input 'input__0' data-type is '%s', but model '%s' expects 'FP32'" % (inp.get("datatype"), MODEL))
    shape = inp.get("shape") or []
    if len(shape) != 2 or shape[1] != FEATURES or shape[0] < 1:
        raise Refused("unexpected shape for input 'input__0' for model '%s'. Expected [-1,%d], got [%s]" % (MODEL, FEATURES, ",".join(str(s) for s in shape)))
    if shape[0] > MAX_BATCH:
        raise Refused("inference request batch-size must be <= %d for '%s'" % (MAX_BATCH, MODEL))
    size = (inp.get("parameters") or {}).get("binary_data_size")
    if size is not None:
        if size != shape[0] * FEATURES * 4 or len(tail) < size:
            raise Refused("the binary data of 'input__0' does not match its shape")
        x = np.frombuffer(tail[:size], dtype="<f4").reshape(shape)
    else:
        x = np.array(inp.get("data"), dtype=np.float32)
        if x.size != shape[0] * FEATURES:
            raise Refused("the data of 'input__0' does not match its shape")
        x = x.reshape(shape)
    wants_binary = bool(((head.get("parameters") or {}).get("binary_data_output")) or
                        any(((o.get("parameters") or {}).get("binary_data")) for o in head.get("outputs") or []))
    return np.ascontiguousarray(x, dtype=np.float32), wants_binary


def make_handler(booster, counters, predict_lock):
    metadata = {"name": MODEL, "versions": ["1"], "platform": "xgboost",
                "inputs": [{"name": "input__0", "datatype": "FP32", "shape": [-1, FEATURES]}],
                "outputs": [{"name": "output__0", "datatype": "FP32", "shape": [-1, 1]}]}
    config = {"name": MODEL, "backend": "reference", "max_batch_size": MAX_BATCH,
              "input": [{"name": "input__0", "data_type": "TYPE_FP32", "dims": [FEATURES]}],
              "output": [{"name": "output__0", "data_type": "TYPE_FP32", "dims": [1]}],
              "instance_group": [{"name": MODEL + "_0", "kind": "KIND_CPU", "count": 1, "gpus": []}]}
    prefix = "/v2/models/" + MODEL

    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *args):
            pass

        def send(self, code, body, ctype="application/json", extra=None):
            data = body if isinstance(body, bytes) else (body if isinstance(body, str) else json.dumps(body)).encode()
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            for k, v in (extra or {}).items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(data)

        def route(self):
            p = self.path.split("?")[0].rstrip("/")
            return p.replace(prefix + "/versions/1", prefix, 1) if p.startswith(prefix + "/versions/1") else p

        def do_GET(self):
            p = self.route()
            if p in ("/v2/health/live", "/v2/health/ready", prefix + "/ready"):
                self.send(200, "", "text/plain")
            elif p == "/v2":
                self.send(200, {"name": "reference", "version": "1", "extensions": ["statistics", "binary_tensor_data"]})
            elif p == prefix:
                self.send(200, metadata)
            elif p == prefix + "/config":
                self.send(200, config)
            elif p in (prefix + "/stats", "/v2/models/stats"):
                self.send(200, counters.stats())
            elif p == "/metrics":
                self.send(200, counters.metrics(), "text/plain")
            else:
                self.send(404, {"error": "no such address: " + p})

        def do_POST(self):
            p = self.route()
            n = int(self.headers.get("Content-Length") or 0)
            body = self.rfile.read(n) if n else b""
            if p != prefix + "/infer":
                self.send(404, {"error": "no such address: " + p})
                return
            try:
                x, binary = parse_infer(body, int(self.headers.get("Inference-Header-Content-Length") or 0))
            except Refused as e:
                with counters.lock:
                    counters.failure += 1
                self.send(400, {"error": str(e)})
                return
            queued = time.monotonic_ns()
            with predict_lock:                       # one predict at a time: the Booster is shared by every thread
                started = time.monotonic_ns()
                prob = booster.predict(xgb.DMatrix(x))   # one request, one call; nothing waits to go with another
                done = time.monotonic_ns()
            out = np.asarray(prob, dtype="<f4").reshape(-1)
            with counters.lock:
                counters.success += 1
                counters.inferences += x.shape[0]
                counters.executions += 1
                counters.queue_ns += started - queued
                counters.compute_infer_ns += done - started
                counters.last_inference_ms = int(time.time() * 1000)
            if binary:
                head = json.dumps({"model_name": MODEL, "model_version": "1", "outputs": [
                    {"name": "output__0", "datatype": "FP32", "shape": [int(out.size)],
                     "parameters": {"binary_data_size": int(out.nbytes)}}]}).encode()
                self.send(200, head + out.tobytes(), "application/octet-stream", {"Inference-Header-Content-Length": str(len(head))})
            else:
                self.send(200, {"model_name": MODEL, "model_version": "1", "outputs": [
                    {"name": "output__0", "datatype": "FP32", "shape": [int(out.size)], "data": [float(v) for v in out]}]})

    return Handler


class Server(ThreadingHTTPServer):
    # Python's default listen queue is 5. A measuring tool at concurrency 32 opens 32 connections at once; on Linux
    # the ones past the queue are reset, and the tool reports "Failure when receiving data from the peer".
    request_queue_size = 128


def main():
    ap =argparse.ArgumentParser()
    ap.add_argument("--model", required=True, help="the XGBoost model file")
    ap.add_argument("--port", type=int, default=8400)
    ap.add_argument("--host", default="0.0.0.0")
    a = ap.parse_args()
    booster = xgb.Booster()
    booster.load_model(a.model)
    booster.predict(xgb.DMatrix(np.zeros((1, FEATURES), dtype=np.float32)))   # the first call is slower; do it before serving
    server = Server((a.host, a.port), make_handler(booster, Counters(), threading.Lock()))
    server.daemon_threads = True
    print("reference service for %s on %s:%d" % (MODEL, a.host, a.port), flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
