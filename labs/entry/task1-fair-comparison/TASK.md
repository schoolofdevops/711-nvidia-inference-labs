# Task 1: was the comparison fair? (about 25 minutes)

**Why this matters at work.** A teammate posts "engine X is twice as slow to first token" and the team is about to
choose a serving stack on it. You are the person who has to say whether that number can be trusted. The skill is not
running the benchmark; it is reading how two runs were set up and spotting what makes a gap real or an artefact.

**What you have.** Two run cards for the same comparison of vLLM 0.35.0 and TensorRT-LLM 1.4.0rc5, both serving
`Qwen/Qwen2.5-0.5B-Instruct`. Run A and run B are two ways of reporting it.

| File | What it is |
|---|---|
| `run-a.json`, `run-b.json` | Run cards: setup, every block each engine ran, what the run reports. **Measured** (the course's own runs on one NVIDIA L4, 2026-12-24), trimmed to the fields below |
| `compare.py` | A small script that prints a run card as a table and the engine-to-engine ratio of what it reports |

A *block* is one load-client run against a running server (here 239 measured requests after 8 warm-up requests).
"Time to first token" is the median over the block, in milliseconds.

## Steps

You work in `labs/entry/task1-fair-comparison`. Every command runs on a laptop with `bash`, `jq` and `uv`.

1. **Compare the setups.** This prints the difference between the two run cards once the results and the reporting
   choice are removed. No output means the model, workload, client flags and engine settings are identical.

   ```bash
   diff <(jq -S 'del(.run,.reported_blocks,.blocks_discarded_before_reporting,.engines[].blocks)' run-a.json) \
        <(jq -S 'del(.run,.reported_blocks,.blocks_discarded_before_reporting,.engines[].blocks)' run-b.json)
   echo "diff exit: $?"
   ```

   Expected output (a snapshot of one real run):

   ```text
   diff exit: 0
   ```

   Reading guide: exit 0 and nothing above it means the two runs measured the same thing. So if the answers differ,
   the difference is in what each run kept, not in what it measured.

2. **Print each run as a table.**

   ```bash
   uv run --no-project python compare.py run-a.json
   uv run --no-project python compare.py run-b.json
   ```

   Expected output (point-in-time; your numbers will match because the cards are fixed files):

   ```text
   run A: reports block 1 of each engine; blocks discarded: none
   engine         block  ttft_p50_ms  itl_p50_ms  errors  note
   vllm               1        24.51        5.13       0  
   tensorrt-llm       1        52.52        5.51       0  
   ttft ratio tensorrt-llm / vllm (last reported block of each): 2.14
   run B: reports block 2 of each engine; blocks discarded: [1]
   engine         block  ttft_p50_ms  itl_p50_ms  errors  note
   vllm               1        24.51        5.13       0  discarded
   vllm               2           24        5.17       0  
   tensorrt-llm       1        52.52        5.51       0  discarded
   tensorrt-llm       2        18.46        5.04       0  
   ttft ratio tensorrt-llm / vllm (last reported block of each): 0.77
   ```

   Reading guide: run A says TensorRT-LLM is 2.14 times slower to first token. Run B, from the same server starts,
   says 0.77. Time per output token (`itl`) is close in both. Follow one number: TensorRT-LLM's time to first token
   appears in run A and again in run B, and then something else follows it.

3. **Decide.** Which run would you put in a decision record, and why? The setups are identical (step 1), so
   your reason is about what each run did with the blocks it had.

## Write your answer

Create `labs/entry/answers/fair-comparison.md` with these three fields, one per line (the text after a field may
continue on the next lines):

```text
verdict: run A or run B (the fair one)
reason: one or two sentences: what makes the other run unfair
evidence: the numbers from the tables that show it
```

The check accepts any wording that names the right run, gives the reason in your own words and quotes the right
numbers. Run it from the `labs/entry` folder:

```bash
checks/fair-comparison.sh
```

A pass prints `PASS entry-fair-comparison`. A fail prints one line saying which field to fix.

*Provenance.* Every number in the run cards is from the course's own measured blocks (vLLM and TensorRT-LLM on one
NVIDIA L4, small model, mix-a-small workload, seed 42, 2026-12-24). The run A / run B framing is the course's: both
cards are built from the same four measured blocks.
