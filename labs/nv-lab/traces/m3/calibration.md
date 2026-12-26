# Calibration: traces/m3

**Origin:** instructor trace. **Path:** one GPU. Captured once, on 2026-12-26, in the prove-a batch (stage t-m3-gpu).

## What was run

The same Triton configuration for the parcel-delay classifier (dynamic batching, maximum queue delay 5000 microseconds, one instance)
on a CPU instance and on a GPU instance, at four loads, each measured with Performance Analyzer by `scripts/measure-config.sh`:
closed loop at concurrency 1, 8, 32 and 128, batch size 1 per request, 4000 ms measurement interval, at most 6 trials.
The GPU instance is the CPU configuration with `{ count: 1 kind: KIND_GPU gpus: [ 0 ] }`; the server log of each GPU run says
`Creating instance ... on GPU 0` (in raw/). Rows are rebuilt from the saved raw files by `data/triton/config_row.py` with path one-gpu.

## The machine and the images

- Google Cloud `g2-standard-16`, one NVIDIA L4, driver 580.196.07, 16 vCPU.
- Triton server: `nvcr.io/nvidia/tritonserver@sha256:2de2cd8f09be251d1f26933b64f404e67dab1b479368a5dbfd8cd7e77654164e`
- Performance Analyzer: `nvcr.io/nvidia/tritonserver@sha256:9f1fe0d780044f439af436fb1ed3c58b6d5590ef7bf7ba92b27c4ed1d5e65921`
- The server container is limited to 4 CPUs on both kinds of instance; Performance Analyzer shares the host with it.
- Prices (`data/triton/cost-model.json`): CPU host 0.60 USD an hour, GPU host 1.15 USD an hour.
  CPU: assumed for this exercise: a round number for a small CPU-only server, not a quote. Replace it with the price of the host you would really run on and measure again.
  GPU: the indicative on-demand price of the course's batch machine (one L4), as read from Google's pricing page on 2026-12-24 (planning/SPINE-CONTRACT.md, section 10); the region of that row is not named there.
- Budget: p99 at or under 25 ms and no failed request; the lab's own load is concurrency 32.

## The table

```text
config_id  served_by  instance_kind  instance_count  max_batch_size  max_queue_delay_us  load             throughput_infer_per_s  achieved_batch  p50_ms  p95_ms   p99_ms   sample_size  errors  host_price_per_hour  cost_per_million_ok  verdict
cpu-c1     triton     cpu            1               8192            5000                concurrency 1    188.00                  1.00            5.305   5.374    5.470    2709         0       0.60                 0.8865               accepted
gpu-c1     triton     gpu            1               8192            5000                concurrency 1    186.26                  1.00            5.357   5.416    5.457    2685         0       1.15                 1.7150               accepted
cpu-c8     triton     cpu            1               8192            5000                concurrency 8    881.41                  8.00            5.478   45.176   45.349   12710        0       0.60                                      rejected
gpu-c8     triton     gpu            1               8192            5000                concurrency 8    1467.90                 8.00            5.442   5.490    5.517    21184        0       1.15                 0.2176               accepted
cpu-c32    triton     cpu            1               8192            5000                concurrency 32   1303.21                 28.30           6.143   83.393   91.200   18960        0       0.60                                      rejected
gpu-c32    triton     gpu            1               8192            5000                concurrency 32   5736.78                 32.00           5.560   5.702    5.828    83264        0       1.15                 0.0557               accepted
cpu-c128   triton     cpu            1               8192            5000                concurrency 128  1933.51                 56.54           86.046  108.122  183.264  28212        0       0.60                                      rejected
gpu-c128   triton     gpu            1               8192            5000                concurrency 128  21571.60                127.77          5.888   6.806    7.668    320068       0       1.15                 0.0148               accepted
```

## What it shows, and what it does not

It shows, for this model on this card and this host, which instance kind meets the budget at each load and what an accepted row costs per
million inferences. It does not show any other GPU, another model, another price, or a load shape that is not closed loop.
The milliseconds belong to one machine; compare rows of this table with each other, never with your own numbers.
