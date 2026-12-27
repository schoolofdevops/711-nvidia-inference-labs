#!/usr/bin/env bash
# dynamo/local/ask.sh: the client of module 6. One chat request to the frontend on port 8300, the same whichever engine
# or worker is behind it.
#
#   bash dynamo/local/ask.sh <request-id> [--prompt TEXT] [--out FILE]
#
# The request id travels in the x-request-id header; the frontend prints it in every log line of the request, which is how
# you find the request again. nvext.extra_fields asks the frontend to put the id of the worker that served the request in the
# response. The whole response is saved (default results/m6/<request-id>.json).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/../.." && pwd)}"
rid="${1:-}"; [[ -n "$rid" && "$rid" != --* ]] || { echo "usage: ask.sh <request-id> [--prompt TEXT] [--out FILE]" >&2; exit 2; }
shift
prompt="In one sentence, what is a parcel carrier?"; out="$NV_LAB/results/m6/$rid.json"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --prompt) prompt="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    *) echo "unknown argument $1" >&2; exit 2 ;;
  esac
done
mkdir -p "$(dirname "$out")"
body="$(jq -cn --arg p "$prompt" '{model: "assistant", messages: [{role: "user", content: $p}], max_tokens: 48, temperature: 0, nvext: {extra_fields: ["worker_id"]}}')"
t="$(curl -s -o "$out" -w '%{http_code} %{time_starttransfer} %{time_total}' --max-time "${NV_ASK_TIMEOUT:-120}" \
  -H 'content-type: application/json' -H "x-request-id: $rid" -d "$body" "http://localhost:${DYN_PORT:-8300}/v1/chat/completions")" || { echo "ask: the frontend on port 8300 does not answer"; exit 2; }
set -- $t
if [[ "$1" != 200 ]]; then echo "ask: HTTP $1"; cat "$out"; echo; exit 1; fi
jq -r --arg rid "$rid" --arg code "$1" --arg ttfb "$2" --arg total "$3" \
  '"request=\($rid) http=\($code) model=\(.model) worker=\(.nvext.worker_id.decode_worker_id) tokens=\(.usage.completion_tokens) client_first_byte_s=\($ttfb) client_total_s=\($total)",
   "answer: \(.choices[0].message.content)"' "$out"
