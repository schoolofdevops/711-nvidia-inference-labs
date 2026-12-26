#!/usr/bin/env bash
# The engine was built, its manifest matches the world it will run in, and the model folder holds that engine.
ID=m4-engine-manifest
source "$(dirname "$0")/lib.sh"
need jq
m="$NV_LAB/engines/build-manifest.json"
[[ -r "$m" ]] || skip "there is no engines/build-manifest.json yet; build the engine and run scripts/build-manifest.sh"
jq -e '.built == true' "$m" > /dev/null 2>&1 || skip "the manifest holds only the recipe; run scripts/rebuild-engine.sh to build the engine from it"
out="$(NV_LAB="$NV_LAB" bash "$NV_LAB/scripts/engine-check.sh" 2>&1)"; rc=$?
case $rc in
  0) ;;
  1) fail "$(printf '%s\n' "$out" | grep '^REBUILD\|^differs' | tr '\n' ';' | sed 's/;$//') (run scripts/engine-check.sh to see each line)" ;;
  *) skip "scripts/engine-check.sh cannot tell: $(printf '%s\n' "$out" | tail -n 1)" ;;
esac
plan="$NV_LAB/models/embedder_trt/1/model.plan"
[[ -s "$plan" ]] || fail "models/embedder_trt/1/model.plan is missing; copy the engine from engines/ into the model's version folder"
cmp -s "$plan" "$NV_LAB/$(jq -r .engine "$m")" || fail "models/embedder_trt/1/model.plan is not the engine the manifest describes ($(jq -r .engine "$m"))"
pass
