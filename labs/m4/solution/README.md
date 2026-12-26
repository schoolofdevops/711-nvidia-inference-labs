# Module 4: solution

The pipeline as it stands at the end of the lab, minus the engine itself:

- `models/embedder_trt/config.pbtxt` and `models/search_pipeline/config.pbtxt`, the two files you write
- the three supplied models (`query_tokenizer`, `index_lookup`, `reranker/config.pbtxt`) and the encoder's ONNX configuration
- `engines/build-manifest.json`, which holds the engine's recipe and no engine

An engine is a file compiled for one GPU, one TensorRT build and one profile, so it is never stored or shared.
After `scripts/restore.sh m4 --solution`, run `scripts/rebuild-engine.sh` to compile it on your GPU and put it in
`models/embedder_trt/1/model.plan`. Your own `results/m4/` files are never overwritten.
