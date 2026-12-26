# traces/m1: an older TensorRT-LLM build command on three releases

**Origin:** instructor trace. **Path:** one GPU. Captured once, on 2026-12-24, in the probe batch of this course.

## What was run

On each of three TensorRT-LLM release images, two commands and one listing:

| File | What it holds |
|---|---|
| `trtllm-build-<release>.help.txt` | `trtllm-build --help` and its exit code |
| `trtllm-build-<release>.tutorial.txt` | `trtllm-build --checkpoint_dir ./tllm_checkpoint_1gpu_fp16 --output_dir ./trt_engines/fp16/1-gpu --gemm_plugin float16`, the last 40 lines of output and the exit code |
| `trtllm-tools-<release>.txt` | which `trtllm-*` commands are on the path, where `convert_checkpoint.py` is found, the package version |

Each command ran inside the image like this (the tutorial command from `/tmp`, with no checkpoint directory
present, and its output cut to the last 40 lines):

```text
docker run --rm --gpus all --entrypoint bash <image> -c 'timeout 120 <command> 2>&1; echo "exit code: $?"'
```

The first line of each `trtllm-build-*` file (`$ trtllm-build ...`) was written by the batch script to label the
file. Every line after it is the command's own output, unedited.

## The machine and the images

- Google Cloud `g2-standard-16`, one NVIDIA L4 (23034 MiB), driver 580.196.07, Ubuntu 24.04.5, Docker 29.10.2,
  NVIDIA Container Toolkit 1.20.2.
- `nvcr.io/nvidia/tensorrt-llm/release:1.2.0`, digest `sha256:4c120954694e33e9d1bd206b422728f53e65df0d1e9718656de33a995a09c457`
- `nvcr.io/nvidia/tensorrt-llm/release:1.3.0`, digest `sha256:bb9a0c29b6b5f52e142c324eb2f4e2f114fc7573dc1c6d4d1495e4ebc6afdfbf`
- `nvcr.io/nvidia/tensorrt-llm/release:1.4.0rc5`, digest `sha256:f3b53b04cc781ddfe5c6918a95c6a1e1c85c22cbdc99dadd8949f8b10dee8c61`
  (the release `pins.env` names as `TRTLLM_IMAGE`)
- All three pulled with no NGC login. Each is 54 to 59 GB on disk.

## What these files show

- Release 1.2.0 has `trtllm-build`. The tutorial command starts, prints its settings and stops with exit code 1
  because the checkpoint directory it was pointed at does not exist.
- Releases 1.3.0 and 1.4.0rc5 do not have `trtllm-build`. Both commands end with exit code 127.
- `trtllm-serve` and `trtllm-bench` are present in all three.

## What they do not show

- No model was converted, built or served. Nothing here measures speed or memory.
- The message on 1.3.0 and 1.4.0rc5 reads `timeout: failed to run command 'trtllm-build'` because the command ran
  under `timeout`. Run directly in a shell, the wording of the "not found" message is the shell's own; the exit
  code is 127 either way.
- Releases between these three, and releases after 1.4.0rc5, were not run.
- The `pins_sha` in each envelope is the hash of the probe batch's resolved pins file, which lists 1.4.0rc5 but
  not 1.2.0 or 1.3.0. The digests above identify those two images.
