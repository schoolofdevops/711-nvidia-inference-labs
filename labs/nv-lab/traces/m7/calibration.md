# Calibration: traces/m7 (real workers on Kubernetes)

**Origin:** instructor-trace. **Path:** multi-gpu. **Workers:** real. Captured 2026-12-27, batch shared.

## cold-start.json (stage t-m7-cold-start)

- One node, k3s v1.37.4+k3s1, NVIDIA L4; dynamo-platform 1.8.0; GPU Operator v26.7.3, driver and toolkit off.
- Graph: `dynamo/k8s/real-worker.yaml` (one frontend, one vLLM worker, Qwen/Qwen2.5-0.5B-Instruct), image nvcr.io/nvidia/ai-dynamo/vllm-runtime@sha256:1f14c8c30c9d67b1d34ffd9df2b56749280c3387614360c5a83105b56788f315, removed from the cluster's image store first.
- pull_s: the worker pod's Pulling to Pulled events. load_s: the container's start to the model listed. warmup_s: the first request after that.
- The frontend pod uses the same image, so the two pods share one pull; the image came from nvcr.io over the cloud provider's network.
- What it does not show: a pull from a registry mirror or a pre-pulled node, a larger model, or a node that also starts other pods.
- pins_sha: 0ae4182f62d373a11d6392033d449a556e8061897beb0c62edadaa8753edd2ea.

## Client logs across a real worker loss (stage t-m7-real-loss)

- Graph: `dynamo/k8s/real-worker.yaml` with the worker at 2 replicas (one GPU each) and `DYN_MIGRATION_LIMIT` 0, then 3, on the frontend.
- Client `bash dynamo/k8s/stream.sh <off|on>` (1500 tokens, streamed); trigger `bash dynamo/k8s/lose-worker.sh <off|on>` after the first chunk.
- Model Qwen/Qwen2.5-0.5B-Instruct, small track. Each log ends with a SUMMARY line; the deleted pod and how it was found are in the batch output.
- What it does not show: a node lost (only a pod), a larger model, or more than one request in flight.
