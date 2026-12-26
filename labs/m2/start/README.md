# Module 2: start

Module 2 begins from the Setup page with no model repository. `scripts/restore.sh m2` removes the two model
configurations you write in this module (`models/delay_classifier/` and `models/embedder_onnx/config.pbtxt`) and
leaves everything else alone: the prepared encoder file `models/embedder_onnx/1/model.onnx`, your `results/` and
your `decision/` records are never deleted.
