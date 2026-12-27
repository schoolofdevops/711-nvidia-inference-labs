#!/usr/bin/env bash
# ownership.sh: write the cost-of-ownership worksheet of module 9 from the measurements you recorded, and print it.
#
#   scripts/ownership.sh [--out decision/ownership.md]
#
# Every row cites the file it was read from. A row whose file is missing says "not measured" and names the file, so the table
# never holds a number nobody measured. Read the table, then change the "Owner" cells to the people on your team.
#   Version coupling   decision/upgrade-drill.md (outcome) and results/m9/drill-new.json
#   Answer drift       results/m9/answer-old.json against answer-new.json: the largest difference in the classifier's answers
#   Rollback           results/m9/drill-rollback.json against drill-old.json: cases passed, same pins_sha or not
#   Engineering time   started_at of drill-old.json to drill-rollback.json: the minutes the drill took on this machine
#   Serving cost       results/m5/comparison.json (verdict) and results/m8/goodput.json (GPU-hours, planner against fixed pool)
#   Licences and NIM   not measured in this course: a question for the engineering manager
# Exit codes: 0 written, 2 bad arguments, jq missing, or no drill result yet (run the upgrade drill first).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
cd "$NV_LAB" || exit 2
out=decision/ownership.md
while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) [[ $# -ge 2 ]] || exit 2; out="$2"; shift 2 ;;
    *) echo "usage: scripts/ownership.sh [--out decision/ownership.md]" >&2; exit 2 ;;
  esac
done
command -v jq > /dev/null 2>&1 || { echo "jq is not installed" >&2; exit 2; }
R=results/m9
ls "$R"/drill-*.json > /dev/null 2>&1 || { echo "no results/m9/drill-*.json: run the upgrade drill first (scripts/upgrade-drill.sh run old)" >&2; exit 2; }

missing() { echo "not measured: $1 is missing"; }
fmv() { awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } NR > 1' "$1" 2> /dev/null | sed -n "s/^$2: *//p" | head -n 1; }
secs() { # ISO 8601 UTC to seconds since the epoch, GNU or BSD date
  date -u -d "$1" +%s 2> /dev/null || date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s 2> /dev/null
}

# Version coupling
if [[ -f decision/upgrade-drill.md ]]; then
  o="$(fmv decision/upgrade-drill.md outcome)"
  case "$o" in
    changed) vc="outcome: changed. The older release's engine did not load on the newer server and was rebuilt" ;;
    clean) vc="outcome: clean. Nothing had to change between the two releases this time" ;;
    *) vc="outcome not set in decision/upgrade-drill.md" ;;
  esac
  [[ -f $R/drill-new.json ]] && vc="$vc; the newer side then passed $(jq -r '"\(.suite.passed) of \(.suite.cases)"' $R/drill-new.json) cases"
else vc="$(missing decision/upgrade-drill.md)"; fi

# Answer drift
if [[ -f $R/answer-old.json && -f $R/answer-new.json ]]; then
  d="$(jq -n --slurpfile a $R/answer-old.json --slurpfile b $R/answer-new.json \
    '[range(0; ($a[0].outputs[0].data | length)) as $i | (($a[0].outputs[0].data[$i] - $b[0].outputs[0].data[$i]) | fabs)] | max | . * 1000000 | round / 1000000')"
  ad="largest difference in the classifier's answers between the releases: $d"
else
  f=$R/answer-old.json; [[ -f $f ]] && f=$R/answer-new.json; ad="$(missing "$f")"
fi

# Rollback
if [[ -f $R/drill-rollback.json && -f $R/drill-old.json ]]; then
  same="different pins_sha from the older side"
  [[ "$(jq -r .pins_sha $R/drill-rollback.json)" == "$(jq -r .pins_sha $R/drill-old.json)" ]] && same="same pins_sha as the older side"
  rb="$(jq -r '"\(.suite.passed) of \(.suite.cases)"' $R/drill-rollback.json) cases passed after switching back; $same"
else rb="$(missing $R/drill-rollback.json)"; fi

# Engineering time
if [[ -f $R/drill-old.json && -f $R/drill-rollback.json ]]; then
  a="$(secs "$(jq -r .started_at $R/drill-old.json)")"; b="$(secs "$(jq -r .started_at $R/drill-rollback.json)")"
  if [[ -n "$a" && -n "$b" ]]; then et="$(( (b - a) / 60 )) minutes from the first drill run to the rollback run on this machine, once per release"
  else et="the drill files carry no readable started_at"; fi
else et="$(missing $R/drill-rollback.json)"; fi

# Serving cost
sc=""
if [[ -f results/m5/comparison.json ]]; then sc="module 5 verdict $(jq -r '.verdict' results/m5/comparison.json)"; else sc="$(missing results/m5/comparison.json)"; fi
if [[ -f results/m8/goodput.json ]]; then
  sc="$sc; planner $(jq -r '.runs.planner.gpu_hours' results/m8/goodput.json) against fixed pool $(jq -r '.runs.fixed_pool.gpu_hours' results/m8/goodput.json) GPU-hours (replay)"
else sc="$sc; $(missing results/m8/goodput.json)"; fi

mkdir -p "$(dirname "$out")"
{
  echo "# Cost of ownership: what staying or adopting costs"
  echo
  echo "Written by scripts/ownership.sh from the files named in each row. Change the Owner cells to people on your team."
  echo
  echo "| Cost | Read from | What we measured | Owner |"
  echo "|---|---|---|---|"
  echo "| Version coupling | decision/upgrade-drill.md, results/m9/drill-new.json | $vc | platform engineer |"
  echo "| Answer drift | results/m9/answer-old.json, results/m9/answer-new.json | $ad | on-call lead |"
  echo "| Rollback | results/m9/drill-rollback.json, results/m9/drill-old.json | $rb | on-call lead |"
  echo "| Engineering time | started_at of results/m9/drill-old.json and drill-rollback.json | $et | engineering manager |"
  echo "| Serving cost | results/m5/comparison.json, results/m8/goodput.json | $sc | engineering manager |"
  echo "| Licences and NIM | not measured in this course | read the NVIDIA AI Enterprise and NIM terms before production use | engineering manager |"
} > "$out"
cat "$out"
