#!/usr/bin/env python3
"""The retrieval check: does the pipeline return the same top results as the reference on the ten fixed queries?

The reference (data/search/reference.json, made by scripts/prepare-search.sh) is the same pipeline run by ONNX Runtime on the
CPU, outside Triton. For each fixed query this script sends the query to the ensemble, sorts the K candidates by score, and
compares the top results with the reference's. The rule, fixed before the run: the two lists agree when their first result is
the same passage and their top N (3 by default) hold the same passages in any order.

  uv run --no-project --with numpy python data/search/retrieval.py [--model search_pipeline] [--out F]

Writes results/m4/retrieval.json: the result envelope, the rule, one row for each query with both id lists and "match".
The last line is PASS retrieval, FAIL retrieval: <which queries differ> or SKIP retrieval: <reason>.
Exit codes: 0 every query matches, 1 a query differs or the server refused one, 2 the server or a file is not there.
"""
import argparse
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import nvlib  # noqa: E402
import searchlib  # noqa: E402


def main():
    cfg = nvlib.config()
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://localhost:8000")
    ap.add_argument("--model", default="search_pipeline")
    ap.add_argument("--reference", default=os.path.join(HERE, "reference.json"))
    ap.add_argument("--top", type=int, default=cfg["retrieval"]["top"])
    ap.add_argument("--out", default=os.path.join(nvlib.NV_LAB, "results", "m4", "retrieval.json"))
    a = ap.parse_args()

    if not os.path.exists(a.reference):
        print("SKIP retrieval: %s is missing; run scripts/prepare-search.sh first" % a.reference)
        sys.exit(2)
    ref = {q["id"]: q for q in json.load(open(a.reference))["queries"]}
    started = nvlib.now()
    conn = nvlib.Conn(a.url)
    rows = []
    for q in json.load(open(os.path.join(HERE, "queries.json")))["queries"]:
        body = {"inputs": [nvlib.tensor("query", "BYTES", [1], [q["text"]])]}
        status, text, _ = conn.post("/v2/models/%s/infer" % a.model, body)
        if status == 0:
            print("SKIP retrieval: the server does not answer at %s (%s)" % (a.url, text))
            sys.exit(2)
        if status != 200:
            print("FAIL retrieval: HTTP %s from %s for %s: %s" % (status, a.model, q["id"], text[:500]))
            sys.exit(1)
        _, ids = nvlib.output(text, "passage_ids")
        _, scores = nvlib.output(text, "scores")
        got = searchlib.rank(ids, scores)[:a.top]
        want = ref[q["id"]]["ranked"][:a.top]
        match = bool(got[:1] == want[:1] and sorted(got) == sorted(want))
        rows.append({"id": q["id"], "text": q["text"], "reference_top": want, "pipeline_top": got, "match": match})

    differ = [r["id"] for r in rows if not r["match"]]
    result = dict(nvlib.envelope(started, len(rows), 0))
    result.update({"model": a.model, "top": a.top,
                   "rule": "the first result is the same passage and the top %d hold the same passages" % a.top,
                   "matches": len(rows) - len(differ), "all_match": not differ, "queries": rows})
    os.makedirs(os.path.dirname(a.out), exist_ok=True)
    with open(a.out, "w") as fh:
        json.dump(result, fh, indent=1)
    for r in rows:
        print("%s %s reference %s pipeline %s" % ("same  " if r["match"] else "DIFFER", r["id"], r["reference_top"], r["pipeline_top"]))
    print("%d of %d queries match the reference (top %d) -> %s" % (len(rows) - len(differ), len(rows), a.top, os.path.relpath(a.out, nvlib.NV_LAB)))
    if not differ:
        print("PASS retrieval")
        sys.exit(0)
    print("FAIL retrieval: the top %d differ for %s" % (a.top, ", ".join(differ)))
    sys.exit(1)


if __name__ == "__main__":
    main()
