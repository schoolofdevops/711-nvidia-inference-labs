#!/usr/bin/env bash
# Tests for scripts/preflight.sh. No Docker and no GPU are needed: docker, nvidia-smi, nvidia-ctk and df are stubs.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/preflight.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PREFLIGHT="$HERE/../scripts/preflight.sh"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
hasnt() { if grep -q -- "$3" <<<"$2"; then bad "$1: unexpected [$3] in: $2"; else ok; fi; }

GIB=$((1024 * 1024 * 1024))

# fresh: a host with everything in place. Each test then removes or changes one thing.
fresh() {
  T="$(mktemp -d)"; mkdir -p "$T/bin" "$T/root"
  cat > "$T/pins.env" <<'EOF'
TRITON_IMAGE=example.test/triton@sha256:aaa
TRITON_SDK_IMAGE=example.test/triton-sdk@sha256:bbb
TENSORRT_IMAGE=example.test/tensorrt@sha256:ccc
VLLM_IMAGE=example.test/vllm@sha256:ddd
TRTLLM_IMAGE=example.test/trtllm@sha256:eee
DYNAMO_FRONTEND_IMAGE=example.test/frontend@sha256:fff
DYNAMO_PLANNER_IMAGE=example.test/planner@sha256:111
DYNAMO_VLLM_IMAGE=example.test/dvllm@sha256:222
DYNAMO_TRTLLM_IMAGE=example.test/dtrtllm@sha256:333
EOF
  grep -o 'example[^ ]*' "$T/pins.env" > "$T/images.present"
  echo "$((64 * GIB))" > "$T/mem"
  echo 580.196.07 > "$T/driver"
  echo 400 > "$T/free_gb"
  cat > "$T/bin/docker" <<EOF
#!/usr/bin/env bash
[[ -f "$T/docker.down" ]] && { echo "Cannot connect to the Docker daemon" >&2; exit 1; }
case "\$1 \$2" in
  "version --format") echo 29.10.2 ;;
  "info --format") case "\$3" in *MemTotal*) cat "$T/mem" ;; *DockerRootDir*) echo "$T/root" ;; esac ;;
  "image inspect") grep -qxF "\$3" "$T/images.present" || { echo "No such image: \$3" >&2; exit 1; }; echo ok ;;
  *) echo "stub docker: unexpected \$*" >&2; exit 9 ;;
esac
EOF
  cat > "$T/bin/nvidia-smi" <<EOF
#!/usr/bin/env bash
cat "$T/driver"
EOF
  printf '#!/usr/bin/env bash\necho "NVIDIA Container Toolkit CLI version 1.20.2"\n' > "$T/bin/nvidia-ctk"
  cat > "$T/bin/df" <<EOF
#!/usr/bin/env bash
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
echo "/dev/stub 999999999 1 \$(( \$(cat "$T/free_gb") * 1024 * 1024 )) 1% /"
EOF
  chmod +x "$T/bin/"*
}
run() { # run <args...>   output in $out, exit code in $rc
  out="$(env -i PATH="$T/bin:/usr/bin:/bin" NV_PINS="$T/pins.env" ${EXTRA:-} bash "$PREFLIGHT" "$@" 2>&1)"; rc=$?
}

# 1. usage errors exit 2 and print no verdict
fresh; run; eq "1 no args exit" "$rc" 2
run --path moon; eq "1 bad path exit" "$rc" 2
hasnt "1 no verdict on usage error" "$out" "^preflight: READY"

# 2. the cpu path on a ready host: GPU requirements are skipped, exit 0
fresh; run --path cpu
eq "2 exit" "$rc" 0
has "2 docker" "$out" "^PASS preflight-docker$"
has "2 driver skipped" "$out" "^SKIP preflight-driver: "
has "2 toolkit skipped" "$out" "^SKIP preflight-toolkit: "
has "2 memory" "$out" "^PASS preflight-memory$"
has "2 disk" "$out" "^PASS preflight-disk$"
has "2 images" "$out" "^PASS preflight-images$"
has "2 key skipped" "$out" "^SKIP preflight-ngc-key: "
has "2 summary" "$out" "^preflight: READY (path cpu)$"
eq "2 summary is the last line" "$(tail -n 1 <<<"$out")" "preflight: READY (path cpu)"

# 3. the cpu path never looks for a GPU, even when nvidia-smi is missing
fresh; rm "$T/bin/nvidia-smi" "$T/bin/nvidia-ctk"; run --path cpu
eq "3 exit" "$rc" 0

# 4. the cpu path needs only the Triton images
fresh; grep triton "$T/pins.env" | cut -d= -f2 > "$T/images.present"; run --path cpu
eq "4 exit" "$rc" 0
has "4 images" "$out" "^PASS preflight-images$"

# 5. a missing image fails and is named by its variable
fresh; grep -v triton-sdk "$T/images.present" > "$T/i2"; mv "$T/i2" "$T/images.present"; run --path cpu
eq "5 exit" "$rc" 1
has "5 names the variable" "$out" "^FAIL preflight-images: .*TRITON_SDK_IMAGE"
has "5 summary" "$out" "^preflight: NOT READY (path cpu, 1 failed)$"

# 6. the one-gpu path on a ready host
fresh; run --path one-gpu
eq "6 exit" "$rc" 0
has "6 driver" "$out" "^PASS preflight-driver$"
has "6 toolkit" "$out" "^PASS preflight-toolkit$"
has "6 summary" "$out" "^preflight: READY (path one-gpu)$"

# 7. one-gpu: an old driver fails with both versions in the reason
fresh; echo 570.86.15 > "$T/driver"; run --path one-gpu
eq "7 exit" "$rc" 1
has "7 reason" "$out" "^FAIL preflight-driver: .*570.86.15.*580"

# 8. one-gpu: no nvidia-smi and no toolkit are two failures
fresh; rm "$T/bin/nvidia-smi" "$T/bin/nvidia-ctk"; run --path one-gpu
eq "8 exit" "$rc" 1
has "8 driver" "$out" "^FAIL preflight-driver: "
has "8 toolkit" "$out" "^FAIL preflight-toolkit: "
has "8 summary" "$out" "^preflight: NOT READY (path one-gpu, 2 failed)$"

# 9. one-gpu needs the engine images too
fresh; grep triton "$T/pins.env" | cut -d= -f2 > "$T/images.present"; run --path one-gpu
eq "9 exit" "$rc" 1
has "9 names an engine image" "$out" "^FAIL preflight-images: .*TRTLLM_IMAGE"

# 10. too little memory fails with the amount found
fresh; echo "$((8 * GIB))" > "$T/mem"; run --path cpu
eq "10 exit" "$rc" 1
has "10 reason" "$out" "^FAIL preflight-memory: .*8 GiB"

# 11. too little free disk fails
fresh; echo 3 > "$T/free_gb"; run --path cpu
eq "11 exit" "$rc" 1
has "11 reason" "$out" "^FAIL preflight-disk: .*3 GB"

# 12. Docker not answering: one failure, and what depends on Docker is skipped, not failed
fresh; touch "$T/docker.down"; run --path cpu
eq "12 exit" "$rc" 1
has "12 docker" "$out" "^FAIL preflight-docker: "
has "12 images skipped" "$out" "^SKIP preflight-images: "
has "12 memory skipped" "$out" "^SKIP preflight-memory: "
has "12 summary" "$out" "^preflight: NOT READY (path cpu, 1 failed)$"

# 13. a set NGC_API_KEY passes and its value is never printed
fresh; EXTRA="NGC_API_KEY=nvapi-do-not-print" run --path cpu; EXTRA=""
has "13 key" "$out" "^PASS preflight-ngc-key$"
hasnt "13 value not printed" "$out" "do-not-print"

# 14. a missing pins file cannot be judged: exit 2
fresh; rm "$T/pins.env"; run --path cpu
eq "14 exit" "$rc" 2

# 15. one-gpu by default needs the images of modules 1 to 5 only: the Dynamo images are not required
fresh; grep -v -E 'frontend|planner|dvllm|dtrtllm' "$T/images.present" > "$T/i2"; mv "$T/i2" "$T/images.present"; run --path one-gpu
eq "15 exit" "$rc" 0
has "15 images" "$out" "^PASS preflight-images$"
has "15 summary" "$out" "^preflight: READY (path one-gpu)$"
run --path one-gpu --through m5
eq "15 through m5 exit" "$rc" 0

# 16. one-gpu --through m6 (to m9) also requires the four Dynamo images, each named by its variable
for m in m6 m7 m8 m9; do
  run --path one-gpu --through $m
  eq "16 $m exit" "$rc" 1
  has "16 $m frontend" "$out" "^FAIL preflight-images: .*DYNAMO_FRONTEND_IMAGE"
  has "16 $m planner" "$out" "^FAIL preflight-images: .*DYNAMO_PLANNER_IMAGE"
  has "16 $m vllm" "$out" "^FAIL preflight-images: .*DYNAMO_VLLM_IMAGE"
  has "16 $m trtllm" "$out" "^FAIL preflight-images: .*DYNAMO_TRTLLM_IMAGE"
  hasnt "16 $m engine image is present" "$out" "FAIL preflight-images: .*[^_]TRTLLM_IMAGE.*DYNAMO"
done
fresh; run --path one-gpu --through m6
eq "16 all pulled exit" "$rc" 0
has "16 all pulled" "$out" "^preflight: READY (path one-gpu)$"

# 17. cpu: --through m5 changes nothing; --through m6 requires the frontend and planner images (the mock-worker labs)
fresh; grep triton "$T/pins.env" | cut -d= -f2 > "$T/images.present"
run --path cpu --through m5
eq "17 m5 exit" "$rc" 0
run --path cpu --through m6
eq "17 m6 exit" "$rc" 1
has "17 m6 frontend" "$out" "^FAIL preflight-images: .*DYNAMO_FRONTEND_IMAGE"
has "17 m6 planner" "$out" "^FAIL preflight-images: .*DYNAMO_PLANNER_IMAGE"
hasnt "17 m6 no gpu-only image" "$out" "DYNAMO_VLLM_IMAGE"
grep -E 'frontend|planner' "$T/pins.env" | cut -d= -f2 >> "$T/images.present"
run --path cpu --through m8
eq "17 m8 with images exit" "$rc" 0

# 18. a bad --through value is a usage error: exit 2, one line, no verdict; --path is still required
fresh
for bad_args in "--path cpu --through m10" "--path cpu --through m0" "--path cpu --through six" "--path cpu --through" "--through m6"; do
  # shellcheck disable=SC2086
  run $bad_args
  eq "18 [$bad_args] exit" "$rc" 2
  eq "18 [$bad_args] one line" "$(wc -l <<<"$out" | tr -d ' ')" 1
  hasnt "18 [$bad_args] no verdict" "$out" "^preflight: "
done

echo "$tests checks, $fails failed"
[[ $fails -eq 0 ]]
