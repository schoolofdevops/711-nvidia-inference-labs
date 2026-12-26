#!/usr/bin/env python3
"""Build xgboost.json for the fault classifier-wrong-labels from the classifier file of data/classifier.

Every leaf value and the base score are negated in margin space, so the model answers with one minus the right
probability: the labels are swapped, the file still loads. Standard library only.
usage: python3 make_flipped_model.py [SRC [OUT]]
"""
import json
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
src = sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, "..", "..", "..", "nv-lab", "data", "classifier", "xgboost.json")
out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(here, "xgboost.json")

model = json.load(open(src))
param = model["learner"]["learner_model_param"]
base = float(param["base_score"].strip("[]"))
param["base_score"] = "[%s]" % repr(round(1.0 - base, 6))
for tree in model["learner"]["gradient_booster"]["model"]["trees"]:
    left = tree["left_children"]
    tree["split_conditions"] = [-v if left[i] == -1 else v for i, v in enumerate(tree["split_conditions"])]
    tree["base_weights"] = [-v for v in tree["base_weights"]]
json.dump(model, open(out, "w"), separators=(",", ":"))
print("wrote", out)
