# Shared by the module 9 checks. Source it after setting ID.
# Every check prints exactly one final line and exits 0 (PASS), 1 (FAIL) or 2 (SKIP: this host cannot tell).
CHECKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NV_LABS="${NV_LABS:-$CHECKS_DIR/../..}"
NV_LAB="${NV_LAB:-$NV_LABS/nv-lab}"
export NV_LAB
pass() { echo "PASS $ID"; exit 0; }
fail() { echo "FAIL $ID: $*"; exit 1; }
skip() { echo "SKIP $ID: $*"; exit 2; }
need() { command -v "$1" > /dev/null 2>&1 || skip "$1 is not installed"; }
# front_matter <file>: the lines between the first two --- lines
front_matter() { awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } NR > 1 { print }' "$1"; }
# fm_value <file> <key>: the value of a top-level key in the front matter
fm_value() { front_matter "$1" | sed -n "s/^$2: *//p" | head -n 1; }
# fm_list <file>: the entries of the measurements list ("  - path")
fm_list() { front_matter "$1" | sed -n 's/^  - *//p'; }
# decision_ok <product>: the record exists, names the product, has a decision from the enum and listed measurements
decision_ok() {
  local product="$1" f="$NV_LAB/decision/$1.md" d
  [[ -f "$f" ]] || fail "no decision/$product.md yet"
  [[ -n "$(front_matter "$f")" ]] || fail "decision/$product.md has no front matter between two --- lines"
  [[ "$(fm_value "$f" product)" == "$product" ]] || fail "the front matter needs the line: product: $product"
  d="$(fm_value "$f" decision)"
  case "$d" in adopt|adopt-in-part|stay) ;; *) fail "decision/$product.md has decision [$d]; it must be adopt, adopt-in-part or stay (pending is not finished)" ;; esac
  [[ -n "$(fm_list "$f")" ]] || fail "decision/$product.md lists no measurements"
}
