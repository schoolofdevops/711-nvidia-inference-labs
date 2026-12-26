#!/usr/bin/env bash
# reference-serve.sh: start the plain reference service for the classifier, under the lab's CPU limit.
#
#   scripts/reference-serve.sh
#
# The service is the one in reference/service.py, in the image that scripts/build-reference.sh made (nv-reference:lab).
# It replaces any server of this lab that is running (nv-triton too), so only one uses the CPU at a time, joins the
# Docker network nv-net, takes the same CPU limit as Triton (data/triton/cost-model.json, server_cpus), serves the
# classifier's model file from data/classifier/ on port 8400, and waits until it answers.
#
# The wait is 60 seconds, or NV_SERVE_WAIT. The last line is PASS reference-serve, FAIL reference-serve: <reason> or
# SKIP reference-serve: <reason>. Exit codes: 0 it answers, 1 it did not in time, 2 a tool, an image or a file is missing.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
cd "$NV_LAB" || exit 2
skip() { echo "SKIP reference-serve: $*"; exit 2; }
fail() { echo "FAIL reference-serve: $*"; exit 1; }

for tool in docker curl jq; do command -v "$tool" > /dev/null 2>&1 || skip "$tool is not installed"; done
cost=data/triton/cost-model.json
[[ -r "$cost" ]] || skip "missing $cost"
[[ -s data/classifier/xgboost.json ]] || skip "missing data/classifier/xgboost.json"
cpus="$(jq -r .server_cpus "$cost")"
http="${NV_REFERENCE_HTTP:-localhost:8400}"
wait_s="${NV_SERVE_WAIT:-60}"

docker info > /dev/null 2>&1 || skip "the Docker daemon does not answer"
docker image inspect nv-reference:lab > /dev/null 2>&1 || skip "the image nv-reference:lab does not exist; run scripts/build-reference.sh first"
docker rm -f nv-triton nv-reference nv-pa > /dev/null 2>&1
docker network inspect nv-net > /dev/null 2>&1 || docker network create nv-net > /dev/null || fail "could not create the Docker network nv-net"

echo "+ docker run -d --name nv-reference --network nv-net --cpus $cpus -p 8400:8400 -v \"\$PWD/data/classifier:/data:ro\" nv-reference:lab"
docker run -d --name nv-reference --network nv-net --cpus "$cpus" -p 8400:8400 \
  -v "$PWD/data/classifier:/data:ro" nv-reference:lab > /dev/null || fail "docker could not start the service"

t=0
until curl -sf -o /dev/null "http://$http/v2/models/delay_classifier/ready"; do
  if [[ $t -ge $wait_s ]]; then
    echo "the last lines of the service's log:"; docker logs --tail 15 nv-reference 2>&1
    fail "the reference service is not ready after ${wait_s}s; the log above says why"
  fi
  sleep 1; t=$((t + 1))
done
echo "the reference service answers at $http after about ${t}s, under a limit of $cpus CPUs"
echo "PASS reference-serve"
