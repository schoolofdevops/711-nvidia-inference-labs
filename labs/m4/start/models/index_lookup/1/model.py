"""index_lookup: a query embedding in, the K closest passages out, each already paired with the query for the reranker.

The index (data/search/index.npy, one unit vector for each of the corpus passages) and the corpus are read from
/data/search, which the lab mounts read-only. The search is a dot product over the whole index: a corpus of this size does not
need an approximate index, and an exact one keeps the retrieval check deterministic. The pair encoding uses the reranker's
tokenizer, truncated and padded to P tokens.
"""
import json
import os
import sys

import numpy as np
import triton_python_backend_utils as pb_utils


class TritonPythonModel:
    def initialize(self, args):
        cfg = json.loads(args["model_config"])
        par = {k: v["string_value"] for k, v in cfg.get("parameters", {}).items()}
        d = par.get("DATA_DIR", "/data/search")
        self.k, self.p = int(par.get("K", 8)), int(par.get("P", 64))
        sys.path.insert(0, d)
        import searchlib
        from tokenizers import Tokenizer
        self.searchlib = searchlib
        self.index = searchlib.load_index(os.path.join(d, "index.npy"))
        self.passages = searchlib.load_corpus(os.path.join(d, "corpus.jsonl"))
        self.tok = Tokenizer.from_file(os.path.join(d, "reranker-tokenizer.json"))

    def execute(self, requests):
        responses = []
        for request in requests:
            try:
                q = pb_utils.get_input_tensor_by_name(request, "query").as_numpy().reshape(-1)[0]
                text = q.decode("utf-8") if isinstance(q, bytes) else str(q)
                emb = pb_utils.get_input_tensor_by_name(request, "embedding").as_numpy().reshape(-1)
                top = self.searchlib.top_candidates(self.index, emb, self.k)
                ids, mask = self.searchlib.pair_encode(self.tok, text, [self.passages[int(i)]["text"] for i in top], self.p)
                responses.append(pb_utils.InferenceResponse(output_tensors=[
                    pb_utils.Tensor("passage_ids", top.astype(np.int64)),
                    pb_utils.Tensor("pair_input_ids", ids), pb_utils.Tensor("pair_attention_mask", mask)]))
            except Exception as e:
                responses.append(pb_utils.InferenceResponse(error=pb_utils.TritonError(repr(e))))
        return responses
