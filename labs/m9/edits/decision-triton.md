---
product: triton
decision: adopt-in-part
measurements:
  - results/m3/configs.csv
  - results/m3/choice.json
  - results/m4/agreement.json
  - results/m9/drill-new.json
---

# Triton Inference Server: decision record

## 2026-12-25, module 3: batching and instance groups against the plain reference service

Compared with: the plain reference service in results/m3/configs.csv (the row named reference), measured the same way, on the same machine, at the same load, under the same CPU limit.
Configuration chosen: the one named in results/m3/choice.json, and the reason is the cost and the p99 budget in data/triton/cost-model.json. If choice.json says none, no configuration kept the budget and the next step is a smaller model or a larger budget, not a bigger instance count.
What this does not show: a result made on a CPU on one machine says how the configurations compare with each other here; it is not a claim about any other machine or about a GPU.
Still open for the later modules: the compiled engine and the pipeline (module 4), the upgrade drill and the final decision (module 9).

## Module 9: decision

Decision: adopt-in-part. Use Triton for the tree classifier and the embedder, where the measured gain is real. Keep the plain reference service as the fallback.
Evidence: results/m3/configs.csv, results/m4/agreement.json, and the upgrade drill in decision/upgrade-drill.md.
Upgrade cost: in the drill, on one pair of releases, the engine built by the older release would not load on the newer one and had to be rebuilt; plan for a rebuild at each upgrade until a drill shows otherwise.
What would change this: a release pair that keeps loading old engines, or a classifier-only workload where the reference service is cheap enough.
