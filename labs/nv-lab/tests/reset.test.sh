#!/usr/bin/env bash
# Tests for scripts/reset.sh. docker and nvidia-smi are stubs; a real listener on a free local port stands in for
# "something else is using a lab port".
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/reset.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
RESET="$HERE/../scripts/reset.sh"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
hasnt() { if grep -q -- "$3" <<<"$2"; then bad "$1: unexpected [$3] in: $2"; else ok; fi; }
exists() { if [[ -e "$2" ]]; then ok; else bad "$1: missing $2"; fi; }
absent() { if [[ -e "$2" ]]; then bad "$1: should not exist: $2"; else ok; fi; }

# fresh: a lab folder with one registered fault, a docker stub with two lab containers and one other container,
# and an nvidia-smi stub with no compute process. The port list points at ports nothing listens on.
fresh() {
  T="$(mktemp -d)"; L="$T/labs"; N="$L/nv-lab"; mkdir -p "$N/models" "$L/m2/faults/f1" "$T/bin"
  printf 'describe=one\nlisted=yes\npick=no\n' > "$L/m2/faults/f1/fault.conf"
  printf '#!/usr/bin/env bash\ntouch "$NV_LAB/applied"\n' > "$L/m2/faults/f1/apply.sh"
  printf '#!/usr/bin/env bash\nrm -f "$NV_LAB/applied"\n' > "$L/m2/faults/f1/revert.sh"
  printf 'nv-triton\nnv-dynamo-frontend\nother-thing\n' > "$T/containers"
  cat > "$T/bin/docker" <<EOF
#!/usr/bin/env bash
[[ -f "$T/docker.down" ]] && { echo "Cannot connect to the Docker daemon" >&2; exit 1; }
case "\$1" in
  ps) grep '^nv-' "$T/containers" || true ;;
  rm) shift; [[ "\$1" == -f ]] && shift; for n in "\$@"; do echo "\$n" >> "$T/removed"; grep -vx "\$n" "$T/containers" > "$T/c2"; mv "$T/c2" "$T/containers"; echo "\$n"; done ;;
  network) case "\$2" in
      inspect) [[ -f "$T/network" ]] ;;
      rm) [[ -f "$T/network.stuck" ]] && exit 1; rm -f "$T/network"; echo "\$3" >> "$T/removed-networks" ;;
      *) exit 9 ;;
    esac ;;
  *) echo "stub docker: unexpected \$*" >&2; exit 9 ;;
esac
EOF
  printf '#!/usr/bin/env bash\ncat "%s/gpu-apps" 2>/dev/null\nexit 0\n' "$T" > "$T/bin/nvidia-smi"
  chmod +x "$T/bin/"*
  PORTS="$(free_port) $(free_port)"
}
free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])'; }
run() { out="$(env -i PATH="$T/bin:/usr/bin:/bin" NV_LAB="$N" NV_LABS="$L" NV_PORTS="${PORTS:-}" NV_PORT_WAIT=1 bash "$RESET" "$@" 2>&1)"; rc=$?; }
command -v python3 > /dev/null || { echo "python3 is needed to run these tests"; exit 2; }

# 1. a clean host: everything passes, exit 0, one verdict line at the end
fresh; run
eq "1 exit" "$rc" 0
has "1 faults" "$out" "^PASS reset-faults"
has "1 containers" "$out" "^PASS reset-containers"
has "1 ports" "$out" "^PASS reset-ports"
has "1 gpu" "$out" "^PASS reset-gpu"
eq "1 verdict is the last line" "$(tail -n 1 <<<"$out")" "reset: CLEAN"

# 2. every container named nv-* is removed, others are left alone
fresh; run
eq "2 nv-triton removed" "$(grep -c '^nv-triton$' "$T/removed")" 1
eq "2 second lab container removed" "$(grep -c '^nv-dynamo-frontend$' "$T/removed")" 1
eq "2 other container untouched" "$(grep -c '^other-thing$' "$T/containers")" 1
has "2 names printed" "$out" "removed container nv-triton"

# 3. faults that are on are switched off (through fault.sh), files are left as they are
fresh; env -i PATH="/usr/bin:/bin" NV_LAB="$N" NV_LABS="$L" bash "$HERE/../scripts/fault.sh" f1 on > /dev/null
exists "3 fault applied" "$N/applied"; echo keep > "$N/models/mine.txt"
run
eq "3 exit" "$rc" 0
absent "3 fault reverted" "$N/applied"; absent "3 marker gone" "$N/.faults/f1.on"
eq "3 files left alone" "$(cat "$N/models/mine.txt")" "keep"
has "3 faults line" "$out" "^PASS reset-faults"
# a hidden fault too
fresh; mkdir -p "$L/m2/faults/h1"; printf 'describe=h\nlisted=no\npick=yes\n' > "$L/m2/faults/h1/fault.conf"
cp "$L/m2/faults/f1/apply.sh" "$L/m2/faults/h1/apply.sh"; cp "$L/m2/faults/f1/revert.sh" "$L/m2/faults/h1/revert.sh"
env -i PATH="/usr/bin:/bin" NV_LAB="$N" NV_LABS="$L" bash "$HERE/../scripts/fault.sh" hidden --seed 0 > /dev/null
exists "3 hidden applied" "$N/applied"; run
absent "3 hidden reverted" "$N/applied"; absent "3 hidden marker gone" "$N/.faults/hidden"

# 4. a lab port held by something that is not a lab container is a failure that names the port
fresh; port="$(free_port)"; python3 -m http.server "$port" --bind 127.0.0.1 > /dev/null 2>&1 & srv=$!
sleep 1; PORTS="$port"; run; kill "$srv" 2> /dev/null; wait "$srv" 2> /dev/null
eq "4 exit" "$rc" 1
has "4 names the port" "$out" "^FAIL reset-ports: .*$port"
eq "4 verdict" "$(tail -n 1 <<<"$out")" "reset: NOT CLEAN (1 problem)"
has "4 containers still reported" "$out" "^PASS reset-containers"

# 5. the GPU: a process still holding it fails; no nvidia-smi skips
fresh; echo "4242" > "$T/gpu-apps"; run
eq "5 exit" "$rc" 1; has "5 gpu fail" "$out" "^FAIL reset-gpu: .*4242"
fresh; rm "$T/bin/nvidia-smi"; run
eq "5 no nvidia-smi exit" "$rc" 0; has "5 skip" "$out" "^SKIP reset-gpu: "

# 6. Docker not answering: faults are still switched off, the rest is a SKIP, and the exit code is 2 (cannot tell)
fresh; env -i PATH="/usr/bin:/bin" NV_LAB="$N" NV_LABS="$L" bash "$HERE/../scripts/fault.sh" f1 on > /dev/null; touch "$T/docker.down"; run
eq "6 exit" "$rc" 2; absent "6 fault still reverted" "$N/applied"
has "6 containers skipped" "$out" "^SKIP reset-containers: "
eq "6 verdict" "$(tail -n 1 <<<"$out")" "reset: UNKNOWN (docker does not answer)"
fresh; rm "$T/bin/docker"; run
eq "6 no docker exit" "$rc" 2; has "6 no docker skip" "$out" "^SKIP reset-containers: "

# 7. it is safe to run twice
fresh; run; run; eq "7 second run exit" "$rc" 0

# 8. the lab network nv-net (module 3 creates it) is removed after the containers; none is not a problem; one that
#    cannot be removed is a failure
fresh; touch "$T/network"; run
eq "8 exit" "$rc" 0; absent "8 network gone" "$T/network"
eq "8 removed by name" "$(cat "$T/removed-networks" 2> /dev/null)" "nv-net"
has "8 network line" "$out" "^PASS reset-network"
fresh; run
eq "8 no network exit" "$rc" 0; has "8 no network still passes" "$out" "^PASS reset-network"
absent "8 nothing removed" "$T/removed-networks"
fresh; touch "$T/network" "$T/network.stuck"; run
eq "8 stuck exit" "$rc" 1; has "8 stuck fails" "$out" "^FAIL reset-network: "

# 9. the default port list includes the reference service of module 3 (8400)
fresh; python3 -m http.server 8400 --bind 127.0.0.1 > /dev/null 2>&1 & srv=$!
sleep 1; PORTS=""; run; kill "$srv" 2> /dev/null; wait "$srv" 2> /dev/null
has "9 port 8400 is checked" "$out" "^FAIL reset-ports: .*8400"

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
