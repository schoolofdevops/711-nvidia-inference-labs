# Calibration: traces/m6 (two real workers, KV-aware routing on and off)

**Origin:** instructor-trace. **Path:** multi-gpu. **Workers:** real. Captured 2026-12-27, batch shared, stage t-m6-routing.

- Machine: 4 x NVIDIA L4, driver 580.196.07. One GPU per worker (GPU 0 and GPU 1).
- Model: Qwen/Qwen2.5-0.5B-Instruct (small track), served as `assistant`, vLLM worker image nvcr.io/nvidia/ai-dynamo/vllm-runtime@sha256:1f14c8c30c9d67b1d34ffd9df2b56749280c3387614360c5a83105b56788f315.
- Frontend: nvcr.io/nvidia/ai-dynamo/dynamo-frontend@sha256:5076ba9adca051e464ad28778695be124a89fad318d467c9a5aedf67b13385eb, file discovery, `--router-mode kv --no-router-kv-events` (approximate KV-aware
  routing: the workers publish no KV events), then `--router-mode round-robin`.
- Requests: the same long prefix (40 requests, one after another, streamed), `bash dynamo/local/route.sh --observe --stream --n 40`.
- pins_sha: 0ae4182f62d373a11d6392033d449a556e8061897beb0c62edadaa8753edd2ea.

What it shows: which of two real workers served a repeated prefix in each mode, and each request's time to first token.
What it does not show: concurrency (requests were sequential), a larger model, exact KV-event routing, or a production request mix.
