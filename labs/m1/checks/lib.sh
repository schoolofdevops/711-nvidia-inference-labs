# Shared by the module 1 checks. Source it after setting ID.
# Every check prints exactly one final line and exits 0 (PASS), 1 (FAIL) or 2 (SKIP: this host cannot tell).
CHECKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NV_M1="${NV_M1:-$CHECKS_DIR/..}"
NV_LAB="${NV_LAB:-$CHECKS_DIR/../../nv-lab}"
pass() { echo "PASS $ID"; exit 0; }
fail() { echo "FAIL $ID: $*"; exit 1; }
skip() { echo "SKIP $ID: $*"; exit 2; }
need() { command -v "$1" > /dev/null 2>&1 || skip "$1 is not installed"; }
