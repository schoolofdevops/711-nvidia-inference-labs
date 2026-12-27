---
product: dynamo
decision: pending
measurements:
  - results/m6/routing.json
---

# Decision record: Dynamo

Status: pending. Module 9 finishes this record. Until then it holds one dated paragraph for each module that measured something.

## Module 6: Dynamo on one machine

Date: write today's date here.

What I ran: write one sentence naming the frontend, the worker engines (vLLM, then TensorRT-LLM), the model and the GPU.

What the first request showed: write where the request waited, using the hop lines and the times in `results/m6/trace.md`.

What the routing run showed: write your prediction, what the router did, and what the round-robin control did on the same prefix.

What this does not tell me: name two things that mock workers cannot show about KV-aware routing on real workers.
