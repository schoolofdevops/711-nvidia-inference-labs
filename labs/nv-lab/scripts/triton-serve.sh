#!/usr/bin/env bash
# triton-serve.sh: start Triton on the CPU with only the classifier loaded, under the lab's CPU limit.
#
#   scripts/triton-serve.sh
#
# Run it from anywhere; it works in the nv-lab folder. It replaces any server of this lab that is already running
# (nv-triton, nv-reference) so that only one server uses the CPU at a time, makes the Docker network nv-net that
# Performance Analyzer uses, starts the server image from pins.env, and waits until the classifier answers. It prints
# the docker command it runs. Run it again after every change to models/delay_classifier/config.pbtxt: the server reads
# the file when it starts.
#
#   --cpus N          the CPU limit comes from data/triton/cost-model.json (server_cpus), so every server in the lab,
#                     Triton and the reference service, gets the same share of the machine
#   --model-control-mode=explicit --load-model=delay_classifier
#                     nothing is loaded except the classifier; the encoder of module 2 is not needed here
#   --exit-on-error=false   the server keeps running when a model fails to load, so that you can ask it why
#   -p 8000 8001 8002   HTTP, gRPC and the metrics address, on the same ports as module 2
#
# The wait is 120 seconds, or NV_SERVE_WAIT. The last line is PASS triton-serve, FAIL triton-serve: <reason> or
# SKIP triton-serve: <reason>. Exit codes: 0 the classifier answers, 1 it did not in time, 2 a tool or file is missing.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
cd "$NV_LAB" || exit 2
skip() { echo "SKIP triton-serve: $*"; exit 2; }
fail() { echo "FAIL triton-serve: $*"; exit 1; }

for tool in docker curl jq; do command -v "$tool" > /dev/null 2>&1 || skip "$tool is not installed"; done
[[ -r pins.env ]] || skip "no pins.env in $NV_LAB"
# shellcheck disable=SC1091
source pins.env
[[ -n "${TRITON_IMAGE:-}" ]] || skip "pins.env does not name TRITON_IMAGE"
[[ -s models/delay_classifier/config.pbtxt ]] || skip "models/delay_classifier/config.pbtxt is missing; finish module 2 or run scripts/restore.sh m2 --solution"
[[ -s models/delay_classifier/1/xgboost.json ]] || skip "models/delay_classifier/1/xgboost.json is missing; finish module 2 or run scripts/restore.sh m2 --solution"
cost=data/triton/cost-model.json
[[ -r "$cost" ]] || skip "missing $cost"
cpus="$(jq -r .server_cpus "$cost")"
http="${NV_TRITON_HTTP:-localhost:8000}"
wait_s="${NV_SERVE_WAIT:-120}"

docker info > /dev/null 2>&1 || skip "the Docker daemon does not answer"
docker rm -f nv-triton nv-reference nv-pa > /dev/null 2>&1
docker network inspect nv-net > /dev/null 2>&1 || docker network create nv-net > /dev/null || fail "could not create the Docker network nv-net"

echo "+ docker run -d --name nv-triton --network nv-net --cpus $cpus -p 8000:8000 -p 8001:8001 -p 8002:8002 -v \"\$PWD/models:/models\" \"\$TRITON_IMAGE\" tritonserver --model-repository=/models --model-control-mode=explicit --load-model=delay_classifier --exit-on-error=false"
docker run -d --name nv-triton --network nv-net --cpus "$cpus" -p 8000:8000 -p 8001:8001 -p 8002:8002 \
  -v "$PWD/models:/models" "$TRITON_IMAGE" tritonserver --model-repository=/models \
  --model-control-mode=explicit --load-model=delay_classifier --exit-on-error=false > /dev/null || fail "docker could not start the server"

t=0
until curl -sf -o /dev/null "http://$http/v2/models/delay_classifier/ready"; do
  if [[ $t -ge $wait_s ]]; then
    echo "the last lines of the server's log:"; docker logs --tail 15 nv-triton 2>&1
    fail "delay_classifier is not ready after ${wait_s}s; the log above says why (usually a line of config.pbtxt)"
  fi
  sleep 1; t=$((t + 1))
done
echo "delay_classifier answers at $http after about ${t}s, under a limit of $cpus CPUs"
echo "PASS triton-serve"
