"""gen_trace.py: the request trace of module 8, from the two workload mixes, by seed.

  uv run --no-project python dynamo/planner/gen_trace.py --seed 711 --out traces/m8/request-trace.jsonl

Poisson arrivals at a fixed rate for the whole duration; mix A for the first half, mix B for the second half, so the workload
changes and the request rate does not. Output is Mooncake JSONL (timestamp in milliseconds, input_length, output_length, hash_ids,
block size 512), the format aisimulate reads. Beside it: <out stem>.classes.jsonl (the class and the mix of each line, same order)
and <out>.meta.json (the result envelope). A class with shared_prefix true reuses hash ids 1 to 3 (a 1,536 token prefix)."""
import argparse, hashlib, json, math, os, random, time

ap = argparse.ArgumentParser()
ap.add_argument("--seed", type=int, default=711)
ap.add_argument("--out", default="traces/m8/request-trace.jsonl")
ap.add_argument("--rate", type=float, default=2.0, help="requests a second, the same before and after the change")
ap.add_argument("--duration", type=float, default=600.0, help="seconds; the mix changes at half of it")
ap.add_argument("--mix-a", default="bench/mix-a.json")
ap.add_argument("--mix-b", default="bench/mix-b.json")
a = ap.parse_args()
BLOCK = 512
mixes = {}
for name, path in (("A", a.mix_a), ("B", a.mix_b)):
    mixes[name] = json.load(open(path))["classes"]
rng = random.Random(a.seed); t = 0.0; uid = 1000; rows = []; cls = []
while True:
    t += rng.expovariate(a.rate)
    if t >= a.duration: break
    mix = "A" if t < a.duration / 2 else "B"
    spec = mixes[mix]; names = list(spec)
    c = rng.choices(names, weights=[spec[n]["share"] for n in names])[0]
    i, o = spec[c]["input_tokens"], spec[c]["output_tokens"]
    i = max(16, int(rng.gauss(i, i * 0.05))); o = max(8, int(rng.gauss(o, o * 0.1)))
    n = math.ceil(i / BLOCK); ids = [1, 2, 3][:n] if spec[c].get("shared_prefix") else []
    while len(ids) < n: uid += 1; ids.append(uid)
    rows.append({"timestamp": int(t * 1000), "input_length": i, "output_length": o, "hash_ids": ids}); cls.append({"class": c, "mix": mix})
os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
with open(a.out, "w") as f:
    for r in rows: f.write(json.dumps(r) + "\n")
stem = a.out[:-len(".jsonl")] if a.out.endswith(".jsonl") else a.out
with open(stem + ".classes.jsonl", "w") as f:
    for r in cls: f.write(json.dumps(r) + "\n")
pins = os.path.join(os.environ.get("NV_LAB", "."), "pins.env")
env = {"origin": "simulation", "path": "replay", "track": "none", "workers": "mock", "gpu": "none",
       "pins_sha": hashlib.sha256(open(pins, "rb").read()).hexdigest() if os.path.isfile(pins) else "unknown", "seed": a.seed,
       "started_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "sample_size": len(rows), "errors": 0,
       "rate_rps": a.rate, "duration_s": a.duration, "change_at_s": a.duration / 2, "block_size": BLOCK}
json.dump(env, open(a.out + ".meta.json", "w"), indent=1)
print("requests:", len(rows), "| first:", rows[0], "| last timestamp ms:", rows[-1]["timestamp"])
