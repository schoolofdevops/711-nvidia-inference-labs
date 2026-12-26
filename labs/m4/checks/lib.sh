# Shared by the module 4 checks. Source it after setting ID.
# Every check prints exactly one final line and exits 0 (PASS), 1 (FAIL) or 2 (SKIP: this host cannot tell).
CHECKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NV_LABS="${NV_LABS:-$CHECKS_DIR/../..}"
NV_LAB="${NV_LAB:-$NV_LABS/nv-lab}"
pass() { echo "PASS $ID"; exit 0; }
fail() { echo "FAIL $ID: $*"; exit 1; }
skip() { echo "SKIP $ID: $*"; exit 2; }
need() { command -v "$1" > /dev/null 2>&1 || skip "$1 is not installed"; }
# compact <file>: the file's text with every space, tab and newline removed, so a check does not care how it is laid out
compact() { tr -d ' \t\r\n' < "$1"; }
# tensor <compact text> <name>: the braces of the tensor with that name, for example name:"input__0"data_type:TYPE_FP32dims:[8]
tensor() { printf '%s' "$1" | sed -n "s/.*\\(name:\"$2\"[^}]*\\).*/\\1/p" | head -n 1; }
# envelope <json file>: fail unless the result envelope is complete
envelope() {
  local f="$1" key
  jq -e . "$f" > /dev/null 2>&1 || fail "$f is not JSON"
  for key in origin path gpu pins_sha seed started_at sample_size errors; do
    jq -e "has(\"$key\")" "$f" > /dev/null 2>&1 || fail "$f has no \"$key\" field (the result envelope is incomplete)"
  done
  jq -e '.origin == "learner-run" or .origin == "instructor-trace"' "$f" > /dev/null 2>&1 \
    || fail "$f has origin $(jq -r .origin "$f"); it must be learner-run or instructor-trace"
}
# onegpu <json file>: this module's results are made on the one-gpu path
onegpu() { jq -e '.path == "one-gpu"' "$1" > /dev/null 2>&1 || fail "${1#"$NV_LAB"/} has path $(jq -r .path "$1"), this module's results are made on the one-gpu path"; }
