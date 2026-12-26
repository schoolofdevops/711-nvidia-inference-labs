"""The search logic the pipeline and its reference share, so that the two cannot drift apart.

The Triton model `index_lookup` (inside the server) and `reference.py` (outside it) both import this file; the server
sees it at /data/search because the lab mounts this folder there. It needs only NumPy and the tokenizers package.

  tokenize_query  text -> input_ids, attention_mask of shape [1, L], L at least min_len, at most max_len
  load_corpus     corpus.jsonl -> list of passages (a dict with id, title, text)
  load_index      index.npy -> float32 matrix [N, D] of unit vectors, row i is passage i
  top_candidates  the K passage ids closest to an embedding (dot product of unit vectors), best first
  pair_encode     the query and each candidate passage as one pair, truncated and padded to P tokens
  rank            candidate ids and scores -> ids best first (a tie is broken by the lower id)
"""
import json

import numpy as np


def _plain(tok):
    """The tokenizer files may carry padding of their own; every call here pads by hand."""
    try:
        tok.no_padding()
    except AttributeError:
        pass
    return tok


def tokenize_query(tok, text, min_len, max_len):
    _plain(tok)
    tok.enable_truncation(max_length=max_len)
    ids = tok.encode(text).ids
    n = max(len(ids), min_len)
    out_ids = np.zeros((1, n), np.int64)
    out_mask = np.zeros((1, n), np.int64)
    out_ids[0, :len(ids)] = ids
    out_mask[0, :len(ids)] = 1
    return out_ids, out_mask


def load_corpus(path):
    with open(path) as fh:
        return [json.loads(line) for line in fh if line.strip()]


def load_index(path):
    return np.load(path).astype(np.float32)


def top_candidates(index, embedding, k):
    scores = index @ np.asarray(embedding, np.float32).reshape(-1)
    return np.argsort(-scores, kind="stable")[:k].astype(np.int64)


def pair_encode(tok, query, passages, p):
    _plain(tok)
    tok.enable_truncation(max_length=p)
    ids = np.zeros((len(passages), p), np.int64)
    mask = np.zeros((len(passages), p), np.int64)
    for r, passage in enumerate(passages):
        enc = tok.encode(query, passage)
        n = min(len(enc.ids), p)
        ids[r, :n] = enc.ids[:n]
        mask[r, :n] = 1
    return ids, mask


def rank(passage_ids, scores):
    pairs = sorted(zip([int(i) for i in passage_ids], [float(s) for s in np.asarray(scores).reshape(-1)]),
                   key=lambda t: (-t[1], t[0]))
    return [i for i, _ in pairs]
