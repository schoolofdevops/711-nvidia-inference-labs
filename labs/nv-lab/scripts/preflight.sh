#!/usr/bin/env bash
# preflight.sh: is this host ready for the labs of one hardware path?
#
#   scripts/preflight.sh --path cpu        modules 2 and 3, and the mock-worker labs
#   scripts/preflight.sh --path one-gpu    everything a single NVIDIA GPU can run
#   scripts/preflight.sh --path <path> --through m6   also require the Dynamo images (modules 6 to 9)
#
# The image check is scoped by how far you have got. Without --through it covers modules 1 to 5 (the Dynamo images
# are large and only used from module 6 on). With --through m6, m7, m8 or m9 the Dynamo images are required too:
# the frontend and planner images on the cpu path (mock workers), all four on the one-gpu path.
#
# Prints one line per requirement (PASS <id>, FAIL <id>: <reason> or SKIP <id>: <reason>) and then one summary
# line. Exit code: 0 when no requirement failed, 1 when at least one failed, 2 when it could not judge at all
# (bad arguments, no pins file). A SKIP is something the chosen path does not need, or something that could not
# be looked at because an earlier requirement failed; it never changes the exit code.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PINS="${NV_PINS:-$HERE/../pins.env}"

# Thresholds. Provisional: the one-GPU numbers are the course's proposal, to be replaced by what the lab runs measure.
MIN_DRIVER=580
MEM_GIB_CPU=15          # a 16 GB machine reports a little under 16 GiB
MEM_GIB_GPU=30          # a 32 GB machine
FREE_GB_CPU=10          # working room beside the pulled images
FREE_GB_GPU=40          # the same, plus model downloads

IMAGES_CPU="TRITON_IMAGE TRITON_SDK_IMAGE"
IMAGES_GPU="$IMAGES_CPU TENSORRT_IMAGE VLLM_IMAGE TRTLLM_IMAGE"       # modules 1 to 5
IMAGES_DYNAMO_CPU="DYNAMO_FRONTEND_IMAGE DYNAMO_PLANNER_IMAGE"          # added by --through m6 or later, cpu path
IMAGES_DYNAMO_GPU="$IMAGES_DYNAMO_CPU DYNAMO_VLLM_IMAGE DYNAMO_TRTLLM_IMAGE"  # the same on the one-gpu path

usage() { echo "usage: scripts/preflight.sh --path cpu|one-gpu [--through m1|m2|m3|m4|m5|m6|m7|m8|m9]" >&2; exit 2; }
LAB_PATH=""; THROUGH=5
while [[ $# -gt 0 ]]; do
  [[ $# -ge 2 ]] || usage
  case "$1" in
    --path) case "$2" in cpu|one-gpu) LAB_PATH="$2" ;; *) usage ;; esac ;;
    --through) case "$2" in m[1-9]) THROUGH="${2#m}" ;; *) usage ;; esac ;;
    *) usage ;;
  esac
  shift 2
done
[[ -n "$LAB_PATH" ]] || usage
[[ -r "$PINS" ]] || { echo "cannot read the pins file: $PINS" >&2; exit 2; }
# shellcheck disable=SC1090
source "$PINS"

failed=0
pass() { echo "PASS preflight-$1"; }
fail() { echo "FAIL preflight-$1: $2"; failed=$((failed + 1)); }
skip() { echo "SKIP preflight-$1: $2"; }

# ---- Docker --------------------------------------------------------------------------------------------------------
docker_ok=0
if ! command -v docker > /dev/null 2>&1; then
  fail docker "the docker command is not installed"
elif ! docker version --format '{{.Server.Version}}' > /dev/null 2>&1; then
  fail docker "the Docker daemon does not answer; start Docker and try again"
else
  docker_ok=1; pass docker
fi

# ---- NVIDIA driver and container toolkit (one-gpu only) ------------------------------------------------------------
if [[ "$LAB_PATH" == cpu ]]; then
  skip driver "not needed on the cpu path"
  skip toolkit "not needed on the cpu path"
else
  if ! command -v nvidia-smi > /dev/null 2>&1; then
    fail driver "nvidia-smi is not installed; the one-gpu path needs an NVIDIA driver, $MIN_DRIVER or newer"
  else
    driver="$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2> /dev/null | head -n 1 | tr -d ' ')"
    major="${driver%%.*}"
    if [[ "$major" =~ ^[0-9]+$ ]] && [[ "$major" -ge "$MIN_DRIVER" ]]; then pass driver
    else fail driver "driver ${driver:-unknown} found; the labs need $MIN_DRIVER or newer"; fi
  fi
  if command -v nvidia-ctk > /dev/null 2>&1 && nvidia-ctk --version > /dev/null 2>&1; then pass toolkit
  else fail toolkit "nvidia-ctk is not installed; containers cannot reach the GPU without the NVIDIA Container Toolkit"; fi
fi

# ---- memory, disk and images (all read through Docker) -------------------------------------------------------------
if [[ $docker_ok -eq 0 ]]; then
  skip memory "Docker does not answer"
  skip disk "Docker does not answer"
  skip images "Docker does not answer"
else
  need_gib=$MEM_GIB_CPU; need_free=$FREE_GB_CPU; images="$IMAGES_CPU"
  [[ "$LAB_PATH" == one-gpu ]] && { need_gib=$MEM_GIB_GPU; need_free=$FREE_GB_GPU; images="$IMAGES_GPU"; }
  if [[ $THROUGH -ge 6 ]]; then
    if [[ "$LAB_PATH" == one-gpu ]]; then images="$images $IMAGES_DYNAMO_GPU"; else images="$images $IMAGES_DYNAMO_CPU"; fi
  fi

  mem_bytes="$(docker info --format '{{.MemTotal}}' 2> /dev/null)"
  if [[ "$mem_bytes" =~ ^[0-9]+$ ]]; then
    mem_gib=$((mem_bytes / 1024 / 1024 / 1024))
    if [[ $mem_gib -ge $need_gib ]]; then pass memory
    else fail memory "Docker has $mem_gib GiB of memory; the $LAB_PATH path needs $need_gib GiB or more"; fi
  else
    skip memory "Docker did not report its memory"
  fi

  root="$(docker info --format '{{.DockerRootDir}}' 2> /dev/null)"
  if [[ -n "$root" && -d "$root" ]]; then
    free_gb=$(( $(df -Pk "$root" | awk 'NR==2 {print $4}') / 1024 / 1024 ))
    if [[ $free_gb -ge $need_free ]]; then pass disk
    else fail disk "$free_gb GB free where Docker stores images ($root); the $LAB_PATH path needs $need_free GB or more"; fi
  else
    skip disk "Docker keeps its images inside a virtual machine on this host; check the free space in Docker's own settings"
  fi

  missing=""
  for var in $images; do
    ref="${!var:-}"
    if [[ -z "$ref" ]]; then missing="$missing $var(not in pins.env)"
    elif ! docker image inspect "$ref" > /dev/null 2>&1; then missing="$missing $var"; fi
  done
  if [[ -z "$missing" ]]; then pass images
  else fail images "not pulled yet:$missing; pull them with the commands on the Setup page"; fi
fi

# ---- NGC key (optional) --------------------------------------------------------------------------------------------
if [[ -n "${NGC_API_KEY:-}" ]]; then pass ngc-key
else skip ngc-key "NGC_API_KEY is not set; only the optional NIM section of module 9 needs it"; fi

if [[ $failed -eq 0 ]]; then echo "preflight: READY (path $LAB_PATH)"; exit 0; fi
echo "preflight: NOT READY (path $LAB_PATH, $failed failed)"
exit 1
