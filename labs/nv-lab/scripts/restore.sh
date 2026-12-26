#!/usr/bin/env bash
# restore.sh: put the files module N owns back at the start of module N, or at its end.
#
#   scripts/restore.sh mN              the files of module N as they are when the module starts
#   scripts/restore.sh mN --solution   the files of module N as they are when the module is finished
#   scripts/restore.sh mN --clean      as above, after emptying results/ and decision/ (the only way to delete them)
#
# A restore point is a plain folder beside this repository's nv-lab folder: ../mN/start/ or ../mN/solution/. It
# mirrors the paths under nv-lab/ (models/..., results/..., decision/...). Git is never used, so it works in a
# clone that holds your own commits.
#
#   - The paths a restore point OWNS are removed from nv-lab/ and replaced by the restore point's copy. A restore
#     point lists them in its OWNS file (one path under nv-lab/ a line; # starts a comment). With no OWNS file it
#     owns every entry one level below its top-level folders, except results/ and decision/.
#   - results/ and decision/ are measurements and records. A file of the restore point is copied there only where
#     the same file is missing, so your own numbers are never overwritten, and a measurement of an earlier module
#     that you do not have is filled from the supplied one.
#   - A NOTE file in the restore point is printed after the restore (for example: a large file that is prepared,
#     not stored).
#
# Exit codes: 0 restored, 1 a copy failed, 2 bad arguments or no restore point for that module yet.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
NV_LABS="${NV_LABS:-$(cd "$NV_LAB/.." && pwd)}"

usage() { echo "usage: scripts/restore.sh mN [--solution] [--clean]" >&2; exit 2; }
die2() { echo "restore: $*" >&2; exit 2; }

mod=""; which="start"; clean=0
for a in "$@"; do
  case "$a" in
    --solution) which="solution" ;;
    --clean) clean=1 ;;
    --*) usage ;;
    *) [[ -z "$mod" ]] && mod="$a" || usage ;;
  esac
done
[[ -n "$mod" ]] || usage
[[ "$mod" =~ ^m[0-9]+$ ]] || usage

dir="$NV_LABS/$mod/$which"
[[ -d "$dir" ]] || die2 "no restore point for $mod $which yet ($dir does not exist)"

# ---- the owned paths -----------------------------------------------------------------------------------------------
owned=""
if [[ -f "$dir/OWNS" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%#*}"
    line="$(echo "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [[ -n "$line" ]] && owned="$owned$line"$'\n'
  done < "$dir/OWNS"
else
  for top in "$dir"/*/; do
    [[ -d "$top" ]] || continue
    name="$(basename "$top")"
    [[ "$name" == results || "$name" == decision ]] && continue
    for entry in "$top"*; do
      [[ -e "$entry" ]] || continue
      owned="$owned$name/$(basename "$entry")"$'\n'
    done
  done
fi

# Refuse a path that could leave nv-lab/ before anything is changed.
while IFS= read -r p; do
  [[ -z "$p" ]] && continue
  case "$p" in
    /*) die2 "OWNS line [$p] is an absolute path; paths are relative to nv-lab/" ;;
    ..|../*|*/..|*/../*) die2 "OWNS line [$p] leaves nv-lab/; refusing to restore" ;;
  esac
done <<EOF
$owned
EOF

# ---- clean: the only way to delete measurements and records --------------------------------------------------------
if [[ $clean -eq 1 ]]; then
  for d in results decision; do
    if [[ -d "$NV_LAB/$d" ]]; then
      find "$NV_LAB/$d" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2> /dev/null
      echo "restore: emptied $d/"
    fi
  done
fi

# ---- replace the owned paths ---------------------------------------------------------------------------------------
replaced=0; failed=0
while IFS= read -r p; do
  [[ -z "$p" ]] && continue
  rm -rf "${NV_LAB:?}/$p"
  if [[ -e "$dir/$p" ]]; then
    mkdir -p "$(dirname "$NV_LAB/$p")"
    if cp -R "$dir/$p" "$NV_LAB/$p"; then echo "restore: $p"; else echo "restore: could not copy $p" >&2; failed=$((failed + 1)); fi
  else
    echo "restore: $p removed (the $which of $mod has none)"
  fi
  replaced=$((replaced + 1))
done <<EOF
$owned
EOF

# ---- fill missing results and records ------------------------------------------------------------------------------
filled=0
for d in results decision; do
  [[ -d "$dir/$d" ]] || continue
  while IFS= read -r f; do
    rel="${f#"$dir"/}"
    if [[ ! -e "$NV_LAB/$rel" ]]; then
      mkdir -p "$(dirname "$NV_LAB/$rel")"
      if cp "$f" "$NV_LAB/$rel"; then echo "restore: $rel (supplied, was missing)"; filled=$((filled + 1)); else failed=$((failed + 1)); fi
    fi
  done < <(find "$dir/$d" -type f | sort)
done

[[ -f "$dir/NOTE" ]] && { echo; cat "$dir/NOTE"; echo; }

if [[ $failed -gt 0 ]]; then echo "restore: $mod $which FAILED ($failed copies failed)"; exit 1; fi
if [[ $replaced -eq 0 && $filled -eq 0 ]]; then
  echo "restore: $mod $which: nothing to replace (this module changes no supplied file)"
  exit 0
fi
echo "restore: $mod $which restored ($replaced paths replaced, $filled supplied result files filled in)"
exit 0
