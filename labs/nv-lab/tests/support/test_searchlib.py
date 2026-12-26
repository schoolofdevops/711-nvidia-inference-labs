#!/usr/bin/env python3
"""Unit tests of data/search/searchlib.py with a tiny word-level tokenizer. Prints 'not ok - ...' for each failure and a
last line '<n> tests, <m> failed'.  usage: python test_searchlib.py SEARCH_DIR TOKENIZER_JSON"""
import sys

import numpy as np
from tokenizers import Tokenizer

search_dir, tok_path = sys.argv[1], sys.argv[2]
sys.path.insert(0, search_dir)
import searchlib  # noqa: E402

tests = fails = 0


def check(name, cond):
    global tests, fails
    tests += 1
    if not cond:
        fails += 1
        print("not ok - " + name)


tok = Tokenizer.from_file(tok_path)

# tokenize_query: padded up to min_len, cut at max_len, mask marks the real tokens
ids, mask = searchlib.tokenize_query(tok, "parcel delayed", 8, 128)
check("min length padding: shape", ids.shape == (1, 8) and mask.shape == (1, 8))
check("min length padding: mask sum is the token count", int(mask.sum()) == 2)
check("min length padding: dtype", ids.dtype == np.int64 and mask.dtype == np.int64)
check("padding positions are zero", int(ids[0, 2:].sum()) == 0)
long_text = " ".join(["parcel"] * 300)
ids, mask = searchlib.tokenize_query(tok, long_text, 8, 128)
check("truncated at max_len", ids.shape == (1, 128) and int(mask.sum()) == 128)
ids, mask = searchlib.tokenize_query(tok, "refund policy for damaged items and more words here please", 8, 128)
check("longer than min_len is not padded", ids.shape[1] == int(mask.sum()))

# corpus and index
corpus = searchlib.load_corpus(search_dir + "/corpus.jsonl")
check("corpus has 120 passages", len(corpus) == 120)
check("corpus ids are the row numbers", [p["id"] for p in corpus] == list(range(120)))
rng = np.random.default_rng(1)
idx = rng.normal(size=(50, 6)).astype(np.float32)
idx /= np.linalg.norm(idx, axis=1, keepdims=True)
np.save("index-test.npy", idx)
back = searchlib.load_index("index-test.npy")
check("index round trip", back.dtype == np.float32 and np.allclose(back, idx))

# top_candidates: the K closest by dot product, best first, stable on ties
q = idx[17]
top = searchlib.top_candidates(idx, q, 5)
check("the query's own row is the closest", int(top[0]) == 17)
check("K ids, int64", top.shape == (5,) and top.dtype == np.int64)
brute = sorted(range(50), key=lambda i: (-float(idx[i] @ q), i))[:5]
check("same as brute force", [int(i) for i in top] == brute)
tie = np.ones((4, 3), np.float32)
check("ties go to the lower id", [int(i) for i in searchlib.top_candidates(tie, np.ones(3), 3)] == [0, 1, 2])

# pair_encode: the query and the passage as one pair, padded and cut to P
pids, pmask = searchlib.pair_encode(tok, "refund policy", ["damaged items", "parcel delayed " * 100], 16)
check("pair shape", pids.shape == (2, 16) and pmask.shape == (2, 16))
check("short pair: mask counts query and passage tokens", int(pmask[0].sum()) == 4)
check("long pair cut at P", int(pmask[1].sum()) == 16)
check("pair ids equal a direct encode", [int(x) for x in pids[0, :4]] == tok.encode("refund policy", "damaged items").ids[:4])

# rank: by score, best first; a tie goes to the lower id
check("rank order", searchlib.rank([5, 9, 2], [[0.1], [0.9], [0.5]]) == [9, 2, 5])
check("rank tie", searchlib.rank([7, 3], [1.0, 1.0]) == [3, 7])

print("%d tests, %d failed" % (tests, fails))
sys.exit(1 if fails else 0)
