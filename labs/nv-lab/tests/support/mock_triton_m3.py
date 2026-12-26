#!/usr/bin/env python3
"""A stand-in for the parts of a model server that measure-config.sh reads, for tests only.

Serves, for one model (delay_classifier):
  GET  /v2/models/delay_classifier/ready   200
  GET  /v2/models/delay_classifier/config  the contents of CONFIG_FILE
  GET  /metrics                            Triton's counters for the model, in Prometheus text
  POST /__traffic?inferences=N&executions=M&queue_us=Q&fail=F   adds to the counters (the Docker stub calls this)
usage: python mock_triton_m3.py PORT CONFIG_FILE
"""
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlparse

state = {"success": 0, "inferences": 0, "executions": 0, "queue_us": 0, "fail": 0}
config_file = sys.argv[2]


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, code, body, ctype="text/plain"):
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        p = urlparse(self.path).path
        if p == "/v2/models/delay_classifier/ready":
            self.reply(200, "")
        elif p == "/v2/models/delay_classifier/config":
            self.reply(200, open(config_file).read(), "application/json")
        elif p == "/metrics":
            lab = 'model="delay_classifier",version="1"'
            self.reply(200, "\n".join([
                "nv_inference_request_success{%s} %d" % (lab, state["success"]),
                'nv_inference_request_failure{model="delay_classifier",reason="OTHER",version="1"} %d' % state["fail"],
                'nv_inference_request_failure{model="delay_classifier",reason="BACKEND",version="1"} 0',
                "nv_inference_count{%s} %d" % (lab, state["inferences"]),
                "nv_inference_exec_count{%s} %d" % (lab, state["executions"]),
                "nv_inference_queue_duration_us{%s} %d" % (lab, state["queue_us"]), ""]))
        else:
            self.reply(404, "no such address")

    def do_POST(self):
        u = urlparse(self.path)
        if u.path == "/__traffic":
            q = {k: int(v[0]) for k, v in parse_qs(u.query).items()}
            n = q.get("inferences", 0)
            state["inferences"] += n
            state["success"] += max(n - q.get("fail", 0), 0)
            state["executions"] += q.get("executions", 0)
            state["queue_us"] += q.get("queue_us", 0)
            state["fail"] += q.get("fail", 0)
            self.reply(200, "ok")
        else:
            self.reply(404, "no such address")


HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
