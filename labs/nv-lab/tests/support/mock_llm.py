#!/usr/bin/env python3
"""A small stand-in for an OpenAI-compatible language-model server, for the module 5 tests. Standard library only.

  mock_llm.py <port-file> [mode ...]

Binds a free port on 127.0.0.1, writes the port number to <port-file>, and answers:
  GET  /health            200
  GET  /v1/models         one model, named `assistant`
  POST /v1/chat/completions   non-streaming and streaming (server-sent events, usage only when asked for)
Modes (any number): bad-arithmetic (answers 92), no-stop (ignores `stop`), no-length (ignores max_tokens), think
(puts <think> in the answer), flaky (a different answer each time), wrong-name (lists another model name),
no-usage (never sends a usage block), slow-N (waits N milliseconds before each answer).
"""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

MODES = set(sys.argv[2:])
COUNTER = [0]


def answer_for(prompt):
    p = prompt.lower()
    if "yes or no" in p:
        return "Yes"
    if "capital of france" in p:
        return "Paris"
    if "17 multiplied" in p:
        return "92" if "bad-arithmetic" in MODES else "102"
    if "translate to french" in p:
        return "Le paquet arrivera demain matin."
    if "yes or no" in p:
        return "Yes"
    if "long story" in p:
        return "Once upon a time a parcel set out from a depot and travelled across many countries and seas"
    if "two sentences" in p:
        return "Parcels get delayed by weather. Sorting hubs also back up."
    if "one reason" in p:
        COUNTER[0] += 1
        return "Bad weather at the hub." if "flaky" not in MODES else "Bad weather number %d." % COUNTER[0]
    return "Because of weather at the sorting hub."


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _json(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path.startswith("/health"):
            self._json(200, {})
        elif self.path.startswith("/v1/models"):
            self._json(200, {"object": "list", "data": [{"id": "other" if "wrong-name" in MODES else "assistant"}]})
        else:
            self._json(404, {"error": "not found"})

    def do_POST(self):
        req = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))) or b"{}")
        for m in MODES:
            if m.startswith("slow-"):
                time.sleep(int(m[5:]) / 1000.0)
        prompt = req["messages"][-1]["content"]
        text = answer_for(prompt)
        finish = "stop"
        stops = req.get("stop") or []
        if stops and "no-stop" not in MODES:
            for s in stops:
                if s in text:
                    text = text.split(s)[0]
        words = text.split(" ")
        limit = req.get("max_tokens") or req.get("max_completion_tokens")
        if limit and "no-length" not in MODES and len(words) > limit:
            words = words[:limit]
            finish = "length"
        text = " ".join(words)
        if "think" in MODES:
            text = "<think>hmm</think> " + text
        n = len(words)
        usage = {"prompt_tokens": 10, "completion_tokens": n, "total_tokens": 10 + n}
        if not req.get("stream"):
            msg = {"role": "assistant", "content": text}
            self._json(200, {"model": req.get("model"), "choices": [{"index": 0, "message": msg, "finish_reason": finish}], "usage": usage})
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for i, w in enumerate(words):
            chunk = {"choices": [{"index": 0, "delta": {"content": (w if i == 0 else " " + w)}, "finish_reason": None}]}
            self.wfile.write(b"data: " + json.dumps(chunk).encode() + b"\n\n")
        self.wfile.write(b"data: " + json.dumps({"choices": [{"index": 0, "delta": {}, "finish_reason": finish}]}).encode() + b"\n\n")
        if (req.get("stream_options") or {}).get("include_usage") and "no-usage" not in MODES:
            self.wfile.write(b"data: " + json.dumps({"choices": [], "usage": usage}).encode() + b"\n\n")
        self.wfile.write(b"data: [DONE]\n\n")
        self.wfile.flush()


srv = HTTPServer(("127.0.0.1", 0), H)
open(sys.argv[1], "w").write(str(srv.server_address[1]))
srv.serve_forever()
