# Timing worksheet

What each number in a paired comparison means, so a second engineer reads it the way you did. Every number comes from
`results/m5/comparison.json`; write nothing here that the file does not hold.

| Word in the file | What it is | Where it comes from |
|---|---|---|
| `start_s` | seconds from running the start file until the server answers `/health` and lists `assistant` | the start file's own wait; it is zero for a block that kept the server of the block before |
| `warmup_*_median` | the median of a run nobody times: it follows every start, uses the same requests, and is thrown away | `bench/llm-load.sh`, discarded by `bench/paired.sh` |
| `ttft_ms_median` | time to first token: the request leaves, the first chunk with text arrives | AIPerf's `time_to_first_token`, median of the block |
| `itl_ms_median` | inter-token latency: how long between one token and the next once the answer has started | AIPerf's `inter_token_latency`, median of the block |
| `samples` | requests that finished without an error and have the measure | the block's per-request records |
| `mean_output_tokens` | the average answer length in the block | the server's own token count |
| `valid` | the block meets the rule written before the run | `reasons` says which part it missed |

Record the three things you decided before the run: the measure, the smallest difference that matters (`--min-diff`, in
percent), and the number of samples a block needs (`--min-samples`). A rule written after the numbers are in is a story, not a test.
