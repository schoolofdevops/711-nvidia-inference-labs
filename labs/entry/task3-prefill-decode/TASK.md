# Task 3: where did the time go? (about 25 minutes)

**Why this matters at work.** After a team splits prefill and decode across workers, the complaint is still "answers
are slow". Someone proposes adding prefill workers. You have the per-request record and have to say which phase holds
the time before any hardware is requested. A trace you cannot read leads to buying capacity for the wrong phase.

**What you have.**

| File | What it is |
|---|---|
| `trace.jsonl` | One line per request, 1151 requests: arrival, prefill and decode worker, the time each phase was admitted, first and last token times, all in milliseconds from the start of the run. **Simulated**: output of the Dynamo planner replay (`aisimulate predict`, a disaggregated pool of 2 prefill and 2 decode workers, a 14B model on a simulated L40S), not a measurement of a real run |
| `split.py` | Splits one request into three phases and prints the share of each |

Fields you need: `arrival_ms`, `decode_admit_ms` (the moment the request reached a decode worker, after prefill and the
hand-off), `first_token_ms`, `last_token_ms`.

## Steps

You work in `labs/entry/task3-prefill-decode`. The request you look at is `id` 10, a 2137-token prompt.

1. **Split the request into phases.**

   ```bash
   uv run --no-project python split.py trace.jsonl 10
   ```

   Expected output:

   ```text
   request 10: 2137 input tokens, 168 output tokens, prefill worker 1, decode worker 1
     prefill_and_handoff      362.4 ms    4.7 %
     first_step                42.6 ms    0.6 %
     decode                  7324.4 ms   94.8 %
     total                   7729.4 ms
     time to first token 405.0 ms
   ```

   Reading guide: "time to first token" is the sum of the first two phases. The third phase is every token after the
   first. Compare the two parts, not just the totals.

2. **Check that this request is not a fluke.** Median time to first token over all requests, then median time from first token to last token:

   ```bash
   jq -s 'map(.first_token_ms-.arrival_ms)|sort|.[length/2|floor]' trace.jsonl
   jq -s 'map(.last_token_ms-.first_token_ms)|sort|.[length/2|floor]' trace.jsonl
   ```

   Expected output (point-in-time):

   ```text
   178.5
   6177.100000000093
   ```

   Reading guide: the same shape holds across the trace: a first-token wait of a fraction of a second, followed by
   seconds of token generation.

3. **Decide.** Which phase holds the time, and would adding prefill workers change it? Think about which of
   the three phases a prefill worker is involved in.

## Write your answer

Create `labs/entry/answers/time-split.md`:

```text
verdict: the phase that holds most of the time of request 10
ttft_ms: time from arrival to first token of request 10, in milliseconds
decode_ms: time from first token to last token of request 10, in milliseconds
more_prefill_workers_help: yes or no
evidence: the numbers that show it
```

Run the check from the `labs/entry` folder:

```bash
checks/time-split.sh
```

Numbers may be written as `405`, `405.0 ms` or `0.405 s`; for the decode time `7.3 s` is accepted too.
