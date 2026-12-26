#!/usr/bin/env python3
"""The agreement test: does the TensorRT engine give the same embeddings as the ONNX model it was compiled from?

Each sentence is sent, one at a time, to the reference model (embedder_onnx, ONNX Runtime) and to the model under test
(embedder_trt by default), with the same token ids. Two numbers summarise the differences over every sentence:
  max_abs_diff   the largest absolute difference of any one value of any one vector
  min_cosine     the smallest cosine similarity between a pair of vectors
The test passes when max_abs_diff is at most the tolerance's and min_cosine at least the tolerance's. The tolerance is
stated before the run: the defaults are in data/search/pipeline.json ("agreement") and can be given on the command line.

  uv run --no-project --with "$TOKENIZERS_SPEC" --with numpy python data/search/agree.py [--model M] [--out F]

Writes results/m4/agreement.json (the result envelope, the tolerance, the two numbers, the verdict, one row per sentence).
The last line is PASS agreement, FAIL agreement: <reason> or SKIP agreement: <reason>. Exit codes: 0 pass, 1 outside the
tolerance or the server refused a request, 2 the server or a file is not there.
"""
import argparse
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import nvlib  # noqa: E402
import searchlib  # noqa: E402

SENTENCES = [
    "parcel delayed",
    "my parcel has not arrived and the tracking page has said out for delivery since yesterday",
    "How do I change the delivery address for an order that has already shipped?",
    "Refund policy for damaged items",
    "The courier left the package at the wrong door; what are my options for getting it replaced or refunded?",
    "track order 12345",
]


def main():
    cfg = nvlib.config()
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://localhost:8000")
    ap.add_argument("--reference", default="embedder_onnx")
    ap.add_argument("--model", default="embedder_trt")
    ap.add_argument("--tokenizer", default=os.path.join(HERE, "embedder-tokenizer.json"))
    ap.add_argument("--max-abs-diff", type=float, default=cfg["agreement"]["max_abs_diff"])
    ap.add_argument("--min-cosine", type=float, default=cfg["agreement"]["min_cosine"])
    ap.add_argument("--out", default=os.path.join(nvlib.NV_LAB, "results", "m4", "agreement.json"))
    a = ap.parse_args()

    if not os.path.exists(a.tokenizer):
        print("SKIP agreement: %s is missing; run scripts/prepare-search.sh first" % a.tokenizer)
        sys.exit(2)
    from tokenizers import Tokenizer
    tok = Tokenizer.from_file(a.tokenizer)
    queries = json.load(open(os.path.join(HERE, "queries.json")))["queries"]
    texts = SENTENCES + [q["text"] for q in queries]
    started = nvlib.now()
    conn = nvlib.Conn(a.url)
    tcfg = cfg["tokenizer"]

    def embed(model, ids, mask):
        body = {"inputs": [nvlib.tensor("input_ids", "INT64", ids.shape, ids.reshape(-1)),
                           nvlib.tensor("attention_mask", "INT64", mask.shape, mask.reshape(-1))]}
        status, text, _ = conn.post("/v2/models/%s/infer" % model, body)
        if status == 0:
            print("SKIP agreement: the server does not answer at %s (%s)" % (a.url, text))
            sys.exit(2)
        if status != 200:
            print("FAIL agreement: HTTP %s from %s: %s" % (status, model, text[:500]))
            sys.exit(1)
        shape, data = nvlib.output(text, "embedding")
        return np.array(data, np.float64).reshape(shape)[0]

    rows = []
    for t in texts:
        ids, mask = searchlib.tokenize_query(tok, t, tcfg["min_len"], tcfg["max_len"])
        ref, got = embed(a.reference, ids, mask), embed(a.model, ids, mask)
        cos = float(ref @ got / (np.linalg.norm(ref) * np.linalg.norm(got)))
        rows.append({"text": t, "tokens": int(mask.sum()), "max_abs_diff": float(np.abs(ref - got).max()), "cosine": cos})

    worst = max(r["max_abs_diff"] for r in rows)
    lowest = min(r["cosine"] for r in rows)
    passed = bool(worst <= a.max_abs_diff and lowest >= a.min_cosine)
    result = dict(nvlib.envelope(started, len(rows), 0))
    result.update({"reference": a.reference, "model": a.model,
                   "tolerance": {"max_abs_diff": a.max_abs_diff, "min_cosine": a.min_cosine},
                   "max_abs_diff": worst, "min_cosine": lowest, "passed": passed, "rows": rows})
    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    with open(a.out, "w") as fh:
        json.dump(result, fh, indent=1)

    print("%s against %s, %d sentences" % (a.model, a.reference, len(rows)))
    print("largest absolute difference: %.3g   (tolerance %.3g)" % (worst, a.max_abs_diff))
    print("smallest cosine similarity : %.7f (tolerance %.4f)" % (lowest, a.min_cosine))
    print("wrote %s" % os.path.relpath(a.out, nvlib.NV_LAB))
    if passed:
        print("PASS agreement")
        sys.exit(0)
    print("FAIL agreement: outside the tolerance (largest difference %.3g, smallest cosine %.7f)" % (worst, lowest))
    sys.exit(1)


if __name__ == "__main__":
    main()
