#!/usr/bin/env python3
"""The verdict of a paired comparison, and the file that records it. Standard library only.

  paired_verdict.py build     --manifest blocks.jsonl --meta meta.json --out results/m5/comparison.json
  paired_verdict.py recompute results/m5/comparison.json [--measure M] [--min-diff P] [--min-samples N]

`build` reads what bench/paired.sh left for each block (one folder of per-request records, one for the warm-up) and writes the
comparison file and, beside it, the per-request file the verdict is computed from. `recompute` reads those two files again and
works the verdict out from the requests alone, so a second engineer needs no GPU.

The rule is fixed before the run (spine contract, section 6, with one measure):
  1. A block is valid when it has at least min_samples successful requests that carry the measure, an error rate of 1 percent or
     less, and a mean output length within 5 percent of the other engine's (the mean over all that engine's blocks).
  2. If any block is not valid, the verdict is `inconclusive` and the reason names the block and the rule it missed.
  3. Each block is summarised by the median of the measure over its requests. Latency: lower is better.
  4. `faster`: every b block is better than every a block and the means of the blocks differ by min_diff percent (of a's mean) or
     more. `slower`: the mirror case. Otherwise `inconclusive`.
"""
import argparse
import json
import os
import statistics
import sys

MEASURES = ("itl_ms", "ttft_ms")
EPS = 1e-9
ERROR_LIMIT_PERCENT = 1.0
LENGTH_LIMIT_PERCENT = 5.0


def fmt(x):
    return ("%.1f" % x)


def load_jsonl(path):
    return [json.loads(line) for line in open(path) if line.strip()]


def tidy(x):
    """Whole numbers print without a trailing .0 (a median of 20.0 is written 20)."""
    return int(x) if isinstance(x, float) and x == int(x) else x


def median(vals):
    vals = [v for v in vals if v is not None]
    return tidy(statistics.median(vals)) if vals else None


def summarise(meta, reqs, measure):
    """One block: the meta the runner recorded plus numbers computed from its per-request records."""
    ok = [r for r in reqs if not r.get("error")]
    with_measure = [r for r in ok if r.get(measure) is not None]
    toks = [r["output_tokens"] for r in ok if r.get("output_tokens") is not None]
    b = dict(meta)
    b.update({"requests": len(reqs), "errors": len(reqs) - len(ok), "samples": len(with_measure),
              "mean_output_tokens": (sum(toks) / len(toks)) if toks else None,
              "median": median(r[measure] for r in with_measure),
              "ttft_ms_median": median(r.get("ttft_ms") for r in ok), "itl_ms_median": median(r.get("itl_ms") for r in ok),
              "_tok_sum": sum(toks), "_tok_n": len(toks)})
    return b


def judge(blocks, a, b, measure, min_diff, min_samples):
    """Sets valid and reasons on each block; returns (verdict, reason)."""
    pooled = {}
    for eng in {x["engine"] for x in blocks}:
        s = sum(x["_tok_sum"] for x in blocks if x["engine"] == eng)
        n = sum(x["_tok_n"] for x in blocks if x["engine"] == eng)
        pooled[eng] = (s / n) if n else None
    problems = []
    for x in blocks:
        why = []
        if x["samples"] < min_samples:
            why.append("has %d samples, fewer than %d" % (x["samples"], min_samples))
        rate = (100.0 * x["errors"] / x["requests"]) if x["requests"] else 100.0
        if rate > ERROR_LIMIT_PERCENT:
            why.append("error rate %s percent, above %g percent" % (fmt(rate), ERROR_LIMIT_PERCENT))
        other = pooled.get(b if x["engine"] == a else a)
        mine = x["mean_output_tokens"]
        if mine is None or not other:
            why.append("has no output length to compare")
        elif abs(mine - other) / other * 100.0 > LENGTH_LIMIT_PERCENT:
            why.append("mean output length %s tokens differs from the other engine's %s by %s percent, more than %g percent"
                       % (fmt(mine), fmt(other), fmt(abs(mine - other) / other * 100.0), LENGTH_LIMIT_PERCENT))
        x["valid"], x["reasons"] = (not why), why
        if why:
            problems.append("block %d (%s) %s" % (x["block"], x["engine"], "; ".join(why)))
    if problems:
        return "inconclusive", "; ".join(problems)
    am = [x["median"] for x in blocks if x["role"] == "a"]
    bm = [x["median"] for x in blocks if x["role"] == "b"]
    ma, mb = sum(am) / len(am), sum(bm) / len(bm)
    gap = (ma - mb) / ma * 100.0          # positive: b is lower, which is better for a latency
    if max(bm) < min(am) and gap >= min_diff - EPS:
        return "faster", ("every b block is faster than every a block and the means differ by %s percent, at least the smallest difference "
                          "that matters, %g percent" % (fmt(gap), min_diff))
    if min(bm) > max(am) and -gap >= min_diff - EPS:
        return "slower", ("every b block is slower than every a block and the means differ by %s percent, at least the smallest difference "
                          "that matters, %g percent" % (fmt(-gap), min_diff))
    if not (max(bm) < min(am) or min(bm) > max(am)):
        return "inconclusive", ("the blocks overlap: a's medians run from %s to %s, b's from %s to %s %s"
                                % (fmt(min(am)), fmt(max(am)), fmt(min(bm)), fmt(max(bm)), measure.replace("_ms", " ms")))
    return "inconclusive", ("the means differ by %s percent, less than the smallest difference that matters, %g percent"
                            % (fmt(abs(gap)), min_diff))


def public(block):
    return {k: v for k, v in block.items() if not k.startswith("_")}


def build(a):
    meta = json.load(open(a.meta))
    manifest = load_jsonl(a.manifest)
    measure = meta["measure"]
    req_name = os.path.basename(a.out)[:-5] + ".requests.jsonl"
    req_path = os.path.join(os.path.dirname(os.path.abspath(a.out)), req_name)
    blocks, lines = [], []
    for m in manifest:
        reqs = load_jsonl(os.path.join(m["dir"], "requests.out.jsonl"))
        warm = load_jsonl(os.path.join(m["warmup_dir"], "requests.out.jsonl")) if m.get("warmup_dir") else None
        wok = [r for r in (warm or []) if not r.get("error")]
        bm = {"block": m["block"], "engine": m["engine"], "role": m["role"], "restarted": m["restarted"], "start_s": m["start_s"],
              "seed": m["seed"], "warmup_ttft_ms_median": median(r.get("ttft_ms") for r in wok) if warm else None,
              "warmup_itl_ms_median": median(r.get("itl_ms") for r in wok) if warm else None}
        blocks.append(summarise(bm, reqs, measure))
        for r in reqs:
            lines.append(dict(r, block=m["block"], engine=m["engine"]))
    verdict, reason = judge(blocks, meta["a"], meta["b"], measure, meta["min_diff"], meta["min_samples"])
    out = dict(meta)
    out.update({"sample_size": sum(x["samples"] for x in blocks), "errors": sum(x["errors"] for x in blocks),
                "blocks": [public(x) for x in blocks], "verdict": verdict, "verdict_reason": reason, "requests_file": req_name})
    with open(req_path, "w") as f:
        for r in lines:
            f.write(json.dumps(r, sort_keys=True) + "\n")
    with open(a.out, "w") as f:
        json.dump(out, f, indent=1)
        f.write("\n")
    return verdict, reason


def recompute(a):
    path = a.file
    if not os.path.isfile(path):
        print("recompute: no file %s" % path)
        return 2
    st = json.load(open(path))
    req_path = os.path.join(os.path.dirname(os.path.abspath(path)), st.get("requests_file", ""))
    if not os.path.isfile(req_path):
        print("recompute: the per-request file %s is missing" % req_path)
        return 2
    measure = a.measure or st["measure"]
    min_diff = st["min_diff"] if a.min_diff is None else a.min_diff
    min_samples = st["min_samples"] if a.min_samples is None else a.min_samples
    whatif = (measure, min_diff, min_samples) != (st["measure"], st["min_diff"], st["min_samples"])
    reqs = load_jsonl(req_path)
    blocks = []
    for sb in st["blocks"]:
        mine = [r for r in reqs if r["block"] == sb["block"]]
        keep = {k: sb[k] for k in ("block", "engine", "role", "restarted", "start_s", "seed", "warmup_ttft_ms_median", "warmup_itl_ms_median") if k in sb}
        blocks.append(summarise(keep, mine, measure))
    verdict, reason = judge(blocks, st["a"], st["b"], measure, min_diff, min_samples)
    print("recompute of %s (%d blocks, measure %s, smallest difference %g percent, at least %d samples a block)"
          % (path, len(blocks), measure, min_diff, min_samples))
    for x in blocks:
        med = "n/a" if x["median"] is None else ("%.2f" % x["median"])
        print("  block %d %s: %d samples, %d errors, median %s ms, %s" % (x["block"], x["engine"], x["samples"], x["errors"], med,
                                                                         "valid" if x["valid"] else "not valid"))
    print("stored verdict: %s" % st["verdict"])
    print("recomputed verdict: %s" % verdict)
    print("reason: %s" % reason)
    if whatif:
        print("recompute: this used a measure, a smallest difference or a sample count that differs from the plan fixed before the run;")
        print("  a rule chosen after the numbers are in is a story, not a test. The stored verdict stands.")
        print("recompute: %s" % ("SAME VERDICT" if verdict == st["verdict"] else "DIFFERENT VERDICT"))
        return 0
    same = verdict == st["verdict"] and reason == st["verdict_reason"]
    for sb, x in zip(st["blocks"], blocks):
        if sb.get("median") is None or x["median"] is None or abs(sb["median"] - x["median"]) > 1e-9:
            same = False
    print("recompute: %s" % ("MATCH" if same else "MISMATCH"))
    return 0 if same else 1


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    b.add_argument("--manifest", required=True)
    b.add_argument("--meta", required=True)
    b.add_argument("--out", required=True)
    r = sub.add_parser("recompute")
    r.add_argument("file")
    r.add_argument("--measure", choices=MEASURES)
    r.add_argument("--min-diff", type=float)
    r.add_argument("--min-samples", type=int)
    a = ap.parse_args()
    if a.cmd == "build":
        verdict, reason = build(a)
        print("verdict: %s" % verdict)
        print("reason: %s" % reason)
        return 0
    return recompute(a)


if __name__ == "__main__":
    sys.exit(main())
