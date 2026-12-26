#!/usr/bin/env bash
# Tests for scripts/triton-serve.sh, scripts/reference-serve.sh and scripts/build-reference.sh. Docker is a stub that
# records its arguments; a mock server plays the model server's ready address.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/serve-scripts.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }

TMP="$(mktemp -d)"; cleanup() { [[ -n "${MOCK_PID:-}" ]] && kill "$MOCK_PID" 2> /dev/null; rm -rf "$TMP"; }; trap cleanup EXIT

newlab() {
  LAB="$TMP/lab-$1"; rm -rf "$LAB"; mkdir -p "$LAB/scripts" "$LAB/data/triton" "$LAB/data/classifier" "$LAB/models/delay_classifier/1" "$LAB/reference" "$LAB/bin"
  cp "$NV/scripts/triton-serve.sh" "$NV/scripts/reference-serve.sh" "$NV/scripts/build-reference.sh" "$LAB/scripts/"
  cp "$NV/data/triton/cost-model.json" "$LAB/data/triton/"; cp "$NV/reference/Dockerfile" "$LAB/reference/"; echo "# service" > "$LAB/reference/service.py"
  echo '{}' > "$LAB/data/classifier/xgboost.json"; echo '{"xgboost_version":"3.5.0"}' > "$LAB/data/classifier/known_inputs.json"
  echo 'name: "delay_classifier"' > "$LAB/models/delay_classifier/config.pbtxt"; echo '{}' > "$LAB/models/delay_classifier/1/xgboost.json"
  printf 'TRITON_IMAGE=example.test/triton@sha256:aaa\nTRITON_SDK_IMAGE=example.test/sdk@sha256:bbb\n' > "$LAB/pins.env"
  DLOG="$TMP/docker-$1.log"; : > "$DLOG"
  cat > "$LAB/bin/docker" <<EOS
#!/usr/bin/env bash
echo "docker \$*" >> "$DLOG"
case "\$1" in
  info) [[ "\${STUB_DAEMON:-up}" == up ]] ;;
  image) [[ "\${STUB_IMAGE:-yes}" == yes ]] ;;
  network) if [[ "\$2" == inspect ]]; then [[ "\${STUB_NET:-no}" == yes ]]; else exit 0; fi ;;
  build) [[ "\${STUB_BUILD:-ok}" == ok ]] ;;
  logs) echo "I1225 the server log line" ;;
  *) exit 0 ;;
esac
EOS
  chmod +x "$LAB/bin/docker"
}
start_mock() { # a ready address on a free port; sets PORT
  [[ -n "${MOCK_PID:-}" ]] && kill "$MOCK_PID" 2> /dev/null
  echo '{}' > "$TMP/cfg.json"; PORT=$((20000 + RANDOM % 20000))
  python3 "$HERE/support/mock_triton_m3.py" "$PORT" "$TMP/cfg.json" > /dev/null 2>&1 & MOCK_PID=$!
  local i; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do curl -sf -o /dev/null "http://127.0.0.1:$PORT/v2/models/delay_classifier/ready" && return 0; sleep 0.25; done
  echo "mock server did not start"; exit 2
}
run() { # run LAB SCRIPT ARGS...: output in $out, exit code in $rc
  local lab="$1" s="$2"; shift 2
  out="$(cd "$lab" && env -i HOME="$HOME" PATH="$lab/bin:$PATH" NV_LAB="$lab" NV_TRITON_HTTP="127.0.0.1:${PORT:-1}" NV_REFERENCE_HTTP="127.0.0.1:${PORT:-1}" \
          NV_SERVE_WAIT="${NV_SERVE_WAIT:-3}" STUB_DAEMON="${STUB_DAEMON:-up}" STUB_IMAGE="${STUB_IMAGE:-yes}" STUB_NET="${STUB_NET:-no}" STUB_BUILD="${STUB_BUILD:-ok}" \
          bash "$lab/scripts/$s" "$@" 2>&1)"; rc=$?
}

# ---- triton-serve.sh -----------------------------------------------------------------------------------------------
newlab t1; start_mock
run "$LAB" triton-serve.sh
eq "triton-serve exit" "$rc" 0
eq "triton-serve last line" "$(tail -n 1 <<<"$out")" "PASS triton-serve"
has "triton-serve prints the run line" "$out" '^+ docker run -d --name nv-triton --network nv-net --cpus 4 -p 8000:8000 -p 8001:8001 -p 8002:8002 '
has "triton-serve says the limit" "$out" "under a limit of 4 CPUs"
L="$(cat "$DLOG")"
has "removes the old servers first" "$L" "^docker rm -f nv-triton nv-reference nv-pa$"
has "creates the network" "$L" "^docker network create nv-net$"
has "runs the pinned server image" "$L" "^docker run -d --name nv-triton --network nv-net --cpus 4 -p 8000:8000 -p 8001:8001 -p 8002:8002 -v $LAB/models:/models example.test/triton@sha256:aaa tritonserver "
has "explicit mode, one model" "$L" "tritonserver --model-repository=/models --model-control-mode=explicit --load-model=delay_classifier --exit-on-error=false$"
# the network exists: it is not created again
newlab t2; start_mock; STUB_NET=yes run "$LAB" triton-serve.sh; eq "network exists: exit" "$rc" 0
if grep -q "network create" "$DLOG"; then bad "network exists: created again"; else ok; fi
# the model never answers: the log is shown and the exit is 1
newlab t3; MOCK_PID_SAVE="$MOCK_PID"; kill "$MOCK_PID" 2> /dev/null; MOCK_PID=""; PORT=1; NV_SERVE_WAIT=2 run "$LAB" triton-serve.sh
eq "no answer: exit" "$rc" 1
has "no answer: reason" "$out" "^FAIL triton-serve: delay_classifier is not ready after 2s"
has "no answer: shows the log" "$out" "the server log line"
# missing pieces
newlab t4; start_mock; rm "$LAB/models/delay_classifier/config.pbtxt"; run "$LAB" triton-serve.sh
eq "no config: exit" "$rc" 2; has "no config: reason" "$out" "^SKIP triton-serve: models/delay_classifier/config.pbtxt is missing; finish module 2 or run scripts/restore.sh m2 --solution"
newlab t5; start_mock; rm "$LAB/models/delay_classifier/1/xgboost.json"; run "$LAB" triton-serve.sh; eq "no model file: exit" "$rc" 2
newlab t6; start_mock; STUB_DAEMON=down run "$LAB" triton-serve.sh; eq "no daemon: exit" "$rc" 2; has "no daemon: reason" "$out" "^SKIP triton-serve: the Docker daemon does not answer"
newlab t7; start_mock; echo "TRITON_SDK_IMAGE=x" > "$LAB/pins.env"; run "$LAB" triton-serve.sh; eq "no server image pinned: exit" "$rc" 2
newlab t8; start_mock; jq '.server_cpus = 2' "$LAB/data/triton/cost-model.json" > "$TMP/cm.json" && mv "$TMP/cm.json" "$LAB/data/triton/cost-model.json"
run "$LAB" triton-serve.sh; has "the CPU limit comes from the cost model" "$(cat "$DLOG")" "--cpus 2 "

# ---- reference-serve.sh --------------------------------------------------------------------------------------------
newlab r1; start_mock; run "$LAB" reference-serve.sh
eq "reference-serve exit" "$rc" 0
eq "reference-serve last line" "$(tail -n 1 <<<"$out")" "PASS reference-serve"
L="$(cat "$DLOG")"
has "reference: stops the other servers" "$L" "^docker rm -f nv-triton nv-reference nv-pa$"
has "reference: run line" "$L" "^docker run -d --name nv-reference --network nv-net --cpus 4 -p 8400:8400 -v $LAB/data/classifier:/data:ro nv-reference:lab$"
newlab r2; start_mock; STUB_IMAGE=no run "$LAB" reference-serve.sh
eq "no image: exit" "$rc" 2; has "no image: says how" "$out" "^SKIP reference-serve: the image nv-reference:lab does not exist; run scripts/build-reference.sh first"
newlab r3; kill "$MOCK_PID" 2> /dev/null; MOCK_PID=""; PORT=1; NV_SERVE_WAIT=2 run "$LAB" reference-serve.sh
eq "reference no answer: exit" "$rc" 1; has "reference no answer: reason" "$out" "^FAIL reference-serve: the reference service is not ready after 2s"
newlab r4; rm "$LAB/data/classifier/xgboost.json"; run "$LAB" reference-serve.sh; eq "no model file: exit" "$rc" 2

# ---- build-reference.sh --------------------------------------------------------------------------------------------
newlab b1; run "$LAB" build-reference.sh
eq "build exit" "$rc" 0
eq "build last line" "$(tail -n 1 <<<"$out")" "PASS build-reference"
has "build uses the version of the file that made the model" "$(cat "$DLOG")" '^docker build -t nv-reference:lab --build-arg BASE=example.test/triton@sha256:aaa --build-arg XGBOOST_SPEC=xgboost-cpu==3.5.0 reference$'
newlab b2; echo 'XGBOOST_SPEC=xgboost-cpu==9.9.9' >> "$LAB/pins.env"
out="$(cd "$LAB" && env -i HOME="$HOME" PATH="$LAB/bin:$PATH" NV_LAB="$LAB" bash scripts/build-reference.sh 2>&1)"
has "pins.env wins over the file" "$(cat "$DLOG")" "XGBOOST_SPEC=xgboost-cpu==9.9.9 reference$"
newlab b3; STUB_BUILD=fail run "$LAB" build-reference.sh; eq "build fails: exit" "$rc" 1; has "build fails: reason" "$out" "^FAIL build-reference: docker build failed"
newlab b4; rm "$LAB/reference/service.py"; run "$LAB" build-reference.sh; eq "no service file: exit" "$rc" 2
newlab b5; echo '{}' > "$LAB/data/classifier/known_inputs.json"; run "$LAB" build-reference.sh; eq "no recorded version: exit" "$rc" 2

printf '%s tests, %s failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
