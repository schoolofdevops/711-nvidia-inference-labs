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

Date: write today's date here.

What I compared: write one sentence naming the model, the workload mix, the GPU and the engine versions you ran.

What the behaviour suite showed: write which cases differed between the two engines and what a client would notice.

What the paired comparison showed: copy the verdict and the reason from `results/m5/comparison.json`, and say in your own words what "inconclusive" or the gap means for a team that already runs vLLM.

What I would not conclude from it: name two things this run does not cover (another GPU, another model, another mix).
