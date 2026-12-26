#!/usr/bin/env bash
# fault.sh: switch a prepared fault on or off, or let the seed choose one without telling you which.
#
#   scripts/fault.sh <fault> on|off        switch a named fault
#   scripts/fault.sh list                  the faults a lab page names, with module and state
#   scripts/fault.sh status                on or off for each of them, and whether a hidden fault is on
#   scripts/fault.sh hidden --seed <n> [--module mN]    switch on one fault chosen by the seed; its name is not printed
#   scripts/fault.sh hidden off            switch the hidden fault off again
#
# A fault is a switch that swaps a prepared file or stops a process. A module registers its faults as folders
# labs/mN/faults/<fault>/ holding
#   fault.conf   describe=<one line>   listed=yes|no (shown by list and status)   pick=yes|no (eligible for hidden)
#   apply.sh     makes the fault happen; exit 0 done, 2 not possible yet (for example the model does not exist yet)
#   revert.sh    undoes it, and leaves alone anything you have already repaired by hand
# Both scripts run with NV_LAB (the nv-lab folder), NV_LABS (the labs folder), FAULT_DIR (the fault's folder) and
# FAULT_STATE (a folder of its own under nv-lab/.faults/ for backups). Nothing in this file lists a fault, so a
# later module adds one by adding a folder.
#
# Exit codes: 0 done, 1 a fault script failed, 2 bad arguments or the fault cannot be applied yet.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
NV_LABS="${NV_LABS:-$(cd "$NV_LAB/.." && pwd)}"
STATE="$NV_LAB/.faults"

usage() {
  cat >&2 <<'EOF'
usage: scripts/fault.sh <fault> on|off
       scripts/fault.sh list
       scripts/fault.sh status
       scripts/fault.sh hidden --seed <n> [--module mN]
       scripts/fault.sh hidden off
EOF
  exit 2
}

conf_get() { sed -n "s/^$2=//p" "$1/fault.conf" | head -n 1; }

# registered: one line "module/name" for every folder that has a fault.conf, sorted
registered() {
  local c d
  for c in "$NV_LABS"/m*/faults/*/fault.conf; do
    [[ -f "$c" ]] || continue
    d="$(dirname "$c")"
    echo "$(basename "$(dirname "$(dirname "$d")")")/$(basename "$d")"
  done | sort
}
fault_dir() { # fault_dir <name>   prints the folder of the first registered fault with that name
  local e
  for e in $(registered); do
    if [[ "${e#*/}" == "$1" ]]; then echo "$NV_LABS/${e%%/*}/faults/$1"; return 0; fi
  done
  return 1
}
is_on() { [[ -f "$STATE/$1.on" ]]; }

run_script() { # run_script <apply|revert> <name> <dir> <quiet>
  local s="$1" name="$2" d="$3" quiet="$4"
  mkdir -p "$STATE/$name.d"
  if [[ "$quiet" == yes ]]; then
    NV_LAB="$NV_LAB" NV_LABS="$NV_LABS" FAULT_DIR="$d" FAULT_STATE="$STATE/$name.d" bash "$d/$s.sh" > /dev/null 2>&1
  else
    NV_LAB="$NV_LAB" NV_LABS="$NV_LABS" FAULT_DIR="$d" FAULT_STATE="$STATE/$name.d" bash "$d/$s.sh"
  fi
}

switch_on() { # switch_on <name> <quiet>
  local name="$1" quiet="$2" d rc
  d="$(fault_dir "$name")" || { echo "unknown fault: $name (try: scripts/fault.sh list)" >&2; return 2; }
  if is_on "$name"; then [[ "$quiet" == yes ]] || echo "fault $name is already on"; return 0; fi
  run_script apply "$name" "$d" "$quiet"; rc=$?
  if [[ $rc -eq 0 ]]; then
    mkdir -p "$STATE"; : > "$STATE/$name.on"
    [[ "$quiet" == yes ]] || echo "fault $name is on"
    return 0
  fi
  [[ $rc -eq 2 ]] && { echo "fault $name cannot be applied yet (the files it changes are not there)" >&2; return 2; }
  echo "fault $name failed to apply (exit $rc)" >&2; return 1
}
switch_off() { # switch_off <name> <quiet>
  local name="$1" quiet="$2" d rc
  d="$(fault_dir "$name")" || { echo "unknown fault: $name (try: scripts/fault.sh list)" >&2; return 2; }
  if ! is_on "$name"; then [[ "$quiet" == yes ]] || echo "fault $name is already off"; return 0; fi
  run_script revert "$name" "$d" "$quiet"; rc=$?
  if [[ $rc -ne 0 ]]; then echo "fault $name failed to revert (exit $rc)" >&2; return 1; fi
  rm -f "$STATE/$name.on"; rm -rf "$STATE/$name.d"
  [[ "$quiet" == yes ]] || echo "fault $name is off"
  return 0
}

hidden_name() { [[ -f "$STATE/hidden" ]] && cat "$STATE/hidden"; }
hidden_is_on() { local n; n="$(hidden_name)"; [[ -n "$n" ]] && is_on "$n"; }

[[ $# -ge 1 ]] || usage
case "$1" in
  list)
    for e in $(registered); do
      d="$NV_LABS/${e%%/*}/faults/${e#*/}"
      [[ "$(conf_get "$d" listed)" == yes ]] || continue
      st=off; is_on "${e#*/}" && st=on
      printf '%-28s %-4s %-4s %s\n' "${e#*/}" "${e%%/*}" "$st" "$(conf_get "$d" describe)"
    done
    exit 0 ;;
  status)
    for e in $(registered); do
      d="$NV_LABS/${e%%/*}/faults/${e#*/}"
      [[ "$(conf_get "$d" listed)" == yes ]] || continue
      st=off; is_on "${e#*/}" && st=on
      echo "${e#*/}: $st"
    done
    if hidden_is_on; then echo "hidden: on"; else echo "hidden: off"; fi
    exit 0 ;;
  hidden)
    shift
    if [[ "${1:-}" == off ]]; then
      n="$(hidden_name)"
      if [[ -z "$n" ]]; then echo "no hidden fault is on"; exit 0; fi
      switch_off "$n" yes || exit $?
      rm -f "$STATE/hidden"
      echo "the hidden fault is off"
      exit 0
    fi
    seed=""; module=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --seed) [[ $# -ge 2 ]] || usage; seed="$2"; shift 2 ;;
        --module) [[ $# -ge 2 ]] || usage; module="$2"; shift 2 ;;
        *) usage ;;
      esac
    done
    [[ "$seed" =~ ^[0-9]+$ ]] || usage
    if hidden_is_on; then echo "a hidden fault is already on; run: scripts/fault.sh hidden off" >&2; exit 2; fi
    list=""
    for e in $(registered); do
      d="$NV_LABS/${e%%/*}/faults/${e#*/}"
      [[ "$(conf_get "$d" pick)" == yes ]] || continue
      [[ -z "$module" || "${e%%/*}" == "$module" ]] || continue
      list="$list$e"$'\n'
    done
    count="$(printf '%s' "$list" | grep -c .)"
    if [[ "$count" -eq 0 ]]; then echo "no fault is registered for hidden use${module:+ in $module}" >&2; exit 2; fi
    idx=$((seed % count))
    pick="$(printf '%s' "$list" | sed -n "$((idx + 1))p")"
    switch_on "${pick#*/}" yes || exit $?
    mkdir -p "$STATE"; echo "${pick#*/}" > "$STATE/hidden"
    echo "a hidden fault is on (seed $seed). Find it with the tools you have; scripts/fault.sh hidden off or scripts/reset.sh turns it off."
    exit 0 ;;
  *)
    [[ $# -eq 2 ]] || usage
    case "$2" in
      on) switch_on "$1" no; exit $? ;;
      off) switch_off "$1" no; exit $? ;;
      *) usage ;;
    esac ;;
esac
