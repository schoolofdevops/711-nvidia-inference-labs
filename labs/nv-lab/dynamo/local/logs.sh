#!/usr/bin/env bash
# dynamo/local/logs.sh: a container's log without colour codes, optionally only the lines that match.
#
#   bash dynamo/local/logs.sh <container> [<extended regular expression>] [--width N]
#
# Long lines are cut at --width characters (default 220); the log itself is untouched.
set -uo pipefail
NV_DOCKER="${NV_DOCKER:-docker}"
c="${1:-}"; [[ -n "$c" && "$c" != --* ]] || { echo "usage: logs.sh <container> [pattern] [--width N]" >&2; exit 2; }
shift
pat=""; width=220
while [[ $# -gt 0 ]]; do
  case "$1" in
    --width) width="$2"; shift 2 ;;
    *) pat="$1"; shift ;;
  esac
done
esc=$'\033'
out="$("$NV_DOCKER" logs "$c" 2>&1)" || { echo "logs: no container named $c" >&2; exit 2; }
out="$(printf '%s\n' "$out" | sed "s/${esc}\[[0-9;]*m//g")"
if [[ -n "$pat" ]]; then out="$(printf '%s\n' "$out" | grep -E -- "$pat")" || { echo "logs: no line of $c matches: $pat" >&2; exit 1; }; fi
printf '%s\n' "$out" | cut -c1-"$width"
