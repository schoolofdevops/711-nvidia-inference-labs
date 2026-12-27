# tpot_ms against itl_ms on one response

tpot_ms is the client span from the first to the last chunk divided by the tokens after the first; itl_ms is the frontend's own inter-token histogram.
They agree when every chunk holds one token and part ways when a chunk holds several or when the frontend times tokens as the worker emits them.
Write here what your run showed: the two numbers, the tokens per chunk, and which one the planner scales on.
