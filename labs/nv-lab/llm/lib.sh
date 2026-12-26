#!/usr/bin/env bash
# llm/lib.sh: what the start and stop files of the language-model engines have in common. Source it; do not run it.
#
#   llm_init "$@"                      read pins.env and tracks.env, handle --track small|real, --print-settings, --dry-run
#   llm_print_settings_if_asked ...    with --print-settings: print the name=value lines given, then exit 0
#   llm_run <container> <port> <image> [docker flags] -- <the server's own arguments>
#                                      start the container, wait until the server answers, say how long that took
#   llm_stop <container>               remove the container and wait until the GPU is free
#   llm_model_revision <model id>      the revision found in the Hugging Face cache, or "unknown"
#
# One engine holds the GPU at a time: start files remove a leftover container of the same name first, and stop
# files do not return before the GPU is free.
#
# Settings you can change from the shell (every one has a default):
#   NV_LLM_MODEL            use this model instead of the track's (the low-precision runs do)
#   NV_EXTRA_DOCKER_ARGS    more words for `docker run`, before the image (a mounted option file, for example)
#   NV_EXTRA_ARGS           more words for the server, after its own arguments
#   NV_EXTRA_SETTING        a name=value line added to --print-settings
#   NV_READY_TIMEOUT        seconds to wait for the server (default 900)
#   NV_DRY_RUN=1            print the docker command and do nothing
#   NV_DOCKER               the docker program (default docker)
# bash 3.2 compatible.

LLM_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NV_LAB="${NV_LAB:-$(cd "$LLM_LIB_DIR/.." && pwd)}"
NV_DOCKER="${NV_DOCKER:-docker}"

llm_usage() { echo "usage: $(basename "$0") [--track small|real] [--print-settings] [--dry-run]" >&2; exit 2; }

llm_init() {
  LLM_TRACK=small; LLM_PRINT=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --track) [[ $# -ge 2 ]] || llm_usage; LLM_TRACK="$2"; shift 2 ;;
      --print-settings) LLM_PRINT=1; shift ;;
      --dry-run) NV_DRY_RUN=1; shift ;;
      *) llm_usage ;;
    esac
  done
  case "$LLM_TRACK" in small|real) ;; *) echo "track must be small or real, not $LLM_TRACK" >&2; exit 2 ;; esac
  local pins="${NV_PINS:-$NV_LAB/pins.env}"
  [[ -r "$pins" ]] || { echo "cannot read $pins" >&2; exit 2; }
  # shellcheck disable=SC1090
  source "$pins"
  # shellcheck disable=SC1091
  source "$LLM_LIB_DIR/tracks.env"
  if [[ "$LLM_TRACK" == real ]]; then
    LLM_TRACK_MODEL="$LLM_MODEL_REAL"; LLM_CTX="$LLM_CTX_real"; VLLM_MEM="$VLLM_MEM_real"
    TRTLLM_KV="$TRTLLM_KV_real"; TRTLLM_BATCH="$TRTLLM_BATCH_real"; TRTLLM_TOKENS="$TRTLLM_TOKENS_real"
  else
    LLM_TRACK_MODEL="$LLM_MODEL"; LLM_CTX="$LLM_CTX_small"; VLLM_MEM="$VLLM_MEM_small"
    TRTLLM_KV="$TRTLLM_KV_small"; TRTLLM_BATCH="$TRTLLM_BATCH_small"; TRTLLM_TOKENS="$TRTLLM_TOKENS_small"
  fi
  LLM_TRACK_MODEL="${NV_LLM_MODEL:-$LLM_TRACK_MODEL}"
}

llm_print_settings_if_asked() {
  [[ "${LLM_PRINT:-0}" == 1 ]] || return 0
  printf '%s\n' "$@"
  [[ -n "${NV_EXTRA_SETTING:-}" ]] && printf '%s\n' "$NV_EXTRA_SETTING"
  exit 0
}

# llm_wait_ready <container> <port> <seconds>: 0 when the server answers /health and lists the name assistant
llm_wait_ready() {
  local c="$1" port="$2" limit="$3" t0=$SECONDS running
  while true; do
    if curl -fsS -o /dev/null --max-time 5 "http://localhost:$port/health" 2> /dev/null \
       && curl -fsS --max-time 10 "http://localhost:$port/v1/models" 2> /dev/null | jq -e '.data[0].id == "assistant"' > /dev/null 2>&1; then
      echo "ready after $((SECONDS - t0))s: $c answers on port $port"; return 0
    fi
    running="$("$NV_DOCKER" inspect -f '{{.State.Running}}' "$c" 2> /dev/null)"
    if [[ "$running" != "true" ]]; then
      echo "$c is not running (it exited $((SECONDS - t0))s after it started)"; return 1
    fi
    if (( SECONDS - t0 >= limit )); then echo "no answer from port $port after ${limit}s"; return 1; fi
    sleep "${NV_POLL:-3}"
  done
}

llm_run() {
  local name="$1" port="$2" image="$3"; shift 3
  local flags=()
  while [[ $# -gt 0 && "$1" != "--" ]]; do flags+=("$1"); shift; done
  [[ "${1:-}" == "--" ]] && shift
  local hf="$NV_LAB/.cache/hf"
  local cmd=("$NV_DOCKER" run -d --name "$name" --gpus all --ipc=host -v "$hf:/root/.cache/huggingface" -p "$port:$port")
  # shellcheck disable=SC2206
  [[ -n "${NV_EXTRA_DOCKER_ARGS:-}" ]] && cmd+=($NV_EXTRA_DOCKER_ARGS)
  [[ ${#flags[@]} -gt 0 ]] && cmd+=("${flags[@]}")
  cmd+=("$image" "$@")
  # shellcheck disable=SC2206
  [[ -n "${NV_EXTRA_ARGS:-}" ]] && cmd+=($NV_EXTRA_ARGS)
  if [[ "${NV_DRY_RUN:-0}" == 1 ]]; then echo "${cmd[*]/#$NV_DOCKER/docker}"; return 0; fi
  mkdir -p "$hf"
  "$NV_DOCKER" rm -f "$name" > /dev/null 2>&1
  "${cmd[@]}" > /dev/null || { echo "docker run failed"; return 1; }
  if ! llm_wait_ready "$name" "$port" "${NV_READY_TIMEOUT:-900}"; then
    echo "--- last lines of the server log"; "$NV_DOCKER" logs --tail 40 "$name" 2>&1
    "$NV_DOCKER" rm -f "$name" > /dev/null 2>&1
    return 1
  fi
}

llm_stop() {
  local name="$1" limit="${NV_GPU_WAIT:-40}" t0=$SECONDS used
  "$NV_DOCKER" rm -f "$name" > /dev/null 2>&1
  if ! command -v nvidia-smi > /dev/null 2>&1; then echo "no nvidia-smi on this host: GPU check skipped"; return 0; fi
  while true; do
    used="$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2> /dev/null | head -n 1 | tr -d ' ')"
    if [[ -n "$used" && "$used" -lt 600 ]]; then echo "GPU free: $used MiB used"; return 0; fi
    if (( SECONDS - t0 >= limit )); then echo "GPU not free after ${limit}s: ${used:-unknown} MiB used"; return 1; fi
    sleep 1
  done
}

llm_model_revision() {
  local f="${NV_HF_HOME:-$NV_LAB/.cache/hf}/hub/models--$(echo "$1" | sed 's#/#--#g')/refs/main"
  if [[ -s "$f" ]]; then tr -d ' \r\n' < "$f"; echo; else echo unknown; fi
}
