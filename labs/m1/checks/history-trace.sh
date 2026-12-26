#!/usr/bin/env bash
# The supplied transcripts of the older TensorRT-LLM command are whole and labelled as instructor traces.
ID=m1-history-trace
source "$(dirname "$0")/lib.sh"
need jq
dir="$NV_LAB/traces/m1"
[[ -s "$dir/calibration.md" ]] || fail "missing traces/m1/calibration.md"
for release in 1.2.0 1.3.0 1.4.0rc5; do
  for kind in build-$release.help build-$release.tutorial tools-$release; do
    f="trtllm-$kind.txt"
    [[ -s "$dir/$f" ]] || fail "missing traces/m1/$f"
    [[ -s "$dir/$f.meta.json" ]] || fail "missing the envelope of traces/m1/$f ($f.meta.json)"
    jq -e '.origin == "instructor-trace" and .path == "one-gpu" and (.pins_sha | length > 0)' "$dir/$f.meta.json" > /dev/null 2>&1 \
      || fail "the envelope of $f should say origin instructor-trace and path one-gpu"
  done
done
grep -q '^usage: trtllm-build' "$dir/trtllm-build-1.2.0.help.txt" || fail "the 1.2.0 help transcript has no usage text"
grep -qx 'exit code: 1' "$dir/trtllm-build-1.2.0.tutorial.txt" || fail "the 1.2.0 tutorial transcript should end with exit code 1"
for release in 1.3.0 1.4.0rc5; do
  grep -qx 'exit code: 127' "$dir/trtllm-build-$release.tutorial.txt" || fail "the $release tutorial transcript should end with exit code 127"
done
pass
