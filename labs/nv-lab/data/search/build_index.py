#!/usr/bin/env python3
"""Build the prebuilt index: the embedding of every passage of corpus.jsonl, one unit vector a row, in a NumPy file.

Runs the ONNX embedder (models/embedder_onnx/1/model.onnx, prepared in module 2) with ONNX Runtime on the CPU and the
embedder's tokenizer. No random numbers are involved, so the same corpus and the same model file give the same index.

usage: uv run --no-project --with onnxruntime --with numpy --with "$TOKENIZERS_SPEC" python build_index.py \
         --onnx models/embedder_onnx/1/model.onnx --tokenizer data/search/embedder-tokenizer.json \
         --corpus data/search/corpus.jsonl --out data/search/index.npy
"""
import argparse
import hashlib
import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import searchlib  # noqa: E402


def sha256_of(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--onnx", required=True)
    ap.add_argument("--tokenizer", required=True)
    ap.add_argument("--corpus", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--batch", type=int, default=16)
    ap.add_argument("--max-len", type=int, default=128)
    a = ap.parse_args()

    import onnxruntime as ort
    from tokenizers import Tokenizer
    tok = Tokenizer.from_file(a.tokenizer)
    sess = ort.InferenceSession(a.onnx, providers=["CPUExecutionProvider"])
    passages = searchlib.load_corpus(a.corpus)
    vectors = []
    for start in range(0, len(passages), a.batch):
        rows = []
        for p in passages[start:start + a.batch]:
            ids, mask = searchlib.tokenize_query(tok, p["text"], 1, a.max_len)
            rows.append((ids[0], mask[0]))
        n = max(len(r[0]) for r in rows)
        ids = np.zeros((len(rows), n), np.int64)
        mask = np.zeros((len(rows), n), np.int64)
        for i, (x, m) in enumerate(rows):
            ids[i, :len(x)] = x
            mask[i, :len(m)] = m
        vectors.append(sess.run(None, {"input_ids": ids, "attention_mask": mask})[0])
    index = np.concatenate(vectors).astype(np.float32)
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    np.save(a.out, index)
    meta = {"passages": len(passages), "width": int(index.shape[1]), "corpus_sha256": sha256_of(a.corpus),
            "onnx_sha256": sha256_of(a.onnx)}
    with open(os.path.splitext(a.out)[0] + ".meta.json", "w") as fh:
        json.dump(meta, fh, indent=1)
    norms = np.linalg.norm(index, axis=1)
    print("index: %d passages, width %d, norms %.4f to %.4f -> %s" % (len(passages), index.shape[1], norms.min(), norms.max(), a.out))


if __name__ == "__main__":
    main()
