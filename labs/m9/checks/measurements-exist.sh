#!/usr/bin/env bash
# Every measurement the three records list exists and says how it was made (origin and path), in the file or its .meta.json sidecar.
ID=m9-measurements-exist
source "$(dirname "$0")/lib.sh"
need jq
n=0
for p in triton tensorrt-llm dynamo; do
  f="$NV_LAB/decision/$p.md"
  [[ -f "$f" ]] || fail "no decision/$p.md yet"
  while IFS= read -r m; do
    [[ -n "$m" ]] || continue
    [[ -f "$NV_LAB/$m" ]] || fail "decision/$p.md lists $m, which does not exist"
    src=""
    if [[ "$m" == *.json ]] && jq -e 'has("origin") and has("path")' "$NV_LAB/$m" > /dev/null 2>&1; then src="$NV_LAB/$m"
    elif [[ -f "$NV_LAB/$m.meta.json" ]]; then src="$NV_LAB/$m.meta.json"; fi
    [[ -n "$src" ]] || fail "$m carries no origin and path (not in the file, no $m.meta.json)"
    jq -e '(.origin | IN("learner-run","instructor-trace","simulation")) and (.path | IN("cpu","one-gpu","multi-gpu","replay"))' "$src" > /dev/null 2>&1 \
      || fail "$m has an origin or path outside the allowed values"
    n=$((n + 1))
  done < <(fm_list "$f")
done
[[ $n -gt 0 ]] || fail "no measurements listed in any record"
pass
