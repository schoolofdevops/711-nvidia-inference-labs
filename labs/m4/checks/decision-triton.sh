#!/usr/bin/env bash
# decision/triton.md has a "## Module 4" section that cites the three measurements, names the step that owns the time, and states the rule.
ID=m4-decision-triton
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/decision/triton.md"
[[ -s "$f" ]] || fail "no decision/triton.md yet; add the Module 4 section (module 3 starts the file; the lab page has the text to add)"
grep -q '^## Module 4' "$f" || fail "decision/triton.md has no \"## Module 4\" heading"
sec="$(awk '/^## Module 4/ {on = 1; next} /^## / {on = 0} on' "$f")"
has() { printf '%s\n' "$sec" | grep -Eiq -- "$1"; }
has 'results/m4/agreement\.json' || fail "the Module 4 section does not cite results/m4/agreement.json (the measurement behind the claim that the engine agrees)"
has 'results/m4/steps\.csv' || fail "the Module 4 section does not cite results/m4/steps.csv"
has 'tolerance|within [0-9]|0\.001|0\.0001' || fail "the Module 4 section does not state the tolerance the engine was held to"
if [[ -s "$NV_LAB/results/m4/steps.csv" ]]; then
  owner="$(awk -F, 'NR > 1 && $1 != "search_pipeline" && $4 + 0 > m {m = $4 + 0; o = $1} END {print o}' "$NV_LAB/results/m4/steps.csv")"
  case "$owner" in
    query_tokenizer) pat='tokeni[sz]er' ;; embedder_trt) pat='embedder|engine|encoder' ;; index_lookup) pat='lookup|index' ;; reranker) pat='rerank' ;; *) pat="$owner" ;;
  esac
  # Look for the owner's name in the paragraph that states the time per step, so that the sentence listing all four
  # steps of the pipeline ("tokenizer, embedder, index lookup and reranker") cannot satisfy the check for any owner.
  para="$(printf '%s\n' "$sec" | awk '/^Time per step/ {on = 1; buf = ""} on && /^[[:space:]]*$/ {on = 0} on {buf = buf $0 "\n"} END {printf "%s", buf}')"
  [[ -n "$para" ]] || para="$sec"
  printf '%s\n' "$para" | grep -Eiq -- "$pat" || fail "the Module 4 section does not name the step that owns the time in your run (the $owner step, $(awk -F, -v o="$owner" '$1 == o {print $4 * 100 "%"}' "$NV_LAB/results/m4/steps.csv") of the four steps)"
fi
has 'rebuild' || fail "the Module 4 section does not state the rebuild rule (when the engine must be built again)"
pass
