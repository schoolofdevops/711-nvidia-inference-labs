"""query_tokenizer: text in, token ids out. Runs on the CPU in Triton's Python backend.

The tokenizer file is the encoder's own (data/search/embedder-tokenizer.json, mounted at /data/search). A query is cut at
MAX_LEN tokens and padded up to MIN_LEN, which are the lowest and highest sequence lengths of the engine's shape profile, so
every query the pipeline accepts is one the engine accepts. Only the tokenizers package is imported (pinned in pins.env).
"""
import json
import os
import sys
import time

import numpy as np
import triton_python_backend_utils as pb_utils


class TritonPythonModel:
    def initialize(self, args):
        cfg = json.loads(args["model_config"])
        par = {k: v["string_value"] for k, v in cfg.get("parameters", {}).items()}
        self.data_dir = par.get("DATA_DIR", "/data/search")
        self.min_len, self.max_len = int(par.get("MIN_LEN", 8)), int(par.get("MAX_LEN", 128))
        sys.path.insert(0, self.data_dir)
        import searchlib
        from tokenizers import Tokenizer
        self.searchlib = searchlib
        self.tok = Tokenizer.from_file(os.path.join(self.data_dir, "embedder-tokenizer.json"))
        self.slow_file = os.path.join(os.path.dirname(os.path.abspath(__file__)), "slow_ms")

    def _slow(self):
        # A file named slow_ms next to this one holds a number of milliseconds to wait on every request (the lab's fault).
        try:
            with open(self.slow_file) as fh:
                ms = float(fh.read().strip() or 0)
        except (OSError, ValueError):
            return
        if ms > 0:
            time.sleep(ms / 1000.0)

    def execute(self, requests):
        responses = []
        for request in requests:
            try:
                self._slow()
                q = pb_utils.get_input_tensor_by_name(request, "query").as_numpy().reshape(-1)[0]
                text = q.decode("utf-8") if isinstance(q, bytes) else str(q)
                ids, mask = self.searchlib.tokenize_query(self.tok, text, self.min_len, self.max_len)
                responses.append(pb_utils.InferenceResponse(output_tensors=[
                    pb_utils.Tensor("input_ids", ids), pb_utils.Tensor("attention_mask", mask)]))
            except Exception as e:
                responses.append(pb_utils.InferenceResponse(error=pb_utils.TritonError(repr(e))))
        return responses
