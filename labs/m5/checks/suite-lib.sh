# suite_ok <engine>: results/m5/suite-<engine>.json is a complete suite result for that engine
suite_ok() {
  local e="$1" f="$NV_LAB/results/m5/suite-$1.json" rel="results/m5/suite-$1.json"
  envelope "$f" one-gpu small learner-run
  [[ "$(jq -r .engine "$f")" == "$e" ]] || fail "$rel is labelled $(jq -r .engine "$f"), expected $e"
  [[ "$(jq '.cases | length' "$f")" -ge 8 ]] || fail "$rel has $(jq '.cases | length' "$f") cases, expected at least 8"
  jq -e '.cases | all(has("id") and (.id | type == "string") and (.pass | type == "boolean"))' "$f" > /dev/null 2>&1 \
    || fail "$rel has a case without an id or without a true/false pass"
}
