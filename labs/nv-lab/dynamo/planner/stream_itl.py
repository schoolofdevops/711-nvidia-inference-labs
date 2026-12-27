"""stream_itl.py: one streamed response, measured two ways, so itl_ms and tpot_ms can be read side by side.

  uv run --no-project python dynamo/planner/stream_itl.py --out results/m8/itl-vs-tpot.json [--max-tokens 200]

The client side: tpot_ms = (arrival of the last content chunk - arrival of the first) / (N - 1), N from the server's usage;
chunk_gap_ms is the same span divided by (chunks - 1). They differ when a chunk carries more than one token. The server side: itl_ms as
the Dynamo frontend reports it, from the change in the histogram dynamo_component_router_inter_token_latency_seconds on :8300/metrics
across the request. The frontend and a mock worker of module 6 must be running (frontend on 8300, model assistant).
Standard library only."""
import argparse, hashlib, json, os, sys, time, urllib.request

ap = argparse.ArgumentParser()
ap.add_argument("--url", default="http://localhost:8300"); ap.add_argument("--out", default="results/m8/itl-vs-tpot.json")
ap.add_argument("--max-tokens", type=int, default=200); ap.add_argument("--seed", type=int, default=711)
a = ap.parse_args()
NAME = "dynamo_component_router_inter_token_latency_seconds"


def hist():  # (sum, count) of the router inter-token latency histogram, all label sets added together
    text = urllib.request.urlopen(a.url + "/metrics", timeout=20).read().decode()
    s = c = 0.0
    for line in text.splitlines():
        if line.startswith(NAME + "_sum"): s += float(line.rsplit(" ", 1)[1])
        elif line.startswith(NAME + "_count"): c += float(line.rsplit(" ", 1)[1])
    return s, c


s0, c0 = hist()
body = json.dumps({"model": "assistant", "stream": True, "stream_options": {"include_usage": True}, "max_tokens": a.max_tokens,
                   "seed": a.seed, "messages": [{"role": "user", "content": "Where is parcel 4471? Answer at length."}]}).encode()
req = urllib.request.Request(a.url + "/v1/chat/completions", body, {"Content-Type": "application/json"})
t_send = time.monotonic(); arrivals = []; tokens = None; errors = 0
try:
    with urllib.request.urlopen(req, timeout=120) as r:
        for raw in r:
            line = raw.decode().strip()
            if not line.startswith("data:") or line == "data: [DONE]": continue
            ev = json.loads(line[5:]); now = time.monotonic()
            if ev.get("usage"): tokens = ev["usage"].get("completion_tokens", tokens)
            ch = (ev.get("choices") or [{}])[0]
            if (ch.get("delta") or {}).get("content"): arrivals.append(now)
except Exception as e:
    print("stream_itl.py: the request failed: %s" % e, file=sys.stderr); errors = 1
time.sleep(1.0); s1, c1 = hist()
if errors or len(arrivals) < 2:
    print("stream_itl.py: fewer than two content chunks arrived", file=sys.stderr); sys.exit(1)
n = tokens or len(arrivals); span = arrivals[-1] - arrivals[0]
lab = os.environ.get("NV_LAB", ".")
pins = os.path.join(lab, "pins.env")
res = {"origin": "learner-run", "path": "cpu", "track": "small", "workers": "mock", "gpu": "none",
       "pins_sha": hashlib.sha256(open(pins, "rb").read()).hexdigest() if os.path.isfile(pins) else "unknown", "seed": a.seed,
       "started_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "sample_size": 1, "errors": errors,
       "chunks": len(arrivals), "output_tokens": n, "tokens_per_chunk": round(n / len(arrivals), 3),
       "ttft_ms": round((arrivals[0] - t_send) * 1000, 2),
       "tpot_ms": round(span / (n - 1) * 1000, 3) if n > 1 else None,
       "chunk_gap_ms": round(span / (len(arrivals) - 1) * 1000, 3),
       "itl_ms": round((s1 - s0) / (c1 - c0) * 1000, 3) if c1 > c0 else None, "itl_samples": int(c1 - c0)}
os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True); json.dump(res, open(a.out, "w"), indent=1)
print(json.dumps({k: res[k] for k in ("chunks", "output_tokens", "tokens_per_chunk", "ttft_ms", "tpot_ms", "chunk_gap_ms", "itl_ms", "itl_samples")}))
