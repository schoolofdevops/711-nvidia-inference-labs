#!/usr/bin/env python3
"""Time each step of the search pipeline, and the whole ensemble, over the ten fixed queries.

The four steps are called one at a time, each with the real output of the step before it:
  query_tokenizer -> embedder_trt -> index_lookup -> reranker
and the ensemble (search_pipeline) is called on the same query. Every call is timed from the client with a persistent HTTP
connection, so each step carries the same fixed cost of one request on the same machine; compare the steps with each
other, and do not add them up and expect the ensemble's time (the ensemble passes tensors inside the server).
The first calls are a warm-up and are not counted.

  uv run --no-project --with numpy python data/search/step_timing.py [--out F] [--samples N]

Writes results/m4/steps.csv with the columns step, mean_ms, p95_ms, share, sample_size and a sidecar steps.csv.meta.json with
the result envelope. share is a step's mean divided by the sum of the four steps' means; the pipeline row has none.
The last line is PASS step-timing, FAIL step-timing: <reason> or SKIP step-timing: <reason>. Exit codes: 0 done, 1 the
server refused a request, 2 the server is not there.
"""
import argparse
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import nvlib  # noqa: E402


def main():
    cfg = nvlib.config()
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://localhost:8000")
    ap.add_argument("--pipeline", default="search_pipeline")
    ap.add_argument("--embedder", default="embedder_trt")
    ap.add_argument("--samples", type=int, default=cfg["timing"]["samples"])
    ap.add_argument("--warmup", type=int, default=cfg["timing"]["warmup"])
    ap.add_argument("--out", default=os.path.join(nvlib.NV_LAB, "results", "m4", "steps.csv"))
    a = ap.parse_args()

    queries = [q["text"] for q in json.load(open(os.path.join(HERE, "queries.json")))["queries"]]
    conn = nvlib.Conn(a.url)
    names = ["query_tokenizer", a.embedder, "index_lookup", "reranker"]
    times = {n: [] for n in names + [a.pipeline]}
    errors = 0

    def call(model, inputs):
        status, text, secs = conn.post("/v2/models/%s/infer" % model, {"inputs": inputs})
        if status == 0:
            print("SKIP step-timing: the server does not answer at %s (%s)" % (a.url, text))
            sys.exit(2)
        if status != 200:
            print("FAIL step-timing: HTTP %s from %s: %s" % (status, model, text[:500]))
            sys.exit(1)
        return text, secs * 1000.0

    started = nvlib.now()
    for i in range(a.warmup + a.samples):
        q = queries[i % len(queries)]
        keep = i >= a.warmup
        text, ms = call("query_tokenizer", [nvlib.tensor("query", "BYTES", [1], [q])])
        t = {"query_tokenizer": ms}
        shape, ids = nvlib.output(text, "input_ids")
        _, mask = nvlib.output(text, "attention_mask")
        text, t[a.embedder] = call(a.embedder, [nvlib.tensor("input_ids", "INT64", shape, ids), nvlib.tensor("attention_mask", "INT64", shape, mask)])
        _, vec = nvlib.output(text, "embedding")
        text, t["index_lookup"] = call("index_lookup", [nvlib.tensor("query", "BYTES", [1], [q]), nvlib.tensor("embedding", "FP32", [1, len(vec)], vec)])
        pshape, pids = nvlib.output(text, "pair_input_ids")
        _, pmask = nvlib.output(text, "pair_attention_mask")
        _, t["reranker"] = call("reranker", [nvlib.tensor("pair_input_ids", "INT64", pshape, pids), nvlib.tensor("pair_attention_mask", "INT64", pshape, pmask)])
        _, t[a.pipeline] = call(a.pipeline, [nvlib.tensor("query", "BYTES", [1], [q])])
        if keep:
            for k, v in t.items():
                times[k].append(v)

    means = {n: float(np.mean(times[n])) for n in times}
    total = sum(means[n] for n in names)
    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    with open(a.out, "w") as fh:
        fh.write("step,mean_ms,p95_ms,share,sample_size\n")
        for n in names:
            fh.write("%s,%.3f,%.3f,%.4f,%d\n" % (n, means[n], float(np.percentile(times[n], 95)), means[n] / total, len(times[n])))
        fh.write("%s,%.3f,%.3f,,%d\n" % (a.pipeline, means[a.pipeline], float(np.percentile(times[a.pipeline], 95)), len(times[a.pipeline])))
    meta = dict(nvlib.envelope(started, a.samples, errors))
    meta.update({"file": os.path.basename(a.out), "warmup": a.warmup, "queries": len(queries),
                 "method": "one persistent HTTP connection; each step called alone with the previous step's output; the ensemble called on the same query"})
    with open(a.out + ".meta.json", "w") as fh:
        json.dump(meta, fh, indent=1)

    owner = max(names, key=lambda n: means[n])
    print("%d samples for each step after %d warm-up rounds" % (a.samples, a.warmup))
    print("the largest share of the four steps: %s, %.0f%%" % (owner, 100.0 * means[owner] / total))
    print("wrote %s" % os.path.relpath(a.out, nvlib.NV_LAB))
    print("PASS step-timing")


if __name__ == "__main__":
    main()
