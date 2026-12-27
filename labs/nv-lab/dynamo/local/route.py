#!/usr/bin/env python3
"""Send one long prompt again and again through the Dynamo frontend and record which worker served each request.

  route.sh --router-mode kv --predict same-worker --out results/m6/routing.json
  route.sh --control --router-mode round-robin --into results/m6/routing.json [--out results/m6/routing-round-robin.json]
  route.sh --observe --label loss --n 25 --sleep 1 --out results/m6/loss.json

The prefix is the same text every time (a fixed seed), so the only thing that differs between requests is when they arrive.
The worker is read from the response (nvext.worker_id.decode_worker_id). The router mode is read from the frontend's own log
(the line "Activating router ... router_mode=..."), so the file cannot claim a mode the frontend was not running.
Exit 0 ran, 1 a result is not what the command said (the frontend runs another mode), 2 bad arguments or no answer.
"""
import argparse, hashlib, json, os, random, re, subprocess, sys, time, urllib.error, urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import envelope  # noqa: E402

PREDICTIONS = ("same-worker", "alternate", "mixed")
WORDS = "parcel carrier depot route scan delay weather policy refund claim label sort hub truck driver window signature return address zone fee".split()


def prefix_text():
    rng = random.Random(711)
    body = " ".join(rng.choice(WORDS) for _ in range(1500))
    return "Read the following shipping notes, then answer in one short sentence.\n" + body + "\nWhat is the main topic?"


def classify(ids):
    ids = [i for i in ids if i]
    if len(ids) < 2:
        return "mixed"
    if len(set(ids)) == 1:
        return "same-worker"
    if all(a != b for a, b in zip(ids, ids[1:])):
        return "alternate"
    return "mixed"


def norm_mode(s):
    if not s:
        return None
    return {"kv": "kv", "roundrobin": "round-robin", "round-robin": "round-robin", "random": "random"}.get(re.sub(r"[^a-z\-]", "", s.lower()), s.lower())


def reported_mode(container, log_file):
    try:
        if log_file:
            text = open(log_file, errors="replace").read()
        else:
            text = subprocess.run(["docker", "logs", container], capture_output=True, text=True, timeout=30)
            text = text.stdout + text.stderr
    except Exception:
        return None
    text = re.sub(r"\x1b\[[0-9;]*m", "", text)
    m = re.findall(r"Activating router.*?router_mode=(\w[\w\-]*)", text)
    return norm_mode(m[-1]) if m else None


def one(url, rid, prompt, stream, timeout):
    body = {"model": "assistant", "messages": [{"role": "user", "content": prompt}], "max_tokens": 8, "temperature": 0,
            "nvext": {"extra_fields": ["worker_id"]}, "stream": bool(stream)}
    req = urllib.request.Request(url, data=json.dumps(body).encode(), method="POST", headers={"content-type": "application/json", "x-request-id": rid})
    t0 = time.time()
    res = {"status": None, "worker": None, "ttft_ms": None, "total_ms": None, "error": None}
    try:
        resp = urllib.request.urlopen(req, timeout=timeout)
        res["status"] = resp.status
        if stream:
            for raw in resp:
                s = raw.decode("utf-8", "replace").strip()
                if not s.startswith("data:") or s[5:].strip() == "[DONE]":
                    continue
                obj = json.loads(s[5:])
                w = ((obj.get("nvext") or {}).get("worker_id") or {}).get("decode_worker_id")
                if w and not res["worker"]:
                    res["worker"] = str(w)
                ch = (obj.get("choices") or [{}])[0]
                if (ch.get("delta") or {}).get("content") and res["ttft_ms"] is None:
                    res["ttft_ms"] = round((time.time() - t0) * 1000, 2)
        else:
            obj = json.loads(resp.read().decode("utf-8", "replace"))
            w = ((obj.get("nvext") or {}).get("worker_id") or {}).get("decode_worker_id")
            res["worker"] = str(w) if w is not None else None
    except urllib.error.HTTPError as e:
        res["status"], res["error"] = e.code, "HTTP %d" % e.code
    except Exception as e:
        res["error"] = "%s: %s" % (type(e).__name__, e)
    res["total_ms"] = round((time.time() - t0) * 1000, 2)
    return res


def summarise(runs):
    ids = [r["worker"] for r in runs if r["worker"]]
    dist = {}
    for i in ids:
        dist[i] = dist.get(i, 0) + 1
    return ids, dist


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--url", default="http://localhost:8300/v1/chat/completions")
    ap.add_argument("--router-mode", help="the mode you started the frontend with: kv or round-robin")
    ap.add_argument("--predict", choices=PREDICTIONS)
    ap.add_argument("--control", action="store_true")
    ap.add_argument("--observe", action="store_true")
    ap.add_argument("--into", help="control only: the routing file the control is added to")
    ap.add_argument("--n", type=int, default=20)
    ap.add_argument("--sleep", type=float, default=0.0)
    ap.add_argument("--stream", action="store_true", help="record the time to first token of each request")
    ap.add_argument("--label", default=None)
    ap.add_argument("--workers", choices=["mock", "real"], default="mock")
    ap.add_argument("--track", default="small")
    ap.add_argument("--origin", default=None)
    ap.add_argument("--container", default="nv-dynamo-frontend")
    ap.add_argument("--frontend-log", help="read the router mode from this file instead of docker logs (tests)")
    ap.add_argument("--timeout", type=float, default=60)
    ap.add_argument("--out")
    a = ap.parse_args()

    if sum(bool(x) for x in (a.predict, a.control, a.observe)) != 1:
        print("route: say what this run is: --predict <same-worker|alternate|mixed> (a prediction written before the run), --control, or --observe")
        return 2
    if (a.predict or a.control) and not a.router_mode:
        print("route: --router-mode is required: say which mode you started the frontend with")
        return 2
    if a.control and not a.into:
        print("route: --control needs --into <the routing file of the run it controls>")
        return 2
    out = a.out or ("results/m6/routing-round-robin.json" if a.control else None)
    if not out:
        print("route: --out is required")
        return 2
    want = norm_mode(a.router_mode) if a.router_mode else None
    got = reported_mode(a.container, a.frontend_log)
    if want and got and want != got:
        print("route: you said --router-mode %s but the frontend reports %s. Start the frontend again with the mode you mean." % (want, got))
        return 1
    if want and not got:
        print("route: warning: the frontend's log has no 'Activating router' line yet, so the mode could not be confirmed")

    prompt = prefix_text()
    prefix_id = "parcel-policy-" + hashlib.sha256(prompt.encode()).hexdigest()[:8]
    label = a.label or ("control" if a.control else "run")
    started = time.time()
    runs = []
    for i in range(a.n):
        r = one(a.url, "lab-route-%s-%02d" % (label, i), prompt, a.stream, a.timeout)
        runs.append(r)
        print("req %02d status=%s worker=%s%s" % (i, r["status"], r["worker"], "" if not r["error"] else " error=" + r["error"]))
        if a.sleep:
            time.sleep(a.sleep)
    ids, dist = summarise(runs)
    errors = sum(1 for r in runs if r["status"] != 200)
    if not ids:
        print("route: no request returned a worker id; is the frontend on port 8300 serving assistant?")
        return 2
    observed = classify(ids)
    res = envelope.make(a.workers, a.n, errors, seed=711, track=a.track)
    if a.origin:
        res["origin"] = a.origin
    res.update({"label": label, "router_mode": want, "router_mode_reported": got, "prefix_id": prefix_id, "n": a.n,
                "worker_ids": [r["worker"] for r in runs], "distribution": dist, "observed": observed,
                "statuses": [r["status"] for r in runs]})
    if a.stream:
        res["ttft_ms"] = [r["ttft_ms"] for r in runs]
    if a.predict:
        res["prediction"] = a.predict
        res["matched"] = (a.predict == observed)
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)

    if a.control:
        res["prediction"] = None
        json.dump(res, open(out, "w"), indent=1)
        open(out, "a").write("\n")
        try:
            main_run = json.load(open(a.into))
        except Exception as e:
            print("route: cannot read %s (%s): run the kv run first" % (a.into, e))
            return 2
        main_run["control"] = {"file": os.path.relpath(out), "router_mode": want, "observed": observed, "worker_ids": res["worker_ids"],
                               "distribution": dist, "prefix_id": prefix_id}
        main_run["differs_from_control"] = main_run.get("observed") != observed
        json.dump(main_run, open(a.into, "w"), indent=1)
        open(a.into, "a").write("\n")
        print("control (%s): %s %s" % (want, observed, json.dumps(dist)))
        print("run (%s): predicted %s, observed %s; control observed %s; differs from control: %s"
              % (main_run.get("router_mode"), main_run.get("prediction"), main_run.get("observed"), observed, main_run["differs_from_control"]))
        return 0

    json.dump(res, open(out, "w"), indent=1)
    open(out, "a").write("\n")
    if a.predict:
        print("router mode %s: predicted %s, observed %s (%s) %s" % (want, a.predict, observed, "matched" if res["matched"] else "did not match", json.dumps(dist)))
    else:
        print("observed %s %s, %d errors, %.1fs" % (observed, json.dumps(dist), errors, time.time() - started))
    return 0


if __name__ == "__main__":
    sys.exit(main())
