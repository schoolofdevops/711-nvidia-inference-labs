# Calibration: traces/m5

Origin: instructor-trace. Path: one-gpu. Track: real. Made on: NVIDIA L4, 23034 MiB, host memory 62 GiB.
Model: Qwen/Qwen2.5-7B-Instruct at revision a09a35458c702b33eeacc393d103063234e8bc28.
Images: vLLM vllm/vllm-openai@sha256:626d4b152473e627bf5e90e91e4e37a654e9e3701c27926e89acec55a6cc3c56; TensorRT-LLM nvcr.io/nvidia/tensorrt-llm/release@sha256:f3b53b04cc781ddfe5c6918a95c6a1e1c85c22cbdc99dadd8949f8b10dee8c61; load tool AIPerf 0.15.0.
Settings: context limit 4096 on both engines; the values of llm/tracks.env for the real track; temperature 0.

Comparison: mix a, 1 requests a second, 90 s blocks after 45 s warm-up, schedule abba, measure itl_ms, smallest difference 5 percent, verdict inconclusive. the blocks overlap: a's medians run from 61.7 to 62.5, b's from 61.7 to 62.6 itl ms

What this shows: the verdict of one paired comparison of the two engines on this model, on this card, at this rate.
What it does not show: any other GPU, any other model, a higher request rate, or a different mix. The recorded numbers are not yours; a rerun on your own card is the only check.
The real-fp8 folder holds the suites of both engines on RedHatAI/Qwen2.5-7B-Instruct-FP8-dynamic and the memory in use after each server answered; it holds no timing comparison.
