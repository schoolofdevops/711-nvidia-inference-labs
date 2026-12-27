#!/usr/bin/env python3
"""Print the lines of the frontend's log that belong to one request, one hop a line, repeated fields removed.

  docker logs nv-dynamo-frontend 2>&1 | python3 hops.py <x-request-id> [--save DIR]

A request is found by the x-request-id the client sent: the frontend prints it as x_request_id="..." in every line of the
request. With --save the hops go to DIR/trace-hops.txt, with the result envelope in DIR/trace-hops.txt.meta.json.
Exit 0 when at least one line was found, 1 when none was.
"""
import json, os, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import envelope  # noqa: E402

ANSI = re.compile(r"\x1b\[[0-9;]*m")
LINE = re.compile(r"^(\d{4}-\d\d-\d\dT(\d\d:\d\d:\d\d\.\d{3})\d*Z)\s+(TRACE|DEBUG|INFO|WARN|ERROR)\s+(.*)$")
KEY = re.compile(r'([A-Za-z_][\w.]*)=("[^"]*"|[^\s]+)')
FIRST_KEY = re.compile(r"\s[A-Za-z_][\w.]*=")
SHOW = ("endpoint", "request_type", "router_mode", "worker_id", "logit", "status", "finish_reason", "input_tokens", "output_tokens",
        "ttft_ms", "avg_itl_ms", "elapsed_ms", "latency_ms", "error_type", "error_detail", "request.outcome")


def parse(line):
    line = ANSI.sub("", line.rstrip("\n"))
    m = LINE.match(line)
    if not m:
        return None
    ts, level, rest = m.group(2), m.group(3), m.group(4)
    body = rest
    while True:  # drop the span names and the module path in front of the message
        n = re.sub(r"^(?:[\w.\-]+(?::[\w.\-]+)*:\s+|(?:\w+::)+\w+:\s+)", "", body)
        if n == body:
            break
        body = n
    cut = FIRST_KEY.search(" " + body)
    message = (" " + body)[:cut.start()].strip() if cut else body.strip()
    keys = {}
    for k, v in KEY.findall(rest):
        keys.setdefault(k, v.strip('"'))
    return ts, level, message, keys, rest


def hops(lines, rid):
    needle = 'x_request_id="%s"' % rid
    out = []
    for line in lines:
        line = ANSI.sub("", line)
        if needle not in line:
            continue
        p = parse(line)
        if not p:
            continue
        ts, level, message, keys, _ = p
        shown = " ".join("%s=%s" % (k, keys[k]) for k in SHOW if k in keys)
        out.append("%s %-5s %-24s %s" % (ts, level, message[:24], shown))
    # the same request is logged by several spans: drop exact repeats, keep the order
    seen, uniq = set(), []
    for o in out:
        if o not in seen:
            seen.add(o)
            uniq.append(o)
    return uniq


def main():
    a = sys.argv[1:]
    if not a or a[0].startswith("--"):
        print("usage: hops.py <x-request-id> [--save DIR]", file=sys.stderr)
        return 2
    rid, save = a[0], None
    if "--save" in a:
        save = a[a.index("--save") + 1]
    found = hops(sys.stdin, rid)
    if not found:
        print("no line of the frontend's log carries x-request-id %s: check the id you sent, and that the frontend is the container you started" % rid)
        return 1
    for f in found:
        print(f)
    if save:
        os.makedirs(save, exist_ok=True)
        p = os.path.join(save, "trace-hops.txt")
        open(p, "w").write("\n".join(found) + "\n")
        env = envelope.make(os.environ.get("NV_WORKERS", "real"), 1, 0)
        env["request_id"] = rid
        json.dump(env, open(p + ".meta.json", "w"), indent=1)
        open(p + ".meta.json", "a").write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
