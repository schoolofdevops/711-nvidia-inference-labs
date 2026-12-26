# Module 4: start

Module 4 starts with the pipeline's three supplied models and the encoder's ONNX configuration:

- `models/query_tokenizer/` and `models/index_lookup/` (Python models) and `models/reranker/config.pbtxt`
- `models/embedder_onnx/config.pbtxt`, the same file as at the end of module 2. It is the reference the engine is
  compared with, so module 4 starts from a known copy.

`scripts/restore.sh m4` removes the two pieces you write in this module (`models/embedder_trt/` and
`models/search_pipeline/`) and the engine record `engines/build-manifest.json`. The encoder file
`models/embedder_onnx/1/model.onnx`, the reranker's `models/reranker/1/model.onnx`, your engines in `engines/`, your
`results/` and your `decision/` records are never deleted.
