#!/usr/bin/env bash
# reset.sh: return the host to a known idle state between steps and between modules.
#
#   scripts/reset.sh
#
# What it does:
#   1. switches every fault off (scripts/fault.sh), the hidden one included
#   2. removes every container whose name begins with nv- (the lab containers: nv-triton, nv-dynamo-frontend, ...)
#   3. removes the lab's Docker network nv-net, if a module made it
#   4. checks that the lab ports are free (8000 8001 8002 8100 8200 8300 8400) and the GPU holds no process
# What it does not do: it never touches files. Your models, results and decision records stay exactly as they are.
# Use scripts/restore.sh to change files.
#
# One line per requirement (PASS, FAIL or SKIP reset-<what>), then a verdict line: "reset: CLEAN" (exit 0),
# "reset: NOT CLEAN (n problems)" (exit 1) or "reset: UNKNOWN (docker does not answer)" (exit 2).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
export NV_LAB="${NV_LAB:-$(cd "$HERE/.." && pwd)}"
export NV_LABS="${NV_LABS:-$(cd "$NV_LAB/.." && pwd)}"
PORTS="${NV_PORTS:-8000 8001 8002 8100 8200 8300 8400}"
NETWORK="${NV_NETWORK:-nv-net}"
PORT_WAIT="${NV_PORT_WAIT:-5}"
FAULT="$HERE/fault.sh"

failed=0; unknown=0
pass() { echo "PASS reset-$1"; }
fail() { echo "FAIL reset-$1: $2"; failed=$((failed + 1)); }
skip() { echo "SKIP reset-$1: $2"; }

# ---- faults --------------------------------------------------------------------------------------------------------
bad=""
if [[ -f "$NV_LAB/.faults/hidden" ]]; then bash "$FAULT" hidden off > /dev/null 2>&1 || bad="$bad hidden"; fi
for marker in "$NV_LAB"/.faults/*.on; do
  [[ -f "$marker" ]] || continue
  name="$(basename "$marker" .on)"
  bash "$FAULT" "$name" off > /dev/null 2>&1 || bad="$bad $name"
done
if [[ -z "$bad" ]]; then pass faults; else fail faults "could not switch off:$bad"; fi

# ---- containers ----------------------------------------------------------------------------------------------------
docker_ok=0
if ! command -v docker > /dev/null 2>&1; then
  skip containers "the docker command is not installed"; unknown=1
elif ! names="$(docker ps -a --filter 'name=^nv-' --format '{{.Names}}' 2> /dev/null)"; then
  skip containers "the Docker daemon does not answer"; unknown=1
else
  docker_ok=1
  left=""
  for n in $names; do
    if docker rm -f "$n" > /dev/null 2>&1; then echo "reset: removed container $n"; else left="$left $n"; fi
  done
  if [[ -z "$left" ]]; then pass containers; else fail containers "could not remove:$left"; fi
fi

# ---- network: made by the modules that put two lab containers on one Docker network --------------------------------
if [[ $docker_ok -eq 1 ]]; then
  if ! docker network inspect "$NETWORK" > /dev/null 2>&1; then
    pass network
  elif docker network rm "$NETWORK" > /dev/null 2>&1; then
    echo "reset: removed network $NETWORK"; pass network
  else
    fail network "could not remove the Docker network $NETWORK (a container that is not a lab container may be on it)"
  fi
else
  skip network "the Docker daemon does not answer"
fi

# ---- ports: a connection that succeeds means something is still listening ------------------------------------------
in_use() { (exec 3<> "/dev/tcp/127.0.0.1/$1") 2> /dev/null; }
busy=""
for p in $PORTS; do
  waited=0
  while in_use "$p" && [[ $waited -lt $PORT_WAIT ]]; do sleep 1; waited=$((waited + 1)); done
  in_use "$p" && busy="$busy $p"
done
if [[ -z "$busy" ]]; then pass ports; else fail ports "still in use by something that is not a lab container:$busy"; fi

# ---- GPU -----------------------------------------------------------------------------------------------------------
if ! command -v nvidia-smi > /dev/null 2>&1; then
  skip gpu "no nvidia-smi on this host"
else
  pids="$(nvidia-smi --query-compute-apps=pid --format=csv,noheader 2> /dev/null | tr -d ' ' | grep -v '^$' | tr '\n' ' ')"
  if [[ -z "$pids" ]]; then pass gpu; else fail gpu "processes still hold the GPU: ${pids% }"; fi
fi

# ---- verdict -------------------------------------------------------------------------------------------------------
if [[ $failed -gt 0 ]]; then
  [[ $failed -eq 1 ]] && word=problem || word=problems
  echo "reset: NOT CLEAN ($failed $word)"; exit 1
fi
if [[ $unknown -eq 1 ]]; then echo "reset: UNKNOWN (docker does not answer)"; exit 2; fi
echo "reset: CLEAN"
exit 0
