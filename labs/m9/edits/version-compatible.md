# Version-compatible engine: what I saw

Built with: the previous release's TensorRT image and the flag --versionCompatible.
Served by: the pinned Triton image with --backend-config=tensorrt,version-compatible=true.
Result: write whether the embedder_trt model became ready, and the line of the server log that says so.
Against the rebuild route: write one difference you saw (build time, engine size, latency) and one you have not measured.
