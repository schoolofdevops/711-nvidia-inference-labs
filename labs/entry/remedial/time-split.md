# Remedial unit: reading prefill and decode in a trace (10 to 15 minutes)

Use this when `checks/time-split.sh` did not pass. It uses the same `trace.jsonl` and `split.py`.

**Why it matters at work.** Splitting prefill and decode only pays when you know which phase your traffic spends
its time in. Adding workers to the wrong pool costs GPUs and changes nothing the user feels.

## The analogy

A kitchen has a prep station and a grill. Prep reads the whole order and chops everything once; the grill then
cooks one item after another. A long order makes prep slower. A long meal, many courses in sequence, keeps the grill busy.
More prep cooks do not speed up the courses.

## The two phases

- **Prefill** reads the whole prompt in one pass. Its time grows with the prompt length and it ends with the
  KV cache of the prompt. In a split deployment that cache is then **handed off** to a decode worker.
- **Decode** produces one token per step. A 168-token answer is 168 steps, one after the other. Its time is
  *number of output tokens x time per token* (the `itl_ms` field), and it does not shrink when you add prefill capacity.
- **Time to first token** covers the wait for prefill, the hand-off and the first decode step. Everything after it,
  first token to last token, is decode.
- Your trace gives four times per request: arrival, decode admission (prefill and hand-off done), first token,
  last token. Subtract neighbours to get the phases; `split.py` does that.

## Exercise (5 minutes)

From `labs/entry/task3-prefill-decode`, split a request with a short prompt (id 1) and one with a long prompt (id 3):

```bash
uv run --no-project python split.py trace.jsonl 1
uv run --no-project python split.py trace.jsonl 3
```

Expected output (point-in-time; simulated trace):

```text
request 1: 126 input tokens, 73 output tokens, prefill worker 1, decode worker 1
  prefill_and_handoff       49.2 ms    1.6 %
  first_step                40.0 ms    1.3 %
  decode                  2933.6 ms   97.0 %
  total                   3022.8 ms
  time to first token 89.2 ms
request 3: 2162 input tokens, 151 output tokens, prefill worker 0, decode worker 0
  prefill_and_handoff      323.4 ms    4.7 %
  first_step                43.0 ms    0.6 %
  decode                  6443.0 ms   94.6 %
  total                   6809.4 ms
  time to first token 366.4 ms
```

Reading guide: the prompt got 17 times longer and the first phase grew from 49 to 323 ms, which is the part a
prefill worker affects. The decode share barely moved (97.0 % to 94.6 %) because it follows the output length, not the prompt.
Write one sentence that says what adding prefill workers would change for each request.

Now return to the task, write `answers/time-split.md` and run `checks/time-split.sh` again.

*Material.* The trace is simulated by the course's planner replay, not measured. The full teaching of
disaggregated serving stays outside this course (the course's own Module 6 starts from this reading skill).
