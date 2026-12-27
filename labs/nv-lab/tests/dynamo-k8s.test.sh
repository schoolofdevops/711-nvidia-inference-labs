#!/usr/bin/env bash
# Tests for the stream client of module 7 (dynamo/k8s/stream.py). No cluster: a small fake frontend streams chunks.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/dynamo-k8s.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; NV="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
eq() { tests=$((tests + 1)); if [[ "$2" == "$3" ]]; then :; else fails=$((fails + 1)); printf 'not ok - %s: expected [%s] got [%s]\n' "$1" "$3" "$2"; fi; }
command -v jq > /dev/null && command -v python3 > /dev/null || { echo "jq and python3 are needed"; exit 2; }
T="$(mktemp -d)"; trap 'kill $(jobs -p) 2> /dev/null; rm -rf "$T"' EXIT
cp -R "$NV" "$T/nv-lab" 2> /dev/null; rm -rf "$T/nv-lab/dynamo/local/state"; mkdir -p "$T/nv-lab/results"
cat > "$T/fake.py" <<'PY'
import http.server, json, sys
MODE = sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.end_headers()
        def ev(o): self.wfile.write(("data: " + json.dumps(o) + "\n\n").encode()); self.wfile.flush()
        for i in range(10):
            w = 7 if (MODE == "off" or i < 5) else 8
            ev({"choices": [{"delta": {"content": "t%d" % i}, "finish_reason": None}], "nvext": {"worker_id": {"decode_worker_id": w}}})
        if MODE == "off":
            ev({"error": {"message": "Service temporarily unavailable", "code": 503}})
        else:
            ev({"choices": [{"delta": {}, "finish_reason": "length"}], "usage": {"completion_tokens": 10}})
        self.wfile.write(b"data: [DONE]\n\n")
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
for m in off on; do
  port=$((18300 + $(( RANDOM % 500 )))); python3 "$T/fake.py" "$port" "$m" & spid=$!; sleep 1
  ( cd "$T/nv-lab" && python3 dynamo/k8s/stream.py --mode "$m" --max-tokens 10 --url "http://127.0.0.1:$port/v1/chat/completions" --log "results/$m.log" --marker "results/first-$m.json" > /dev/null )
  s="$(grep '^SUMMARY ' "$T/nv-lab/results/$m.log" | sed 's/^SUMMARY //')"
  eq "$m chunks" "$(jq -r .n_content_chunks <<<"$s")" 10
  eq "$m marker worker" "$(jq -r .worker "$T/nv-lab/results/first-$m.json")" 7
  eq "$m meta workers field" "$(jq -r .workers "$T/nv-lab/results/$m.log.meta.json")" mock
  if [[ $m == off ]]; then eq "off finish" "$(jq -r .finish_reason <<<"$s")" null; eq "off workers" "$(jq -c .workers_in_order <<<"$s")" '["7"]'
    eq "off error chunk logged" "$(grep -c ' meta ' "$T/nv-lab/results/off.log")" 1
  else eq "on finish" "$(jq -r .finish_reason <<<"$s")" length; eq "on workers" "$(jq -c .workers_in_order <<<"$s")" '["7","8"]'
    eq "on change logged" "$(grep -c WORKER-CHANGE "$T/nv-lab/results/on.log")" 2; fi
  kill "$spid" 2> /dev/null; wait "$spid" 2> /dev/null
done
# the shell wrappers refuse bad arguments
eq "stream.sh bad mode" "$(bash "$NV/dynamo/k8s/stream.sh" sideways > /dev/null 2>&1; echo $?)" 2
eq "lose-worker.sh bad mode" "$(bash "$NV/dynamo/k8s/lose-worker.sh" sideways > /dev/null 2>&1; echo $?)" 2
eq "forward.sh bad verb" "$(bash "$NV/dynamo/k8s/forward.sh" sideways > /dev/null 2>&1; echo $?)" 2
printf '%d tests, %d failed\n' "$tests" "$fails"; [[ $fails -eq 0 ]]
