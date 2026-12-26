# Remedial unit: reading a two-engine comparison (10 to 15 minutes)

Use this when `checks/fair-comparison.sh` did not pass. It teaches the one habit the task tests, on the same
`run-a.json` and `run-b.json`. Then you retry the check.

**Why it matters at work.** A comparison is a claim you will be asked to defend in a review: "why is this number
right?" Most wrong comparisons come from the setup around the number, not from the engines.

## The analogy

Two runners race, and you time the first one coming off the couch and the second one after a warm-up lap. The
time difference says nothing about who is faster. A fair comparison gives both the same course, the same rules and
the same preparation, and then keeps only the laps that count.

## Three questions to ask of any comparison

1. **Same work?** Same model, same prompts (here one workload file, same seed), same load-client flags, same
   token limits. Different settings make a different race. In your task, step 1 showed no difference here.
2. **Same state?** An inference server is slow for its first stretch of traffic: kernels get compiled or
   loaded, caches fill, memory pools settle. The *first block of load after a server starts* often measures
   that start, not the engine. The usual practice is to run one block, throw it away, and report a later one.
   Your run cards put this in the field `blocks_discarded_before_reporting`.
3. **Stable?** Run at least two reported blocks of the same engine. If two blocks of one engine differ by
   more than the gap you are about to announce, the gap is noise. A repeat block is cheap; a wrong decision is not.

(Order also matters: if one engine always runs first on a warm machine, alternate the order. Your cards do not
test this, but ask it in your own reviews.)

## Exercise (5 minutes)

From `labs/entry/task1-fair-comparison`, list the time to first token of each block per engine in run B:

```bash
jq -c '.engines[]|{name,ttft_ms:[.blocks[].ttft_ms_median]}' run-b.json
```

Expected output (a snapshot of one real run):

```text
{"name":"vllm","ttft_ms":[24.51,24]}
{"name":"tensorrt-llm","ttft_ms":[52.52,18.46]}
```

Reading guide: each list is [block 1, block 2]. vLLM barely moves between its two blocks (24.51 to 24). TensorRT-LLM
moves by a factor of almost three. Ask which number in run A is that block 1, and what run A concluded from it.

Now go back to the task, write `answers/fair-comparison.md` and run `checks/fair-comparison.sh` again.

*Material.* The numbers are measured: the course's own runs on one NVIDIA L4 (2026-12-24). The full teaching of
benchmarking methodology stays outside this course.
