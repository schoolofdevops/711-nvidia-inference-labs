---
product: dynamo
decision: stay
measurements:
  - results/m6/routing.json
  - results/m7/client-migration-on.log
  - results/m8/goodput.json
---

# Decision record: Dynamo

Status: finished in module 9. It holds one dated paragraph for each module that measured something, then the decision.

## Module 6: Dynamo on one machine

Date: write today's date here.

What I ran: write one sentence naming the frontend, the worker engines (vLLM, then TensorRT-LLM), the model and the GPU.

What the first request showed: write where the request waited, using the hop lines and the times in `results/m6/trace.md`.

What the routing run showed: write your prediction, what the router did, and what the round-robin control did on the same prefix.

What this does not tell me: name two things that mock workers cannot show about KV-aware routing on real workers.

## Module 9: decision

Decision: stay for now. Rejection criterion: do not adopt until one worker loss on your own cluster is survived with migration on and the planner holds the latency target for less than the GPU-hours you run today.
Evidence: results/m6/routing.json, results/m7/client-migration-on.log, results/m8/goodput.json (recorded runs, origin instructor-trace).
Operating cost: the operator, its CRDs and the planner are more parts to upgrade and to watch.
