#!/usr/bin/env bash
# The first request through the port-forward named the model and a worker.
ID=m7-first-request
source "$(dirname "$0")/lib.sh"
need jq
chat_response "$NV_LAB/results/m7/first.json"
pass
