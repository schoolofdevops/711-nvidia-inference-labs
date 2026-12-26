#!/usr/bin/env python3
"""Send sentences to the embedder served by Triton and keep the vectors.

Run it from the nv-lab folder, with the tokenizer package the course pins:

    uv run --no-project --with "$TOKENIZERS_SPEC" --with numpy python data/embedder/embed.py [sentence ...]

The encoder takes token ids, not text, so this script tokenizes each sentence with the model's own tokenizer file
(data/embedder/tokenizer.json), sends it to the v2 inference address as an INT64 tensor of shape [1, tokens], and
then sends all sentences together as one padded batch. It prints the token counts, the embedding width and the norms,
checks that the batch gives the same vectors as the one-at-a-time requests, and writes results/m2/embedding.json
with the result envelope (origin, path, gpu, pins_sha, seed, started_at, sample_size, errors).

Exit codes: 0 done, 1 the server refused a request, 2 the server or a file is not there.
"""
import argparse
import datetime
import hashlib
import json
import os
import sys
import urllib.error
import urllib.request

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
NV_LAB = os.path.abspath(os.path.join(HERE, "..", ".."))

SENTENCES = [
    "parcel delayed",
    "my parcel has not arrived and the tracking page has said out for delivery since yesterday",
    "How do I change the delivery address for an order that has already shipped?",
    "Refund policy for damaged items",
    "The courier left the package at the wrong door; what are my options for getting it replaced or refunded?",
    "track order 12345",
]
MIN_LEN = 8  # the length the proven runs padded to; padded positions carry attention_mask 0 and change no vector


def post(url, body):
    req = urllib.request.Request(url, data=json.dumps(body).encode(), method="POST",
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
    except Exception as e:  # connection refused, timeout
        return 0, "%s: %s" % (type(e).__name__, e)


def padded(rows):
    n = max(max(len(r) for r in rows), MIN_LEN)
    ids = np.zeros((len(rows), n), np.int64)
    mask = np.zeros((len(rows), n), np.int64)
    for i, r in enumerate(rows):
        ids[i, :len(r)] = r
        mask[i, :len(r)] = 1
    return ids, mask


def sha256_of(path):
    try:
        return hashlib.sha256(open(path, "rb").read()).hexdigest()
    except OSError:
        return "unknown"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("sentences", nargs="*")
    ap.add_argument("--url", default="http://localhost:8000")
    ap.add_argument("--model", default="embedder_onnx")
    ap.add_argument("--tokenizer", default=os.path.join(HERE, "tokenizer.json"))
    ap.add_argument("--out", default=os.path.join(NV_LAB, "results", "m2", "embedding.json"))
    ap.add_argument("--path", default="cpu")
    a = ap.parse_args()
    sentences = a.sentences or SENTENCES

    if not os.path.exists(a.tokenizer):
        print("SKIP embed: %s is missing; run scripts/prepare-embedder.sh first" % a.tokenizer)
        sys.exit(2)
    from tokenizers import Tokenizer
    tok = Tokenizer.from_file(a.tokenizer)
    tok.no_padding()
    rows = [tok.encode(s).ids for s in sentences]
    started = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    def call(ids, mask):
        body = {"inputs": [{"name": n, "datatype": "INT64", "shape": list(v.shape), "data": v.reshape(-1).tolist()}
                           for n, v in (("input_ids", ids), ("attention_mask", mask))]}
        status, text = post("%s/v2/models/%s/infer" % (a.url, a.model), body)
        if status == 0:
            print("SKIP embed: the server does not answer at %s (%s)" % (a.url, text))
            sys.exit(2)
        if status != 200:
            print("FAIL embed: HTTP %s from %s: %s" % (status, a.model, text[:600]))
            sys.exit(1)
        out = json.loads(text)["outputs"][0]
        return np.array(out["data"], np.float32).reshape(out["shape"])

    single = [call(*padded([r]))[0] for r in rows]
    batch = call(*padded(rows))
    vectors = np.stack(single)
    norms = np.linalg.norm(vectors, axis=1)
    diff = float(np.abs(batch - vectors).max())

    print("sentences: %d, token counts: %s" % (len(sentences), [len(r) for r in rows]))
    print("embedding width: %d" % vectors.shape[1])
    print("norms: smallest %.4f, largest %.4f" % (norms.min(), norms.max()))
    print("one batch of %d against %d single requests: largest difference %.2g" % (len(rows), len(rows), diff))

    result = {
        "origin": os.environ.get("NV_ORIGIN", "learner-run"), "path": a.path, "gpu": "none",
        "pins_sha": sha256_of(os.path.join(NV_LAB, "pins.env")), "seed": None, "started_at": started,
        "sample_size": len(sentences), "errors": 0,
        "model": a.model, "width": int(vectors.shape[1]), "sentences": sentences,
        "token_lengths": [len(r) for r in rows], "norms": [float(n) for n in norms],
        "batch_max_abs_diff": diff, "vectors": vectors.tolist(),
    }
    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    with open(a.out, "w") as fh:
        json.dump(result, fh)
    print("wrote %s" % os.path.relpath(a.out))


if __name__ == "__main__":
    main()
