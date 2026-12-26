#!/usr/bin/env python3
"""Compute the reference results of the retrieval check without Triton: the same pipeline run by ONNX Runtime on the CPU.

For each fixed query: tokenize, embed with the ONNX embedder, take the K closest passages from the index, pair-encode them
with the reranker's tokenizer, score them with the ONNX reranker, and rank. The index lookup and the pair encoding are the
functions of searchlib.py, the same ones the server's index_lookup model calls.

usage: uv run --no-project --with onnxruntime --with numpy --with "$TOKENIZERS_SPEC" python reference.py \
         --out data/search/reference.json   (every input has a default under data/search and models/)
"""
import argparse
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import searchlib  # noqa: E402

NV_LAB = os.path.abspath(os.path.join(HERE, "..", ".."))


def main():
    cfg = json.load(open(os.path.join(HERE, "pipeline.json")))
    ap = argparse.ArgumentParser()
    ap.add_argument("--embedder", default=os.path.join(NV_LAB, "models/embedder_onnx/1/model.onnx"))
    ap.add_argument("--reranker", default=os.path.join(NV_LAB, "models/reranker/1/model.onnx"))
    ap.add_argument("--embedder-tokenizer", default=os.path.join(HERE, "embedder-tokenizer.json"))
    ap.add_argument("--reranker-tokenizer", default=os.path.join(HERE, "reranker-tokenizer.json"))
    ap.add_argument("--index", default=os.path.join(HERE, "index.npy"))
    ap.add_argument("--corpus", default=os.path.join(HERE, "corpus.jsonl"))
    ap.add_argument("--queries", default=os.path.join(HERE, "queries.json"))
    ap.add_argument("--out", default=os.path.join(HERE, "reference.json"))
    a = ap.parse_args()

    import onnxruntime as ort
    from tokenizers import Tokenizer
    emb_tok = Tokenizer.from_file(a.embedder_tokenizer)
    rer_tok = Tokenizer.from_file(a.reranker_tokenizer)
    emb = ort.InferenceSession(a.embedder, providers=["CPUExecutionProvider"])
    rer = ort.InferenceSession(a.reranker, providers=["CPUExecutionProvider"])
    index = searchlib.load_index(a.index)
    passages = searchlib.load_corpus(a.corpus)
    k, p = cfg["k"], cfg["p"]
    tcfg = cfg["tokenizer"]

    out = []
    for q in json.load(open(a.queries))["queries"]:
        ids, mask = searchlib.tokenize_query(emb_tok, q["text"], tcfg["min_len"], tcfg["max_len"])
        vec = emb.run(None, {"input_ids": ids, "attention_mask": mask})[0][0]
        cand = searchlib.top_candidates(index, vec, k)
        pair_ids, pair_mask = searchlib.pair_encode(rer_tok, q["text"], [passages[int(i)]["text"] for i in cand], p)
        score = rer.run(None, {"pair_input_ids": pair_ids, "pair_attention_mask": pair_mask})[0].reshape(-1)
        out.append({"id": q["id"], "text": q["text"], "candidates": [int(i) for i in cand],
                    "scores": [float(s) for s in score], "ranked": searchlib.rank(cand, score)})
    with open(a.out, "w") as fh:
        json.dump({"k": k, "p": p, "queries": out}, fh, indent=1)
    print("reference: %d queries, top result of the first: passage %d -> %s" % (len(out), out[0]["ranked"][0], a.out))


if __name__ == "__main__":
    main()
