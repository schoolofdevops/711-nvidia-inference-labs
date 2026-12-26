#!/usr/bin/env python3
"""Talk to the reference service the way Performance Analyzer does: with the Triton HTTP client, which sends tensors
in the binary extension. Prints one `key: value` line for each thing it checked; tests/reference.test.sh reads them.
usage: python reference_client.py PORT known_inputs.json
"""
import json
import sys

import numpy as np
import tritonclient.http as httpclient
from tritonclient.utils import InferenceServerException

port, known_path = sys.argv[1], sys.argv[2]
known = json.load(open(known_path))
x = np.array(known["inputs"], dtype=np.float32)
expected = np.array(known["expected"], dtype=np.float32)

c = httpclient.InferenceServerClient("127.0.0.1:" + port)
print("live:", c.is_server_live())
print("ready:", c.is_server_ready())
print("model ready:", c.is_model_ready("delay_classifier"))
md = c.get_model_metadata("delay_classifier")
print("metadata input:", md["inputs"][0]["name"], md["inputs"][0]["datatype"], md["inputs"][0]["shape"])
cfg = c.get_model_config("delay_classifier")
print("config max_batch_size:", cfg["max_batch_size"])
print("config instance:", cfg["instance_group"][0]["kind"], cfg["instance_group"][0]["count"])
print("config has dynamic_batching:", "dynamic_batching" in cfg)

inp = httpclient.InferInput("input__0", list(x.shape), "FP32")
inp.set_data_from_numpy(x, binary_data=True)
out = httpclient.InferRequestedOutput("output__0", binary_data=True)
res = c.infer("delay_classifier", [inp], outputs=[out])
got = res.as_numpy("output__0")
print("binary shape:", list(got.shape))
print("binary max abs diff: %.3e" % float(np.abs(got - expected).max()))

inp = httpclient.InferInput("input__0", list(x.shape), "FP32")
inp.set_data_from_numpy(x, binary_data=False)
res = c.infer("delay_classifier", [inp])
print("json max abs diff: %.3e" % float(np.abs(res.as_numpy("output__0") - expected).max()))

one = httpclient.InferInput("input__0", [1, 8], "FP32")
one.set_data_from_numpy(x[:1], binary_data=True)
for _ in range(4):
    c.infer("delay_classifier", [one])

st = c.get_inference_statistics("delay_classifier")["model_stats"][0]
print("stats inference_count:", st["inference_count"])
print("stats execution_count:", st["execution_count"])
print("stats success count:", st["inference_stats"]["success"]["count"])

bad = httpclient.InferInput("input__0", [20, 8], "INT32")
bad.set_data_from_numpy(np.zeros((20, 8), dtype=np.int32), binary_data=True)
try:
    c.infer("delay_classifier", [bad])
    print("wrong type: accepted")
except InferenceServerException as e:
    print("wrong type: refused:", str(e)[:100])
wrong = httpclient.InferInput("input__0", [20, 7], "FP32")
wrong.set_data_from_numpy(np.zeros((20, 7), dtype=np.float32), binary_data=True)
try:
    c.infer("delay_classifier", [wrong])
    print("wrong shape: accepted")
except InferenceServerException as e:
    print("wrong shape: refused:", str(e)[:100])
