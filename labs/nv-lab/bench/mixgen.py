#!/usr/bin/env python3
"""Turn a traffic mix into the request file the load tool reads (one JSON object a line: text and output_length).

  python3 bench/mixgen.py --mix bench/mix-a.json --count 300 --seed 42 --out results/m5/requests.jsonl [--only-class B]

The same mix, count and seed always give the same file, so every engine gets the same requests. Text is built from a
fixed word list; one English word is about one token, so the real input size is read back from the load tool's export.
Every class that is marked shared_prefix starts with the SAME long prefix and differs only in its last 100 words, which
is what makes prefix reuse measurable. Writes <out>.classes.json (the class and sizes of each line, in order).
Standard library only.
"""
import argparse
import json
import random
import sys

WORDS = ("parcel carrier depot sorting hub delay weather route driver van scanner label address postcode "
         "customer refund claim policy window pickup delivery attempt notice signature locker returns "
         "warehouse pallet manifest customs duty tariff invoice courier dispatch tracking status update "
         "missing damaged late early express standard economy insurance coverage limit weight size fragile "
         "priority queue backlog holiday peak season volume capacity forecast shift roster schedule gate "
         "dock trailer loading unloading scanner barcode reroute escalate resolve ticket agent supervisor "
         "complaint compensation voucher credit balance account contact phone email message reply "
         "thank apologise confirm verify check report review audit record log file case number").split()
TAIL_WORDS = 100


def words(rng, n):
    return " ".join(rng.choice(WORDS) for _ in range(max(1, n)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mix", required=True, help="a mix file such as bench/mix-a.json")
    ap.add_argument("--count", type=int, required=True)
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--only-class", default=None, help="keep one class only (for example B, to study prefix reuse)")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    mix = json.load(open(a.mix))
    classes = mix["classes"]
    names = list(classes)
    if a.only_class:
        if a.only_class not in classes:
            print("mixgen: no class %s in %s" % (a.only_class, a.mix), file=sys.stderr)
            return 2
        names = [a.only_class]
    weights = [classes[c]["share"] for c in names]
    rng = random.Random(a.seed)
    prefix_rng = random.Random(a.seed + 1)
    prefixes = {}
    for c in names:
        if classes[c].get("shared_prefix"):
            n_in = classes[c]["input_tokens"]
            prefixes[c] = ("You are the support assistant of a parcel carrier. Follow this policy handbook exactly. "
                           + words(prefix_rng, n_in - TAIL_WORDS - 20))
    meta = []
    with open(a.out, "w") as fh:
        for i in range(a.count):
            c = rng.choices(names, weights)[0]
            n_in, n_out = classes[c]["input_tokens"], classes[c]["output_tokens"]
            if c in prefixes:
                text = prefixes[c] + " Case %d: " % i + words(rng, TAIL_WORDS) + " What does the policy say about this case?"
            elif c == "C":
                text = "Overnight task %d: " % i + words(rng, n_in - 20) + " Summarise the points above."
            else:
                text = "Customer message %d: " % i + words(rng, n_in - 20) + " Please answer in two sentences."
            fh.write(json.dumps({"text": text, "output_length": n_out}) + "\n")
            meta.append({"line": i, "class": c, "approx_input_tokens": n_in, "output_length": n_out})
    with open(a.out + ".classes.json", "w") as fh:
        json.dump({"mix": mix.get("mix"), "seed": a.seed, "count": a.count, "lines": meta}, fh)
    share = {c: round(sum(1 for m in meta if m["class"] == c) / max(1, len(meta)), 3) for c in names}
    print("wrote %d requests to %s; class shares %s" % (a.count, a.out, share))
    return 0


if __name__ == "__main__":
    sys.exit(main())
