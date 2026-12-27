"""The result envelope every result of the course carries (contract section 5), for the module 6 tools."""
import hashlib, os, subprocess, time


def gpu_name():
    try:
        out = subprocess.run(["nvidia-smi", "--query-gpu=name", "--format=csv,noheader"], capture_output=True, text=True, timeout=20)
        name = out.stdout.strip().splitlines()[0].strip() if out.returncode == 0 and out.stdout.strip() else ""
        return name or "none"
    except Exception:
        return "none"


def make(workers, sample_size, errors, seed=None, path=None, track="small"):
    """origin: NV_ORIGIN or learner-run. path: NV_PATH, else one-gpu when a GPU is present, else cpu."""
    lab = os.environ.get("NV_LAB") or os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    pins = os.path.join(lab, "pins.env")
    sha = hashlib.sha256(open(pins, "rb").read()).hexdigest() if os.path.isfile(pins) else "unknown"
    gpu = gpu_name()
    return {"origin": os.environ.get("NV_ORIGIN", "learner-run"), "path": path or os.environ.get("NV_PATH") or ("one-gpu" if gpu != "none" else "cpu"),
            "track": track, "workers": workers, "gpu": gpu, "pins_sha": sha, "seed": seed,
            "started_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "sample_size": sample_size, "errors": errors}
