#!/usr/bin/env python3
"""Send one request of a chosen size straight to a model, with made-up token ids, and print what comes back.

Used to try inputs at and outside the engine's shape profile: a length (tokens in each sequence) and a batch (sequences).

  uv run --no-project --with numpy python data/search/engine_input.py --model embedder_trt --length 129 --batch 1

Prints one line "length L batch B -> HTTP status" and, for an answer, the output's shape, or, for a refusal, the server's
message. Exit codes: 0 the server answered, 1 the server refused the request, 2 the server is not there.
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
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://localhost:8000")
    ap.add_argument("--model", default="embedder_trt")
    ap.add_argument("--length", type=int, required=True)
    ap.add_argument("--batch", type=int, default=1)
    a = ap.parse_args()
    ids = np.full((a.batch, a.length), 2023, np.int64)
    mask = np.ones_like(ids)
    body = {"inputs": [nvlib.tensor("input_ids", "INT64", ids.shape, ids.reshape(-1)),
                       nvlib.tensor("attention_mask", "INT64", mask.shape, mask.reshape(-1))]}
    status, text, _ = nvlib.Conn(a.url).post("/v2/models/%s/infer" % a.model, body)
    print("length %d batch %d -> HTTP %s" % (a.length, a.batch, status))
    if status == 0:
        print("SKIP engine_input: the server does not answer at %s (%s)" % (a.url, text))
        sys.exit(2)
    if status != 200:
        try:
            print(json.loads(text).get("error", text)[:600])
        except ValueError:
            print(text[:600])
        sys.exit(1)
    shape, _ = nvlib.output(text, "embedding")
    print("output shape %s" % shape)


if __name__ == "__main__":
    main()
