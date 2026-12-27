---
product: tensorrt-llm
decision: stay
measurements:
  - results/m5/suite-trtllm.json
  - results/m5/suite-vllm.json
  - results/m5/comparison.json
  - results/m5/unmatched-settings.json
---

# Decision record: TensorRT-LLM

Status: finished in module 9. It holds one dated paragraph for each module that measured something, then the decision.

## Module 5: TensorRT-LLM beside vLLM

Date: write today's date here.

What I compared: write one sentence naming the model, the workload mix, the GPU and the engine versions you ran.

What the behaviour suite showed: write which cases differed between the two engines and what a client would notice.

What the paired comparison showed: copy the verdict and the reason from `results/m5/comparison.json`, and say in your own words what "inconclusive" or the gap means for a team that already runs vLLM.

What I would not conclude from it: name two things this run does not cover (another GPU, another model, another mix).

## Module 9: decision

Decision: stay on vLLM for now. Verdict: copy the verdict from results/m5/comparison.json here, in words. An inconclusive verdict is not a reason to move.
Cost of staying: nothing to rebuild per release. Cost of moving: an engine build for each model, GPU and release.
What would change this: a verdict of faster that holds on your own GPU and your own request mix, at a margin you set before the run.
