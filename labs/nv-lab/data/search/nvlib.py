"""Small helpers the module 4 clients share: JSON calls to Triton's v2 inference address, the result envelope, the GPU's name.

Only the Python standard library and NumPy are used here. The clients in this folder import this file; nothing else does.
"""
import datetime
import hashlib
import http.client
import json
import os
import subprocess
import urllib.parse

HERE = os.path.dirname(os.path.abspath(__file__))
NV_LAB = os.path.abspath(os.path.join(HERE, "..", ".."))


def config():
    with open(os.path.join(HERE, "pipeline.json")) as fh:
        return json.load(fh)


class Conn:
    """One persistent HTTP connection to the server, so a timing does not include opening a socket each time."""

    def __init__(self, url, timeout=120):
        u = urllib.parse.urlparse(url)
        self.host, self.port, self.timeout = u.hostname, u.port or 80, timeout
        self.c = None

    def post(self, path, body):
        """Returns (status, text, seconds). Status 0 means the server could not be reached; text says why."""
        import time
        data = json.dumps(body).encode()
        for attempt in (0, 1):
            try:
                if self.c is None:
                    self.c = http.client.HTTPConnection(self.host, self.port, timeout=self.timeout)
                t0 = time.perf_counter()
                self.c.request("POST", path, body=data, headers={"Content-Type": "application/json"})
                r = self.c.getresponse()
                text = r.read().decode()
                return r.status, text, time.perf_counter() - t0
            except (http.client.HTTPException, ConnectionError, OSError) as e:
                self.c = None
                if attempt == 1:
                    return 0, "%s: %s" % (type(e).__name__, e), 0.0
        return 0, "unreachable", 0.0


def tensor(name, datatype, shape, flat):
    flat = flat.tolist() if hasattr(flat, "tolist") else list(flat)
    return {"name": name, "datatype": datatype, "shape": [int(d) for d in shape], "data": flat}


def output(response_text, name):
    """The named output of an infer answer as (shape, flat list)."""
    for o in json.loads(response_text)["outputs"]:
        if o["name"] == name:
            return o["shape"], o["data"]
    raise KeyError(name)


def sha256_of(path):
    try:
        with open(path, "rb") as fh:
            return hashlib.sha256(fh.read()).hexdigest()
    except OSError:
        return "unknown"


def gpu_name():
    try:
        out = subprocess.run(["nvidia-smi", "--query-gpu=name", "--format=csv,noheader"], capture_output=True, text=True, timeout=20)
        line = out.stdout.strip().splitlines()[0].strip() if out.returncode == 0 and out.stdout.strip() else ""
        return line or "unknown"
    except (OSError, subprocess.SubprocessError):
        return "unknown"


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def envelope(started_at, sample_size, errors, seed=None):
    """The result envelope of the contract (section 5): origin, path, gpu, pins_sha, seed, started_at, sample_size, errors."""
    return {"origin": os.environ.get("NV_ORIGIN", "learner-run"), "path": os.environ.get("NV_PATH", "one-gpu"),
            "gpu": os.environ.get("NV_GPU") or gpu_name(), "pins_sha": sha256_of(os.path.join(NV_LAB, "pins.env")),
            "seed": seed, "started_at": started_at, "sample_size": sample_size, "errors": errors}
