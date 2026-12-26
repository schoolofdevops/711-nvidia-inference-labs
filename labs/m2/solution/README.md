# Module 2: solution

The two configurations as they stand at the end of the lab, and the classifier's model file:

- `models/delay_classifier/config.pbtxt` and `1/xgboost.json` (a copy of `data/classifier/xgboost.json`)
- `models/embedder_onnx/config.pbtxt`

`scripts/restore.sh m2 --solution` puts these in place. The encoder's `1/model.onnx` is about 90 MB, so it is
prepared, not stored: run `scripts/prepare-embedder.sh` once. Your own `results/m2/` files are never overwritten.
