#!/usr/bin/env python3
"""Module 7 streaming client (standard library only): one streamed chat completion, every chunk logged.

Log lines: `+  1.234s chunk   12 worker=<id> content="..." finish=None`, a `WORKER-CHANGE` line when the worker id in the chunks
changes, a `meta` line for every chunk without text (an error chunk shows up there), and a last `SUMMARY {json}` line.
The worker id comes from nvext.extra_fields = ["worker_id"], the same request field dynamo/local/ask.sh uses."""
import argparse, json, os, sys, time, urllib.error, urllib.request, uuid

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "local"))
PRIMARY = ("decode_worker_id", "worker_id", "prefill_worker_id")
PROMPT = "Write a long, detailed explanation of how a parcel carrier tracks delayed shipments."
SCHEMA = {"name": "tracking_note", "schema": {"type": "object", "properties": {"note": {"type": "string"}}, "required": ["note"]}}


def walk(o, found):
    if isinstance(o, dict):
        for k, v in o.items():
            if "worker" in k.lower() and not isinstance(v, (dict, list)):
                found.setdefault(k, []).append(v)
            walk(v, found)
    elif isinstance(o, list):
        for v in o:
            walk(v, found)


def primary(found):
    for k in PRIMARY:
        if k in found:
            return str(found[k][-1])
    return None


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--url", default="http://localhost:8300/v1/chat/completions")
    p.add_argument("--mode", required=True)
    p.add_argument("--max-tokens", type=int, default=1500)
    p.add_argument("--timeout", type=float, default=180)
    p.add_argument("--log", required=True)
    p.add_argument("--marker", required=True)
    p.add_argument("--structured", action="store_true")
    a = p.parse_args()
    body = {"model": "assistant", "messages": [{"role": "user", "content": PROMPT}], "max_tokens": a.max_tokens, "temperature": 0,
            "stream": True, "stream_options": {"include_usage": True}, "nvext": {"extra_fields": ["worker_id"]}}
    if a.structured:
        body["response_format"] = {"type": "json_schema", "json_schema": SCHEMA}
    log = open(a.log, "w", buffering=1)
    log.write("# started %s url=%s mode=%s max_tokens=%d structured=%s\n" % (time.strftime("%H:%M:%S"), a.url, a.mode, a.max_tokens, a.structured))
    rid = str(uuid.uuid4())
    req = urllib.request.Request(a.url, data=json.dumps(body).encode(), method="POST", headers={"Content-Type": "application/json", "x-request-id": rid})
    st = {"n": 0, "workers": [], "last": 0.0, "gap": 0.0, "texts": [], "marked": False, "finish": None, "usage": None, "done": False, "first": None}
    status, error, t0 = None, None, time.time()
    try:
        resp = urllib.request.urlopen(req, timeout=a.timeout)
        status = resp.status
        for line in resp:
            t = time.time() - t0
            s = line.decode("utf-8", "replace").strip()
            if not s.startswith("data:"):
                continue
            d = s[5:].strip()
            if d == "[DONE]":
                st["done"] = True
                break
            try:
                obj = json.loads(d)
            except ValueError:
                log.write("+%8.3fs RAW %s\n" % (t, d[:300])); continue
            found = {}; walk(obj, found); w = primary(found)
            ch = (obj.get("choices") or [{}])[0]
            c = (ch.get("delta") or {}).get("content") or ""
            if ch.get("finish_reason"):
                st["finish"] = ch["finish_reason"]
            if obj.get("usage"):
                st["usage"] = obj["usage"]
            st["gap"] = max(st["gap"], t - st["last"]); st["last"] = t
            if w and (not st["workers"] or st["workers"][-1] != w):
                st["workers"].append(w); log.write("+%8.3fs WORKER-CHANGE now %s\n" % (t, w))
            if c:
                st["n"] += 1; st["texts"].append(c); st["first"] = st["first"] or t
                log.write("+%8.3fs chunk %4d worker=%s content=%s finish=%s\n" % (t, st["n"], w, json.dumps(c), ch.get("finish_reason")))
                if not st["marked"]:
                    st["marked"] = True
                    json.dump({"t_s": t, "worker": w, "chunk": c}, open(a.marker, "w"))
            else:
                log.write("+%8.3fs meta  %s\n" % (t, json.dumps(obj)[:300]))
    except urllib.error.HTTPError as e:
        status, error = e.code, "HTTP %d: %s" % (e.code, e.read().decode("utf-8", "replace")[:300])
    except Exception as e:  # a stream cut in the middle ends here
        error = "%s: %s" % (type(e).__name__, e)
    total = time.time() - t0
    dup = sum(1 for x, y in zip(st["texts"], st["texts"][1:]) if x == y)
    summary = {"mode": a.mode, "status": status, "error": error, "request_id": rid, "n_content_chunks": st["n"], "expected_tokens": a.max_tokens,
               "finish_reason": st["finish"], "done_seen": st["done"], "usage": st["usage"], "ttft_s": st["first"], "total_s": total,
               "workers_in_order": st["workers"], "longest_gap_s": st["gap"], "identical_consecutive_chunks": dup}
    log.write("# status=%s error=%s\n" % (status, error))
    log.write("SUMMARY " + json.dumps(summary) + "\n"); log.close()
    try:
        import envelope
        meta = envelope.make("mock", 1, 0 if status == 200 else 1)
        meta["summary"] = summary
        json.dump(meta, open(a.log + ".meta.json", "w"), indent=1)
    except Exception as e:  # the log is the result; the envelope is its label
        print("warning: no envelope written (%s)" % e, file=sys.stderr)
    print("SUMMARY", json.dumps(summary, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
