"""report.py: turn two replays into the module 8 result files.

  uv run --no-project python dynamo/planner/report.py --trace traces/m8/request-trace.jsonl --planner results/m8/runs/planner \
      --pool results/m8/runs/fixed-pool --config dynamo/k8s/planner.yaml --out results/m8

Writes <out>/planner-timeline.csv (t_s, prefill_workers, decode_workers, reason: one row at 0 for the start, one per scaling event)
and <out>/goodput.json (per run and per mix: requests, requests that met both targets, failed requests, attainment, goodput_rps,
and the run's GPU-hours; envelope path replay, origin simulation). Reads prediction.json and requests.jsonl of each replay and the
.classes.jsonl beside the trace. Standard library only. Exit 1 and one line naming the missing key when a replay lacks something."""
import argparse, csv, hashlib, json, os, re, sys, time


def die(msg): print("report.py: " + msg, file=sys.stderr); sys.exit(1)


def load_run(d):
    try: pred = json.load(open(os.path.join(d, "prediction.json")))
    except Exception as e: die("no readable prediction.json in %s (%s)" % (d, e))
    reqs = os.path.join(d, "requests.jsonl")
    if os.path.isfile(reqs): per = [json.loads(l) for l in open(reqs) if l.strip()]
    else: per = pred.get("per_request") or die("no requests.jsonl in %s: replay with --capture-per-request" % d)
    return pred, per


def workers(cfg_text, role):  # replicas of a worker role from the config text (the replay config is small and regular)
    m = re.search(r"^    %s:\n(?:      .*\n)*?      parallelism: \{replicas: (\d+)" % role, cfg_text, re.M)
    return int(m.group(1)) if m else die("cannot read the %s replicas from the config" % role)


ap = argparse.ArgumentParser()
ap.add_argument("--trace", required=True); ap.add_argument("--planner", required=True); ap.add_argument("--pool", required=True)
ap.add_argument("--config", required=True, help="the planner config the planner run used (gives the starting workers)")
ap.add_argument("--pool-config", default="dynamo/planner/fixed-pool.yaml")
ap.add_argument("--out", default="results/m8"); ap.add_argument("--ttft-ms", type=float); ap.add_argument("--itl-ms", type=float)
ap.add_argument("--seed", type=int, default=711)
a = ap.parse_args()
cfg = open(a.config).read(); pcfg = open(a.pool_config).read() if os.path.isfile(a.pool_config) else die("no " + a.pool_config)
sla = re.search(r"sla:\s*\{ttft_ms:\s*([\d.]+),\s*itl_ms:\s*([\d.]+)\}", cfg) or die("no evaluation.sla line in " + a.config)
ttft, itl = a.ttft_ms or float(sla.group(1)), a.itl_ms or float(sla.group(2))
stem = a.trace[:-6] if a.trace.endswith(".jsonl") else a.trace
mixes = [json.loads(l)["mix"] for l in open(stem + ".classes.jsonl") if l.strip()]
meta = json.load(open(a.trace + ".meta.json")); change = meta.get("change_at_s", 300.0); dur = meta.get("duration_s", 600.0)
spans = {"A": change, "B": dur - change}
os.makedirs(a.out, exist_ok=True)


def score(per, pred):
    out = {m: {"requests": 0, "met": 0, "failed": 0} for m in "AB"}
    if len(per) != len(mixes): die("the replay holds %d requests, the trace %d" % (len(per), len(mixes)))
    for r, m in zip(per, mixes):
        o = out[m]; o["requests"] += 1
        if r.get("terminal_status") != "completed": o["failed"] += 1; continue
        if r.get("ttft_ms") is not None and r["ttft_ms"] <= ttft and (r.get("itl_ms") is None or r["itl_ms"] <= itl): o["met"] += 1
    for m, o in out.items():
        o["attainment"] = round(o["met"] / o["requests"], 4) if o["requests"] else None
        o["goodput_rps"] = round(o["met"] / spans[m], 4)
    g = (pred.get("summary") or {}).get("gpu_hours")
    if g is None: die("prediction.json has no summary.gpu_hours")
    return {"gpu_hours": round(g, 4), "failed_requests": sum(o["failed"] for o in out.values()), "by_mix": out}


pp, pper = load_run(a.planner); fp, fper = load_run(a.pool)
events = (pp.get("planner") or {}).get("scaling_events")
if events is None: die("planner/prediction.json has no planner.scaling_events: was the planner policy enabled?")
cnt = {"prefill": workers(cfg, "prefill"), "decode": workers(cfg, "decode")}
rows = [(0.0, cnt["prefill"], cnt["decode"], "initial")]
for e in sorted(events, key=lambda e: e.get("at_s", 0)):
    comp = str(e.get("component", "")).lower(); k = "prefill" if "prefill" in comp else "decode" if "decode" in comp else die("scaling event with component %r" % comp)
    cnt[k] = e.get("to_count", cnt[k]); rows.append((e.get("at_s"), cnt["prefill"], cnt["decode"], e.get("reason", "")))
with open(os.path.join(a.out, "planner-timeline.csv"), "w", newline="") as f:
    w = csv.writer(f, lineterminator="\n"); w.writerow(["t_s", "prefill_workers", "decode_workers", "reason"]); w.writerows(rows)
pool_gpus = workers(pcfg, "prefill") + workers(pcfg, "decode")
pins = os.path.join(os.environ.get("NV_LAB", "."), "pins.env")
res = {"origin": "simulation", "path": "replay", "track": "none", "workers": "mock", "gpu": "none",
       "pins_sha": hashlib.sha256(open(pins, "rb").read()).hexdigest() if os.path.isfile(pins) else "unknown", "seed": a.seed,
       "started_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "sample_size": len(pper),
       "errors": sum(1 for r in pper if r.get("terminal_status") != "completed"),
       "simulated": {"hardware": "l40s", "model": "Qwen/Qwen2.5-14B-Instruct", "why": "the simulator has no L4 performance data"},
       "targets": {"ttft_ms": ttft, "itl_ms": itl}, "window_s": {"A": spans["A"], "B": spans["B"]},
       "runs": {"planner": dict(score(pper, pp), start_gpus=rows[0][1] + rows[0][2], scaling_events=len(events)),
                "fixed_pool": dict(score(fper, fp), start_gpus=pool_gpus, scaling_events=0)}}
json.dump(res, open(os.path.join(a.out, "goodput.json"), "w"), indent=1)
print("timeline rows: %d | planner GPU-hours %.3f | fixed pool GPU-hours %.3f" % (len(rows), res["runs"]["planner"]["gpu_hours"], res["runs"]["fixed_pool"]["gpu_hours"]))
