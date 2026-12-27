#!/usr/bin/env python3
"""A stand-in for the Dynamo frontend: POST /v1/chat/completions answers with nvext.worker_id. Mode sticky: the first
request picks worker 1111 and every later one gets it. Mode alternate: 1111, 2222, 1111, ... Usage: fake_dynamo.py PORT MODE"""
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

port, mode = int(sys.argv[1]), sys.argv[2]
n = [0]


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        body = json.dumps({"object": "list", "data": [{"id": "assistant"}]}).encode()
        self.send_response(200); self.send_header("content-length", str(len(body))); self.end_headers(); self.wfile.write(body)

    def do_POST(self):
        self.rfile.read(int(self.headers.get("content-length", 0)))
        w = 1111 if mode == "sticky" or n[0] % 2 == 0 else 2222
        n[0] += 1
        body = json.dumps({"model": "assistant", "choices": [{"message": {"content": "ok"}, "finish_reason": "length"}],
                           "usage": {"completion_tokens": 8}, "nvext": {"worker_id": {"prefill_worker_id": w, "decode_worker_id": w}}}).encode()
        self.send_response(200); self.send_header("content-length", str(len(body))); self.end_headers(); self.wfile.write(body)


HTTPServer(("127.0.0.1", port), H).serve_forever()
