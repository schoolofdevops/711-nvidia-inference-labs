#!/usr/bin/env python3
"""Build one row of results/m3/configs.csv from one measurement.

Run it through uv, from the nv-lab folder (scripts/measure-config.sh does this for you):

    uv run --no-project python data/triton/config_row.py --id dyn-1x --served-by triton --load "concurrency 32" \
        --pa-csv results/m3/raw/dyn-1x.pa.csv --before results/m3/raw/dyn-1x.before.prom \
        --after results/m3/raw/dyn-1x.after.prom --config results/m3/raw/dyn-1x.config.json

What goes into the row, and where it comes from:

  - throughput_infer_per_s, p50_ms, p95_ms, p99_ms: Performance Analyzer's CSV (client-side, microseconds there).
  - achieved_batch, sample_size, errors: the two scrapes of the server's counters. The achieved batch is the
    inference count divided by the execution count between them; sample_size is the successful requests between
    them; errors is the failed ones.
  - instance_kind, instance_count, max_batch_size, max_queue_delay_us: the config the SERVER reports for the model
    (GET /v2/models/<model>/config), not what the learner typed. A model with no dynamic_batching stanza has a delay of 0.
  - host_price_per_hour: from data/triton/cost-model.json, for the instance kind (cpu or gpu).
  - verdict: accepted when the p99 is at or under the budget in the cost model and no request failed, else rejected.
  - cost_per_million_ok: for an accepted row, host price / (throughput * 3600) * 1,000,000; empty for a rejected row.

The table gets a sidecar, <table>.meta.json, with the result envelope every result in this course carries.
Exit codes: 0 row written, 1 the measurement is unusable (no CSV row, no executions), 2 a file is missing.
"""
import argparse
import csv
import datetime
import hashlib
import json
import os
import re
import sys

COLUMNS = ["config_id", "served_by", "instance_kind", "instance_count", "max_batch_size", "max_queue_delay_us", "load",
           "throughput_infer_per_s", "achieved_batch", "p50_ms", "p95_ms", "p99_ms", "sample_size", "errors",
           "host_price_per_hour", "cost_per_million_ok", "verdict"]

HERE = os.path.dirname(os.path.abspath(__file__))
NV_LAB = os.path.abspath(os.path.join(HERE, "..", ".."))


def die(code, msg):
    print(msg, file=sys.stderr)
    sys.exit(code)


def load_json(path, what):
    try:
        with open(path) as fh:
            return json.load(fh)
    except OSError:
        die(2, "cannot read %s: %s" % (what, path))
    except ValueError:
        die(1, "%s is not JSON: %s" % (what, path))


def scrape(path, model):
    """Sum each nv_inference_* counter over the series of one model."""
    pat = re.compile(r'^(nv_inference_\w+)\{([^}]*)\}\s+([0-9.eE+-]+)\s*$')
    totals = {}
    try:
        with open(path) as fh:
            for line in fh:
                m = pat.match(line)
                if m and ('model="%s"' % model) in m.group(2):
                    totals[m.group(1)] = totals.get(m.group(1), 0.0) + float(m.group(3))
    except OSError:
        die(2, "cannot read scrape: %s" % path)
    return totals


def pa_row(path):
    try:
        with open(path, newline="") as fh:
            rows = list(csv.DictReader(fh))
    except OSError:
        die(1, "Performance Analyzer wrote no CSV (%s): it did not report a stable measurement" % path)
    if not rows:
        die(1, "the Performance Analyzer CSV has no row: %s" % path)
    return rows[-1]


def sha256_file(path):
    try:
        return hashlib.sha256(open(path, "rb").read()).hexdigest()
    except OSError:
        return "unknown"


def fmt(x, places):
    return ("%." + str(places) + "f") % x


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--id", required=True)
    ap.add_argument("--served-by", required=True, choices=["triton", "reference"])
    ap.add_argument("--load", required=True, help='for example "concurrency 32"')
    ap.add_argument("--pa-csv", required=True)
    ap.add_argument("--before", required=True)
    ap.add_argument("--after", required=True)
    ap.add_argument("--config", required=True, help="the model config the server reported, as JSON")
    ap.add_argument("--cost-model", default=os.path.join(NV_LAB, "data", "triton", "cost-model.json"))
    ap.add_argument("--table", default=os.path.join(NV_LAB, "results", "m3", "configs.csv"))
    ap.add_argument("--path", default="cpu")
    ap.add_argument("--origin", default=os.environ.get("NV_ORIGIN", "learner-run"))
    ap.add_argument("--gpu", default="none")
    a = ap.parse_args()

    cost = load_json(a.cost_model, "the cost model")
    model = cost["model"]
    cfg = load_json(a.config, "the server's config report")
    pa = pa_row(a.pa_csv)
    before, after = scrape(a.before, model), scrape(a.after, model)
    delta = {k: after.get(k, 0.0) - before.get(k, 0.0) for k in set(before) | set(after)}
    execs = delta.get("nv_inference_exec_count", 0.0)
    infs = delta.get("nv_inference_count", 0.0)
    if execs <= 0:
        die(1, "no executions of %s between the two scrapes; no traffic reached the model" % model)

    groups = cfg.get("instance_group") or []
    if not groups:
        die(1, "the server's config report has no instance_group")
    kind = {"KIND_CPU": "cpu", "KIND_GPU": "gpu"}.get(groups[0].get("kind"))
    if kind is None:
        die(1, "unknown instance kind in the config report: %s" % groups[0].get("kind"))
    count = int(sum(int(g.get("count", 1)) for g in groups))
    delay = int((cfg.get("dynamic_batching") or {}).get("max_queue_delay_microseconds", 0))
    max_batch = int(cfg.get("max_batch_size", 0))

    try:
        throughput = float(pa["Inferences/Second"])
        p50, p95, p99 = (float(pa["p%d latency" % q]) / 1000.0 for q in (50, 95, 99))
    except (KeyError, ValueError):
        die(1, "the Performance Analyzer CSV lacks a column this tool reads: %s" % ",".join(pa.keys()))
    sample = int(round(delta.get("nv_inference_request_success", 0.0)))
    errors = int(round(sum(v for k, v in delta.items() if k == "nv_inference_request_failure")))

    price = float(cost["%s_host_price_per_hour" % kind])
    accepted = errors == 0 and sample > 0 and p99 <= float(cost["p99_budget_ms"])
    cost_ok = (price / (throughput * 3600.0) * 1e6) if (accepted and throughput > 0) else None

    row = {"config_id": a.id, "served_by": a.served_by, "instance_kind": kind, "instance_count": count,
           "max_batch_size": max_batch, "max_queue_delay_us": delay, "load": a.load,
           "throughput_infer_per_s": fmt(throughput, 2), "achieved_batch": fmt(infs / execs, 2),
           "p50_ms": fmt(p50, 3), "p95_ms": fmt(p95, 3), "p99_ms": fmt(p99, 3), "sample_size": sample, "errors": errors,
           "host_price_per_hour": fmt(price, 2), "cost_per_million_ok": fmt(cost_ok, 4) if cost_ok is not None else "",
           "verdict": "accepted" if accepted else "rejected"}

    existing = []
    if os.path.isfile(a.table):
        with open(a.table, newline="") as fh:
            existing = [r for r in csv.DictReader(fh) if r.get("config_id") != a.id]
    os.makedirs(os.path.dirname(os.path.abspath(a.table)), exist_ok=True)
    with open(a.table, "w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=COLUMNS, lineterminator="\n")
        w.writeheader()
        for r in existing + [row]:
            w.writerow({c: r.get(c, "") for c in COLUMNS})

    all_rows = existing + [row]
    pins = os.path.join(NV_LAB, "pins.env")
    meta = {"origin": a.origin, "path": a.path, "gpu": a.gpu,
            "pins_sha": sha256_file(pins) if os.path.isfile(pins) else "unknown", "seed": None,
            "started_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "sample_size": sum(int(r.get("sample_size") or 0) for r in all_rows),
            "errors": sum(int(r.get("errors") or 0) for r in all_rows),
            "table": os.path.basename(a.table), "rows": len(all_rows),
            "p99_budget_ms": cost["p99_budget_ms"], "cost_model_load": cost["load"]}
    with open(a.table + ".meta.json", "w") as fh:
        json.dump(meta, fh, indent=2)
        fh.write("\n")

    print("%s: %s inferences in %s executions, achieved batch %s" % (a.id, int(infs), int(execs), row["achieved_batch"]))
    print("%s on %s: %s instance(s), queue delay %s us; %s inferences a second, p50 %s ms, p95 %s ms, p99 %s ms" %
          (a.served_by, kind, count, delay, row["throughput_infer_per_s"], row["p50_ms"], row["p95_ms"], row["p99_ms"]))
    print("verdict %s against a p99 budget of %s ms%s" % (row["verdict"], cost["p99_budget_ms"],
          "; cost per million OK %s %s" % (row["cost_per_million_ok"], cost["currency"]) if cost_ok is not None else ", no cost"))


if __name__ == "__main__":
    main()
