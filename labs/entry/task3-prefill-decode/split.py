"""Split one request of trace.jsonl into its phases.

    uv run --no-project python split.py trace.jsonl 10

Phases, all in milliseconds:
  prefill_and_handoff = arrival -> decode_admit   (prompt processed on the prefill worker, KV handed over)
  first_step          = decode_admit -> first_token
  decode              = first_token -> last_token (all the remaining output tokens)
"""
import json
import sys

path, want = sys.argv[1], int(sys.argv[2])
for line in open(path):
    r = json.loads(line)
    if r["id"] != want:
        continue
    a = r["arrival_ms"]
    phases = [
        ("prefill_and_handoff", r["decode_admit_ms"] - a),
        ("first_step", r["first_token_ms"] - r["decode_admit_ms"]),
        ("decode", r["last_token_ms"] - r["first_token_ms"]),
    ]
    total = r["last_token_ms"] - a
    print(f'request {want}: {r["input_tokens"]} input tokens, {r["output_tokens"]} output tokens, '
          f'prefill worker {r["prefill_worker"]}, decode worker {r["decode_worker"]}')
    for name, ms in phases:
        print(f"  {name:<20}{ms:>10.1f} ms  {100 * ms / total:5.1f} %")
    print(f"  {'total':<20}{total:>10.1f} ms")
    print(f"  time to first token {r['first_token_ms'] - a:.1f} ms")
    break
else:
    sys.exit(f"no request with id {want}")
