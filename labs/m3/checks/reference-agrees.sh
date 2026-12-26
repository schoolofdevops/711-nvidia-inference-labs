#!/usr/bin/env bash
# The plain reference service answers the 20 known inputs within 0.0001 of the expected values: it is a fair
# competitor because it gives the same answers as the model Triton serves. Rows are recomputed from the known inputs.
ID=m3-reference-agrees
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m3/reference-predictions.json"
known="$NV_LAB/data/classifier/known_inputs.json"
[[ -s "$f" ]] || fail "no results/m3/reference-predictions.json yet; send the 20 known inputs to the reference service and run scripts/known-predictions.sh"
[[ -s "$known" ]] || skip "missing $known"
envelope "$f"
jq -e '.path == "cpu"' "$f" > /dev/null 2>&1 || fail "path is $(jq -r .path "$f"), this module's results are made on the cpu path"
jq -e '.sample_size == 20 and .errors == 0' "$f" > /dev/null 2>&1 || fail "sample_size should be 20 and errors 0 (got $(jq -c '[.sample_size, .errors]' "$f"))"
bad="$(jq -r --slurpfile k "$known" '
  ($k[0].expected) as $e
  | if (.rows | length) != ($e | length) then "the file has \(.rows | length) rows, there are \($e | length) known inputs"
    else [range(0; $e | length) as $i | select((((.rows[$i].returned) - $e[$i]) | fabs) > 0.0001) | $i] | if length == 0 then empty else "rows outside 0.0001: \(map(tostring) | join(", "))" end
    end' "$f" 2> /dev/null)"
[[ -z "$bad" ]] || fail "$bad"
pass
