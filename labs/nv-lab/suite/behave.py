#!/usr/bin/env python3
"""The behaviour suite: a fixed set of requests with expected properties, run against one OpenAI-compatible endpoint.

  behave.py --endpoint http://localhost:8200/v1 --model assistant --track small --label trtllm --out results/m5/suite-trtllm.json

Standard library only. Every request is made at temperature 0. A case passes or fails; a request that errors fails its
case and counts in `errors`. The result file carries the envelope every result in this course carries.
Exit: 0 the suite ran, 1 a case failed and --strict was given, 2 the endpoint could not be reached or the arguments are wrong.
"""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))


def http(url, body=None, timeout=180):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, headers={"Content-Type": "application/json"})
    return urllib.request.urlopen(req, timeout=timeout)


def chat(base, model, case, extra=None):
    body = {"model": model, "messages": [{"role": "user", "content": case["prompt"]}], "temperature": 0,
            "max_tokens": case.get("max_tokens", 64)}
    if case.get("stop"):
        body["stop"] = case["stop"]
    body.update(extra or {})
    with http(base + "/chat/completions", body) as r:
        return json.loads(r.read())


def message_of(obj):
    ch = obj["choices"][0]
    return ch["message"], ch.get("finish_reason"), (obj.get("usage") or {}).get("completion_tokens")


def run_stream(base, model, case):
    body = {"model": model, "messages": [{"role": "user", "content": case["prompt"]}], "temperature": 0,
            "max_tokens": case.get("max_tokens", 64), "stream": True, "stream_options": {"include_usage": True}}
    content, chunks, usage, done = [], 0, None, False
    with http(base + "/chat/completions", body) as r:
        for raw in r:
            line = raw.decode("utf-8", "replace").strip()
            if not line.startswith("data:"):
                continue
            payload = line[5:].strip()
            if payload == "[DONE]":
                done = True
                continue
            obj = json.loads(payload)
            if obj.get("usage"):
                usage = obj["usage"]
            for ch in obj.get("choices") or []:
                piece = (ch.get("delta") or {}).get("content")
                if piece:
                    chunks += 1
                    content.append(piece)
    return "".join(content), chunks, usage, done


def has_thinking(msg):
    return bool(msg.get("reasoning_content") or msg.get("reasoning")) or "<think>" in (msg.get("content") or "")


def judge(case, answer, finish, ctoks, extra):
    """Returns (passed, detail). `extra` holds what the case-specific request returned."""
    exp = case.get("expect", {})
    text = (answer or "")
    low = text.lower()
    if "contains_any" in exp and not any(s.lower() in low for s in exp["contains_any"]):
        return False, "the answer has none of %s" % exp["contains_any"]
    if "not_contains" in exp:
        for s in exp["not_contains"]:
            if s in text:
                return False, "the answer contains %r" % s
    if "matches" in exp and not re.search(exp["matches"], text, re.I):
        return False, "the answer does not match %s" % exp["matches"]
    if "finish_reason" in exp and finish != exp["finish_reason"]:
        return False, "finish_reason is %r, not %r" % (finish, exp["finish_reason"])
    if "completion_tokens_max" in exp and (ctoks is None or ctoks > exp["completion_tokens_max"]):
        return False, "completion_tokens is %r, more than %d" % (ctoks, exp["completion_tokens_max"])
    if exp.get("identical") and len(set(extra.get("answers", [text]))) != 1:
        return False, "two identical requests gave different answers"
    if exp.get("no_thinking") and extra.get("thinking"):
        return False, "the answer carries a thinking block"
    return True, "ok"


def run_case(base, model, case):
    res = {"id": case["id"], "describe": case.get("describe", ""), "pass": False, "detail": "", "error": None}
    t0 = time.time()
    try:
        kind = case.get("kind", "chat")
        if kind == "models":
            with http(base + "/models") as r:
                names = [m.get("id") for m in json.loads(r.read()).get("data", [])]
            res["answer"] = ",".join(str(n) for n in names)
            res["pass"] = model in names
            res["detail"] = "ok" if res["pass"] else "the server lists %s, not %s" % (names, model)
        elif kind == "stream":
            text, chunks, usage, done = run_stream(base, model, case)
            exp, why = case.get("expect", {}), []
            if chunks < exp.get("content_chunks_min", 1):
                why.append("no content chunk")
            if exp.get("usage") and not (usage and usage.get("completion_tokens")):
                why.append("no usage block although stream_options asked for it")
            if exp.get("done") and not done:
                why.append("no [DONE] line")
            res["answer"], res["completion_tokens"] = text, (usage or {}).get("completion_tokens")
            res["pass"], res["detail"] = (not why), ("ok" if not why else "; ".join(why))
        else:
            answers, finish, ctoks, thinking = [], None, None, False
            for _ in range(case.get("repeat", 1)):
                msg, finish, ctoks = message_of(chat(base, model, case))
                answers.append(msg.get("content") or "")
                thinking = thinking or has_thinking(msg)
            res["answer"], res["finish_reason"], res["completion_tokens"] = answers[0], finish, ctoks
            res["pass"], res["detail"] = judge(case, answers[0], finish, ctoks, {"answers": answers, "thinking": thinking})
    except urllib.error.HTTPError as e:
        res["error"] = "HTTP %d: %s" % (e.code, e.read().decode("utf-8", "replace")[:200])
        res["detail"] = res["error"]
    except Exception as e:  # a refused connection, a timeout, a body that is not JSON
        res["error"] = "%s: %s" % (type(e).__name__, e)
        res["detail"] = res["error"]
    res["seconds"] = round(time.time() - t0, 3)
    return res


def gpu_name():
    try:
        out = subprocess.run(["nvidia-smi", "--query-gpu=name", "--format=csv,noheader"], capture_output=True, text=True, timeout=20)
        name = out.stdout.strip().splitlines()[0].strip() if out.returncode == 0 and out.stdout.strip() else ""
        return name or "none"
    except Exception:
        return "none"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--endpoint", required=True)
    ap.add_argument("--model", default="assistant")
    ap.add_argument("--track", choices=["small", "real"], default="small")
    ap.add_argument("--label", default=None, help="the engine's name in the result file (default: from the port)")
    ap.add_argument("--path", default="one-gpu")
    ap.add_argument("--cases", default=os.path.join(HERE, "cases.json"))
    ap.add_argument("--out", required=True)
    ap.add_argument("--strict", action="store_true")
    a = ap.parse_args()
    base = a.endpoint.rstrip("/")
    label = a.label
    if not label:
        port = re.search(r":(\d+)(/|$)", base)
        label = {"8100": "vllm", "8200": "trtllm"}.get(port.group(1) if port else "", "unknown")
    try:
        with http(base + "/models", timeout=15) as r:
            r.read()
    except Exception as e:
        print("suite: cannot reach %s (%s)" % (base, e))
        return 2
    cases = json.load(open(a.cases))["cases"]
    started = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    results = []
    for c in cases:
        r = run_case(base, a.model, c)
        print("%s %s%s" % ("PASS" if r["pass"] else "FAIL", r["id"], "" if r["pass"] else ": " + r["detail"]))
        results.append(r)
    pins = os.path.join(os.environ.get("NV_LAB", os.path.dirname(HERE)), "pins.env")
    sha = hashlib.sha256(open(pins, "rb").read()).hexdigest() if os.path.isfile(pins) else "unknown"
    passed = sum(1 for r in results if r["pass"])
    out = {"origin": os.environ.get("NV_ORIGIN", "learner-run"), "path": a.path, "track": a.track, "gpu": gpu_name(),
           "pins_sha": sha, "seed": None, "started_at": started, "sample_size": len(results),
           "errors": sum(1 for r in results if r["error"]), "engine": label, "model": a.model, "endpoint": a.endpoint,
           "passed": passed, "total": len(results), "cases": results}
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    with open(a.out, "w") as f:
        json.dump(out, f, indent=1)
        f.write("\n")
    print("suite: %s passed %d of %d cases (%s)" % (label, passed, len(results), a.out))
    return 1 if (a.strict and passed < len(results)) else 0


if __name__ == "__main__":
    sys.exit(main())
