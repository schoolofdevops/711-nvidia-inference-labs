The scripted pipeline (search_pipeline_scripted) is one Python model that calls embedder_trt, index_lookup and reranker
with BLS (business logic scripting) from inside its execute function.

What a script can do that the ensemble cannot: the control flow is code, so it can branch, loop or skip a step. For
example it can skip the reranker when the lookup finds no candidate, or retry a call.

What it costs: a Python model sits in every request's path and holds the GIL, and the ensemble is a fixed graph that
Triton schedules without any Python in between. When the graph never changes, the ensemble is the simpler and faster choice.
