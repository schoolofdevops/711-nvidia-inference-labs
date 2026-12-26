verdict: decode
ttft_ms: 405
decode_ms: 7324
more_prefill_workers_help: no
evidence: request 10 (2137 input tokens, 168 output tokens) spends 362.4 ms from arrival to decode admission (prompt processing on the prefill worker plus the hand-off), 42.6 ms to its first token, and 7324.4 ms (94.8 %) between the first and the last token. The median over all 1151 requests is 178.5 ms to the first token and 6177 ms of decode.

## Answer key notes

- Time to first token is about 5 percent of this request. The wait the user feels at the end is the token loop.
- More prefill workers shorten the first phase only (the 362 ms, and the queue in front of it under load). They do not
  change the 168 sequential decode steps at about 44 ms each.
- This trace is simulated by the course's planner replay (not measured), so use it for the reading skill, not for
  a performance claim.
