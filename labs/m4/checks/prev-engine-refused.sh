#!/usr/bin/env bash
# results/m4/prev-engine.log: the server's log shows an engine built by the previous TensorRT build failing to load.
ID=m4-prev-engine-refused
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/results/m4/prev-engine.log"
[[ -s "$f" ]] || fail "no results/m4/prev-engine.log yet; start the server on the previous-build engine and keep its log"
grep -q 'embedder_prev' "$f" || fail "the log does not mention embedder_prev, the model that holds the previous build's engine"
grep -q 'unable to load plan file' "$f" || fail "the log does not show 'unable to load plan file': the engine from the previous build was not refused (or the log is from another run)"
grep -q "successfully loaded 'embedder_prev'" "$f" && fail "the log shows embedder_prev loaded: the engine was not from the previous build"
pass
