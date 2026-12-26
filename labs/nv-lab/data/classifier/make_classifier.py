#!/usr/bin/env python3
"""Train a tiny synthetic binary classifier (XGBoost, 8 features, fixed seeds) and write the model file plus
20 known inputs with their expected probabilities. Run: uv run --no-project --with xgboost --with numpy python make_classifier.py --out DIR"""
import argparse
import json
import os

import numpy as np
import xgboost as xgb


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)

    rng = np.random.default_rng(711)
    n, f = 2000, 8
    x = rng.normal(size=(n, f)).astype(np.float32)
    w = np.array([1.2, -0.8, 0.5, 0.0, 0.9, -0.4, 0.3, 0.0])
    z = x @ w + 0.6 * x[:, 0] * x[:, 1] - 0.5 * (x[:, 2] > 0.5) + rng.normal(scale=0.5, size=n)
    y = (z > 0).astype(np.float32)

    params = {"objective": "binary:logistic", "max_depth": 4, "eta": 0.3, "seed": 711,
              "nthread": 1, "tree_method": "hist"}
    booster = xgb.train(params, xgb.DMatrix(x, label=y), num_boost_round=40)
    path = os.path.join(a.out, "xgboost.json")
    booster.save_model(path)

    # expected values come from the saved file, so the file and the numbers cannot drift apart
    reloaded = xgb.Booster()
    reloaded.load_model(path)
    xk = np.random.default_rng(712).normal(size=(20, f)).astype(np.float32)
    p = reloaded.predict(xgb.DMatrix(xk))

    known = {"xgboost_version": xgb.__version__, "features": f,
             "inputs": xk.tolist(), "expected": [float(v) for v in p],
             "positive_rate_train": float(y.mean())}
    with open(os.path.join(a.out, "known_inputs.json"), "w") as fh:
        json.dump(known, fh)
    print("xgboost", xgb.__version__, "model bytes", os.path.getsize(path))
    print("train positive rate %.3f" % y.mean())
    print("first expected probabilities:", [round(float(v), 4) for v in p[:5]])
    with open(path) as fh:
        head = json.load(fh)
    print("model json top-level keys:", sorted(head.keys()), "version:", head.get("version"))


if __name__ == "__main__":
    main()
