# When the embedder engine must be rebuilt

An engine is compiled for one exact combination. Rebuild it when any one of these changes:

- The ONNX model file. The engine is a compiled copy of that file; a different file needs a different engine. Compare
  the file's SHA-256, as engines/build-manifest.json records it.
- The TensorRT image that builds the engine. Compare the image digest, not the version number: two builds of TensorRT
  can print the same version, and an engine from one does not load in the other's Triton.
- The Triton image that loads the engine. The server must be the build the engine was made for.
- The GPU model. An engine is tuned to one GPU architecture and does not move to another.
- The shape profile (the smallest, usual and largest sizes) or the precision. Both are fixed when the engine is built.

Check with scripts/engine-check.sh before every deploy. REBUILD means build again; do not copy an engine between machines.
