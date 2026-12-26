# Shared by the entry challenge checks. Source it after setting ID and ANSWER (the answer file's name).
# Every check prints exactly one final line and exits 0 (PASS) or 1 (FAIL). Bash 3.2 compatible.
CHECKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENTRY_ANSWERS="${ENTRY_ANSWERS:-$CHECKS_DIR/../answers}"
pass() { echo "PASS $ID"; exit 0; }
fail() { echo "FAIL $ID: $*"; exit 1; }
# lower <text>: the text in lower case
lower() { printf '%s' "$*" | tr '[:upper:]' '[:lower:]'; }
# field <file> <name>: the text of the field "name:" (any case, an optional list dash before it), the rest of its line
# plus the lines under it up to the next "word:" line or heading. Empty when the field is missing.
field() {
  awk -v want="$(lower "$2")" '
    function norm(s) { s = tolower(s); sub(/^[ \t]*[-*]?[ \t]*/, "", s); return s }
    { line = $0 }
    /^#/ { grab = 0 }
    {
      n = norm(line)
      if (match(n, /^[a-z_]+[ \t]*:/)) {
        key = substr(n, 1, RLENGTH); sub(/[ \t]*:$/, "", key)
        grab = (key == want)
        if (grab) { v = line; sub(/^[^:]*:/, "", v); out = v }
        next
      }
      if (grab) out = out " " line
    }
    END { print out }' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}
# need_field <name>: set VALUE to the field of the answer file, or fail when the file, the field or its text is missing
need_field() {
  [[ -f "$FILE" ]] || fail "no answer file answers/$ANSWER; write it from the template in the task's TASK.md"
  VALUE="$(field "$FILE" "$1")"
  [[ -n "$VALUE" ]] || fail "the field \"$1:\" is missing or empty in $ANSWER"
  case "$VALUE" in *'<'*'>'*) fail "the field \"$1:\" still holds the template text in $ANSWER" ;; esac
}
# has <regex> <text>: extended regex, case-insensitive
has() { printf '%s' "$2" | /usr/bin/grep -E -i -q -- "$1"; }
# first_number <text>: the first number in the text, in milliseconds (a value followed by s but not ms is read as seconds)
first_number() {
  printf '%s' "$1" | awk '{
    if (match($0, /[0-9]+([.][0-9]+)?/)) {
      v = substr($0, RSTART, RLENGTH) + 0; rest = tolower(substr($0, RSTART + RLENGTH))
      if (rest ~ /^[ ]*(s|sec|secs|second|seconds)([^a-z]|$)/) v = v * 1000
      printf "%.1f", v
    }
  }'
}
# in_range <value> <low> <high>: success when low <= value <= high (value may be empty: failure)
in_range() { [[ -n "$1" ]] && awk -v v="$1" -v lo="$2" -v hi="$3" 'BEGIN { exit !(v >= lo && v <= hi) }'; }
FILE="$ENTRY_ANSWERS/${ANSWER:-missing}"
