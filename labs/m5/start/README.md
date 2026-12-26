# Module 5: start

Module 5 begins with the prepared vLLM baseline in `llm/vllm/` and the TensorRT-LLM stop file in `llm/trtllm/`, but no
TensorRT-LLM start file. `scripts/restore.sh m5` removes the start file you write in this module
(`llm/trtllm/start.sh`) and the two optional engine folders (`llm/trtllm-noreuse`, `llm/trtllm-ngram`). Your `results/`
and `decision/` are never deleted.
