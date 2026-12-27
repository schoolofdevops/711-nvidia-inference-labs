#!/usr/bin/env bash
# dynamo/local/lib.sh: what the Dynamo start files on one machine have in common. Source it; do not run it.
#
#   dyn_env                     read pins.env and llm/tracks.env, set the paths below
#   dyn_prepare                 make the discovery folder and the model cache writable by the user the containers run as
#   dyn_run <name> <image> <gpus|none> [docker flags] -- <the program and its arguments>
#   dyn_wait_live <port> <seconds>           the frontend answers /live
#   dyn_wait_workers <n> <seconds>           the model is listed and n worker instances are in the discovery folder
#   dyn_wait_unlisted <seconds>              the frontend no longer lists the model (a removed worker's entries expire)
#   dyn_stop <name>...                       remove containers
#   dyn_clean_state                          empty the discovery folder
#
# All four Dynamo images run as user dynamo (uid 1000), not root, so every folder a container writes to must be
# writable by that user. The discovery folder is mounted at /tmp inside each container: with --discovery-backend file the
# frontend and the workers meet in /tmp/dynamo_store_kv, which is dynamo/local/state/dynamo_store_kv here.
# Settings from the shell: NV_DOCKER (default docker), NV_DRY_RUN=1 (print the docker command, change nothing),
# NV_POLL (seconds between checks, default 3). bash 3.2 compatible.

DYN_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$DYN_LIB_DIR/../.." && pwd)}"
NV_DOCKER="${NV_DOCKER:-docker}"
DYN_STATE="${DYN_STATE:-$DYN_LIB_DIR/state}"
DYN_CACHE="${NV_HF_HOME:-$NV_LAB/.cache/hf}"
DYN_PORT=8300

dyn_env() {
  local pins="${NV_PINS:-$NV_LAB/pins.env}"
  [[ -r "$pins" ]] || { echo "cannot read $pins" >&2; exit 2; }
  # shellcheck disable=SC1090
  source "$pins"
  # shellcheck disable=SC1091
  source "$NV_LAB/llm/tracks.env"
}

dyn_strip_ansi() { local esc=$'\033'; sed "s/${esc}\[[0-9;]*m//g"; }

dyn_prepare() {
  mkdir -p "$DYN_STATE" "$DYN_CACHE" || return 1
  chmod 777 "$DYN_STATE" 2> /dev/null
  chmod -R a+rwX "$DYN_CACHE" 2> /dev/null
  # A cache filled by module 5's containers (which run as root) can refuse the change above. Then a root container does it.
  if [[ "${NV_DRY_RUN:-0}" != 1 ]] && [[ -n "$(find "$DYN_CACHE" ! -perm -o=w 2> /dev/null | head -n 1)" ]]; then
    "$NV_DOCKER" run --rm --user 0 --entrypoint bash -v "$DYN_CACHE:/cache" "${DYNAMO_FRONTEND_IMAGE:?pins.env is not loaded}" -c 'chmod -R a+rwX /cache' > /dev/null 2>&1 \
      || echo "warning: could not make $DYN_CACHE writable for the container user (uid 1000); a worker may fail with 'Permission denied'" >&2
  fi
  return 0
}

dyn_run() {
  local name="$1" image="$2" gpus="$3"; shift 3
  local flags=()
  while [[ $# -gt 0 && "$1" != "--" ]]; do flags+=("$1"); shift; done
  [[ "${1:-}" == "--" ]] && shift
  local cmd=("$NV_DOCKER" run -d --name "$name" --network host --ipc host --entrypoint "")
  [[ "$gpus" != none ]] && cmd+=(--gpus "$gpus")
  cmd+=(-v "$DYN_STATE:/tmp" -v "$DYN_CACHE:/home/dynamo/.cache/huggingface" -e HF_HOME=/home/dynamo/.cache/huggingface)
  [[ ${#flags[@]} -gt 0 ]] && cmd+=("${flags[@]}")
  cmd+=("$image" "$@")
  if [[ "${NV_DRY_RUN:-0}" == 1 ]]; then echo "${cmd[*]/#$NV_DOCKER/docker}"; return 0; fi
  dyn_prepare || return 1
  "$NV_DOCKER" rm -f "$name" > /dev/null 2>&1
  "${cmd[@]}" > /dev/null || { echo "docker run failed for $name"; return 1; }
}

dyn_running() { "$NV_DOCKER" inspect -f '{{.State.Running}}' "$1" 2> /dev/null; }

dyn_wait_live() {
  local port="$1" limit="$2" t0=$SECONDS
  while ! curl -fsS -o /dev/null --max-time 3 "http://localhost:$port/live" 2> /dev/null; do
    if [[ "$(dyn_running nv-dynamo-frontend)" != true ]]; then echo "nv-dynamo-frontend is not running"; "$NV_DOCKER" logs --tail 40 nv-dynamo-frontend 2>&1; return 1; fi
    (( SECONDS - t0 >= limit )) && { echo "no answer on port $port after ${limit}s"; return 1; }
    sleep "${NV_POLL:-3}"
  done
  echo "ready after $((SECONDS - t0))s: the frontend answers on port $port"
}

dyn_models_has() { curl -fsS --max-time 5 "http://localhost:$DYN_PORT/v1/models" 2> /dev/null | jq -e --arg m "$1" '.data[]? | select(.id == $m)' > /dev/null 2>&1; }

# Instances of the generate endpoint registered in the discovery folder (one per worker). Names are URL-encoded.
dyn_instance_count() { find "$DYN_STATE/dynamo_store_kv/v1/instances" -type f -name '*backend%2Fgenerate%2F*' 2> /dev/null | wc -l | tr -d ' '; }

# dyn_wait_workers <n> <seconds> [container ...]: n instances registered and the model listed, or one of the containers died
dyn_wait_workers() {
  local want="$1" limit="$2" t0=$SECONDS c; shift 2
  while true; do
    for c in "$@"; do
      if [[ "$(dyn_running "$c")" != true ]]; then echo "$c is not running (it exited $((SECONDS - t0))s after it started)"; "$NV_DOCKER" logs --tail 40 "$c" 2>&1; return 1; fi
    done
    if [[ "$(dyn_instance_count)" -ge "$want" ]] && dyn_models_has assistant; then echo "ready after $((SECONDS - t0))s: $want worker(s) registered, assistant is listed"; return 0; fi
    if (( SECONDS - t0 >= limit )); then
      echo "not ready after ${limit}s: $(dyn_instance_count) instance(s) registered"
      # The model is listed by the frontend: with the workers registered and no frontend on the port, this wait cannot finish.
      [[ "$(dyn_running nv-dynamo-frontend)" == true ]] || echo "nv-dynamo-frontend is not running: start it first (bash dynamo/local/frontend.sh), it is what lists assistant"
      for c in "$@"; do echo "--- last lines of $c"; "$NV_DOCKER" logs --tail 40 "$c" 2>&1; done
      return 1
    fi
    sleep "${NV_POLL:-3}"
  done
}

dyn_wait_unlisted() {
  local limit="$1" t0=$SECONDS
  while dyn_models_has assistant; do
    (( SECONDS - t0 >= limit )) && { echo "the frontend still lists assistant after ${limit}s"; return 1; }
    sleep "${NV_POLL:-2}"
  done
  echo "the frontend stopped listing assistant after $((SECONDS - t0))s"
}

dyn_stop() { local n; for n in "$@"; do "$NV_DOCKER" rm -f "$n" > /dev/null 2>&1 && echo "removed $n"; done; return 0; }

dyn_clean_state() {
  [[ -d "$DYN_STATE" ]] || return 0
  find "$DYN_STATE" -mindepth 1 -delete 2> /dev/null
  if [[ -n "$(find "$DYN_STATE" -mindepth 1 2> /dev/null | head -n 1)" ]]; then
    # files written by the container user (uid 1000) may refuse deletion by another user; the same user removes them
    "$NV_DOCKER" run --rm --entrypoint "" -v "$DYN_STATE:/s" "${DYNAMO_PLANNER_IMAGE:?pins.env is not loaded}" python3 -c \
      "import os, shutil
for n in os.listdir('/s'):
    p = os.path.join('/s', n)
    shutil.rmtree(p, ignore_errors=True) if os.path.isdir(p) and not os.path.islink(p) else os.remove(p)" > /dev/null 2>&1
  fi
  echo "emptied the discovery folder"
}

dyn_print_if_asked() { # dyn_print_if_asked <0|1> name=value ...
  local ask="$1"; shift
  [[ "$ask" == 1 ]] || return 0
  printf '%s\n' "$@"; exit 0
}
