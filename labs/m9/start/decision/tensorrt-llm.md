---
product: tensorrt-llm
decision: pending
measurements:
  - results/m5/suite-trtllm.json
  - results/m5/suite-vllm.json
  - results/m5/comparison.json
---

# Decision record: TensorRT-LLM

Status: pending. Module 9 finishes this record. Until then it holds one dated paragraph for each module that measured something.

## Module 5: TensorRT-LLM beside vLLM

Date: supplied (module 5 was not done on this machine; the results come from the course's recorded run).

What was compared: the small model on one L4, TensorRT-LLM beside vLLM, the behaviour suite and the paired comparison.

Verdict: inconclusive. Reason: block 1 (vllm) mean output length 94.6 tokens differs from the other engine's 89.2 by 6.1 percent, more than 5 percent; block 2 (trtllm) mean output length 84.1 tokens differs from the other engine's 98.0 by 14.3 percent, more than 5 percent; block 4 (vllm) mean output length 101.5 tokens differs from the other engine's 89.2 by 13.9 percent, more than 5 percent
