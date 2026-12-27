#!/usr/bin/env bash
# Tests for scripts/upgrade-drill.sh. docker, curl and the helper scripts are stubs; nothing needs a GPU.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/upgrade-drill.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; REAL="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed"; exit 2; }
fresh() {
  T="$(mktemp -d)"; N="$T/nv-lab"; mkdir -p "$N/scripts" "$N/results/m2" "$T/bin"
  cp "$REAL/scripts/upgrade-drill.sh" "$N/scripts/" 2> /dev/null
  printf 'TRITON_IMAGE=ex.test/triton:new\nTENSORRT_IMAGE=ex.test/trt:new\nOTHER=1\n' > "$N/pins.env"
  printf 'TRITON_IMAGE=ex.test/triton:old\nTENSORRT_IMAGE=ex.test/trt:old\n' > "$N/pins.next.env"
  echo '{}' > "$N/results/m2/request-known.json"
  printf '#!/usr/bin/env bash\necho "docker $*" >> "%s/docker.log"\n[[ "$1" == logs ]] && echo "unable to load plan file to auto complete config"\nexit 0\n' "$T" > "$T/bin/docker"
  # curl: the model-ready URLs answer unless $T/notready lists the model; infer writes a canned answer scaled by $T/shift
  cat > "$T/bin/curl" <<'C'
#!/usr/bin/env bash
url="${*: -1}"; for a in "$@"; do [[ "$a" == http* || "$a" == localhost* ]] && url="$a"; done
m="$(sed -E 's#.*/models/([^/]+)/.*#\1#' <<<"$url")"
case "$url" in
  */ready) grep -qx "$m" "$(dirname "$0")/../notready" 2> /dev/null && exit 22; exit 0 ;;
  */infer) echo "{\"outputs\":[{\"data\":[0.25,0.5,$(cat "$(dirname "$0")/../shift" 2> /dev/null || echo 0.75)]}]}" ;;
esac
C
  # known-predictions: a row fails when the answer's last value is 0.9
  cat > "$N/scripts/known-predictions.sh" <<'K'
#!/usr/bin/env bash
while [[ $# -gt 0 ]]; do case "$1" in --answer) a="$2";; --out) o="$2";; esac; shift; done
l="$(jq '.outputs[0].data[2]' "$a")"; m=true; [[ "$l" == 0.9 ]] && m=false
jq -n --argjson m "$m" '{rows:[{match:true},{match:true},{match:$m}]}' > "$o"; [[ "$m" == true ]]
K
  chmod +x "$T/bin/"* "$N/scripts/known-predictions.sh"
  for s in rebuild-engine.sh engine-check.sh; do printf '#!/usr/bin/env bash\necho "%s pins=$NV_PINS"\n' "$s" > "$N/scripts/$s"; chmod +x "$N/scripts/$s"; done
  ln -s "$(command -v jq)" "$T/bin/jq"; for t in sed grep cat date dirname mkdir sort awk tr head wc shasum sha256sum rm mktemp; do p="$(command -v $t)" && ln -sf "$p" "$T/bin/$t" 2> /dev/null; done
}
d() { out="$(cd "$N" && env -i HOME="$HOME" PATH="$T/bin:/bin:/usr/bin" NV_LAB="$N" NV_DRILL_WAIT=2 NV_DRILL_ENGINE_WAIT=1 bash scripts/upgrade-drill.sh "$@" 2>&1)"; rc=$?; }

fresh
d env old; eq "env old rc" "$rc" 0; has "old image" "$out" "triton:old"; has "old tensorrt" "$out" "trt:old"; oldsha="$(grep -o 'pins_sha=[0-9a-f]*' <<<"$out")"
d env new; eq "env new rc" "$rc" 0; has "new image" "$out" "triton:new"; newsha="$(grep -o 'pins_sha=[0-9a-f]*' <<<"$out")"
[[ -n "$oldsha" && "$oldsha" != "$newsha" ]] && ok || bad "pins_sha should differ: [$oldsha] [$newsha]"
d env sideways; eq "bad env rc" "$rc" 2
d build-engine old; eq "build-engine old rc" "$rc" 0; has "uses the old pins" "$out" "pins=.*pins.next.env"
d build-engine new; has "uses the new pins" "$out" "pins=.*pins.env"

d run old; eq "run old rc" "$rc" 0
f="$N/results/m9/drill-old.json"
eq "pins_sha in file" "$(jq -r .pins_sha "$f")" "${oldsha#pins_sha=}"
eq "image in file" "$(jq -r .triton_image "$f")" "ex.test/triton:old"
eq "all cases pass" "$(jq '.suite.passed == .suite.cases and .suite.cases > 0' "$f")" true
eq "verdict is in the enum" "$(jq -r '.comparison.verdict | IN("faster","slower","inconclusive")' "$f")" true
eq "envelope" "$(jq -r '[.origin,.path] | join(",")' "$f")" "learner-run,one-gpu"
has "server stopped" "$(cat "$T/docker.log")" "rm -f nv-triton"

touch "$T/notready"; echo embedder_trt > "$T/notready"
d run new; eq "run new fails when the engine does not load" "$rc" 1
eq "failed id" "$(jq -r '.suite.failed_ids | join(",")' "$N/results/m9/drill-new.json")" "ready:embedder_trt"
eq "classifier cases still pass" "$(jq '.suite.passed' "$N/results/m9/drill-new.json")" 4
rm "$T/notready"; echo 0.75 > "$T/shift"
d run new; eq "run new passes after the fix" "$rc" 0
echo 0.5 > "$T/shift"; d run rollback; eq "rollback rc" "$rc" 0; eq "rollback label" "$(jq -r .env "$N/results/m9/drill-rollback.json")" old
has "rollback rebuilds the engine with the older builder" "$out" "pins=.*pins.next.env"
d compare old new; eq "compare rc" "$rc" 0; has "max diff" "$out" "max abs difference"
d bogus; eq "usage rc" "$rc" 2
rm -rf "$T"
if [[ $fails -eq 0 ]]; then echo "ok - $tests checks passed"; exit 0; fi
echo "$fails of $tests failed"; exit 1
