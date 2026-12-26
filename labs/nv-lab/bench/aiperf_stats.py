#!/usr/bin/env python3
"""Read AIPerf's per-request export (profile_export.jsonl) into one small record a request.

  python3 bench/aiperf_stats.py <profile_export.jsonl> --out requests.out.jsonl

Warm-up records (metadata.benchmark_phase containing "warm") are left out of the output and only counted. Each kept record is
  {"i": n, "ttft_ms": ..., "itl_ms": ..., "latency_ms": ..., "output_tokens": ..., "error": null or text}
where i follows the order the requests were sent, ttft_ms is AIPerf's time_to_first_token, itl_ms its inter_token_latency (which
the probe batch found within a few percent of a client's own time per output token), and output_tokens the server's
usage_completion_tokens, or AIPerf's own count when the server sent none. A value AIPerf did not compute is null.
Prints one JSON summary line. Standard library only.
"""
import argparse
import json
import statistics
import sys

TO_MS = {"ns": 1e-6, "us": 1e-3, "ms": 1.0, "s": 1e3, "sec": 1e3}


def metric_ms(metrics, name):
    m = (metrics or {}).get(name)
    if isinstance(m, dict):
        v, u = m.get("value"), m.get("unit")
    else:
        v, u = m, None
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return None
    return v * TO_MS[u] if u in TO_MS else v


def metric_count(metrics, name):
    v = metric_ms(metrics, name)
    return None if v is None else int(round(v))


def normalise(path):
    recs = [json.loads(line) for line in open(path) if line.strip()]
    warm = [r for r in recs if "warm" in str((r.get("metadata") or {}).get("benchmark_phase")).lower()]
    kept = [r for r in recs if r not in warm]
    kept.sort(key=lambda r: (r.get("metadata") or {}).get("request_start_ns", 0))
    out = []
    for i, r in enumerate(kept):
        m = r.get("metrics") or {}
        err = r.get("error")
        toks = metric_count(m, "usage_completion_tokens")
        if toks is None:
            toks = metric_count(m, "output_token_count")
        out.append({"i": i, "ttft_ms": metric_ms(m, "time_to_first_token"), "itl_ms": metric_ms(m, "inter_token_latency"),
                    "latency_ms": metric_ms(m, "request_latency"), "output_tokens": toks,
                    "error": (json.dumps(err) if err and not isinstance(err, str) else err) or None})
    return out, len(warm)


def med(vals):
    vals = [v for v in vals if v is not None]
    return statistics.median(vals) if vals else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("export")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    out, n_warm = normalise(a.export)
    with open(a.out, "w") as f:
        for r in out:
            f.write(json.dumps(r) + "\n")
    ok = [r for r in out if not r["error"]]
    toks = [r["output_tokens"] for r in ok if r["output_tokens"] is not None]
    print(json.dumps({"warmup_records": n_warm, "measured_records": len(out), "ok": len(ok), "errors": len(out) - len(ok),
                      "ttft_ms_median": med(r["ttft_ms"] for r in ok), "itl_ms_median": med(r["itl_ms"] for r in ok),
                      "mean_output_tokens": (sum(toks) / len(toks)) if toks else None}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
