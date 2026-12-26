#!/usr/bin/env bash
# results/m4/retrieval.json: the pipeline's top results match the reference's for all ten fixed queries.
ID=m4-retrieval
source "$(dirname "$0")/lib.sh"
need jq
f="$NV_LAB/results/m4/retrieval.json"
[[ -s "$f" ]] || fail "no results/m4/retrieval.json yet; run data/search/retrieval.py against the running server"
envelope "$f"
onegpu "$f"
jq -e '.model == "search_pipeline"' "$f" > /dev/null 2>&1 || fail "the results are not from search_pipeline (model $(jq -r .model "$f"))"
jq -e '.errors == 0' "$f" > /dev/null 2>&1 || fail "errors is $(jq .errors "$f"); every request must succeed"
jq -e '(.queries | length) == 10 and .sample_size == 10' "$f" > /dev/null 2>&1 || fail "the file should hold the 10 queries, one row for each (it has $(jq '.queries | length' "$f"))"
jq -e '.top >= 3' "$f" > /dev/null 2>&1 || fail "the comparison covers the top $(jq .top "$f"); it must cover at least the top 3"
bad="$(jq -r '[.queries[] | select(.match != true) | .id] | join(", ")' "$f")"
[[ -z "$bad" ]] || fail "the pipeline's top results differ from the reference for $bad: the compiled engine, a config or the lookup changed the ranking"
jq -e '.all_match == true' "$f" > /dev/null 2>&1 || fail "all_match is not true"
pass
