#!/usr/bin/env bash
# Tests for llm/lib.sh, llm/vllm/{start,stop}.sh, llm/trtllm/stop.sh and the module 5 solution's llm/trtllm/start.sh.
# No Docker, no GPU, no network: docker, curl and nvidia-smi are stubs that record what they were asked.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/llm-start.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/.." && pwd)"
LABS="$(cd "$REAL/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
hasnt() { if grep -q -- "$3" <<<"$2"; then bad "$1: unexpected line matching [$3] in: $2"; else ok; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }

# fresh: a nv-lab folder with the supplied llm files, the module 5 solution's start file, a pins file and stubs.
#   STUB_READY   "yes" (default): curl answers /health and /v1/models; "no": curl always fails
#   STUB_EXIT    "no" (default): the container keeps running; "yes": it has exited
#   STUB_GPU     the MiB nvidia-smi reports (default 0)
fresh() {
  T="$(mktemp -d)"; N="$T/nv-lab"; mkdir -p "$N/llm" "$N/results" "$T/bin" "$T/m5/solution/llm/trtllm"
  cp -R "$REAL/llm/." "$N/llm/"
  [[ -f "$LABS/m5/solution/llm/trtllm/start.sh" ]] && cp "$LABS/m5/solution/llm/trtllm/start.sh" "$N/llm/trtllm/start.sh"
  cat > "$N/pins.env" <<'EOS'
VLLM_IMAGE=example.test/vllm@sha256:aaa
TRTLLM_IMAGE=example.test/trtllm@sha256:bbb
LLM_MODEL=Org/Small-Model
LLM_MODEL_REAL=Org/Real-Model
AIPERF_VERSION=0.0.1
EOS
  ln -s "$(command -v jq)" "$T/bin/jq"
  cat > "$T/bin/docker" <<EOS
#!/usr/bin/env bash
echo "docker \$*" >> "$T/docker.log"
case "\$1" in
  inspect) [[ "\${STUB_EXIT:-no}" == yes ]] && echo false || echo true ;;
  logs) echo "stub server log line 1"; echo "stub server log line 2" ;;
  *) : ;;
esac
exit 0
EOS
  cat > "$T/bin/curl" <<'EOS'
#!/usr/bin/env bash
[[ "${STUB_READY:-yes}" == yes ]] || exit 7
case "$*" in
  */v1/models*) echo '{"object":"list","data":[{"id":"assistant"}]}' ;;
  *) : ;;
esac
exit 0
EOS
  cat > "$T/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
echo "${STUB_GPU:-0}"
EOS
  chmod +x "$T/bin/docker" "$T/bin/curl" "$T/bin/nvidia-smi"
  : > "$T/docker.log"
}
# run <script relative to llm/> [args]   output in $out, exit code in $rc
run() {
  local s="$1"; shift
  out="$(cd "$N" && env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T" NV_LAB="$N" NV_READY_TIMEOUT=6 NV_POLL=1 NV_GPU_WAIT=3 ${EXTRA:-} bash "$N/llm/$s" "$@" 2>&1)"; rc=$?
}

# ---- the prepared vLLM start file --------------------------------------------------------------------------------
fresh; run vllm/start.sh --print-settings
eq "vllm settings exit" "$rc" 0
eq "vllm settings small" "$out" "served_model_name=assistant
model=Org/Small-Model
port=8100
context_limit_tokens=4096
gpu_memory_utilization=0.85"
hasnt "vllm print-settings starts nothing" "$(cat "$T/docker.log")" "run"
fresh; run vllm/start.sh --track real --print-settings
has "vllm real model" "$out" "^model=Org/Real-Model$"
has "vllm real context is the same number as small" "$out" "^context_limit_tokens=4096$"
has "vllm real memory share" "$out" "^gpu_memory_utilization=0.90$"
fresh; EXTRA="NV_LLM_MODEL=Other/Model-FP8" run vllm/start.sh --print-settings
has "model override" "$out" "^model=Other/Model-FP8$"
fresh; EXTRA="NV_EXTRA_SETTING=extra_options_file=x.yaml" run vllm/start.sh --print-settings
has "extra setting line" "$out" "^extra_options_file=x.yaml$"

# the docker command, exactly the form the probe ran
fresh; EXTRA="NV_DRY_RUN=1" run vllm/start.sh
eq "vllm dry-run exit" "$rc" 0
eq "vllm dry-run command" "$out" "docker run -d --name nv-vllm --gpus all --ipc=host -v $N/.cache/hf:/root/.cache/huggingface -p 8100:8100 example.test/vllm@sha256:aaa --model Org/Small-Model --served-model-name assistant --max-model-len 4096 --gpu-memory-utilization 0.85 --port 8100"
fresh; EXTRA="NV_DRY_RUN=1 NV_EXTRA_DOCKER_ARGS=-v/a:/b NV_EXTRA_ARGS=--flag-x" run vllm/start.sh
has "extra docker args come before the image" "$out" "ipc=host -v/a:/b -v $N/.cache/hf.* -p 8100:8100\|-p 8100:8100 -v/a:/b example.test"
has "extra args come last" "$out" "--port 8100 --flag-x$"

# a real start: removes a leftover, runs, waits, reports
fresh; run vllm/start.sh
eq "vllm start exit" "$rc" 0
has "vllm start says ready" "$out" "^ready after [0-9]*s: nv-vllm answers on port 8100$"
has "leftover removed first" "$(sed -n 1p "$T/docker.log")" "^docker rm -f nv-vllm$"
has "then run" "$(grep -c '^docker run -d --name nv-vllm' "$T/docker.log")" "^1$"
[[ -d "$N/.cache/hf" ]] && ok || bad "the Hugging Face cache folder was not made"

# a server that never answers: exit 1 after the limit, the log is shown, the container is removed
fresh; EXTRA="STUB_READY=no NV_READY_TIMEOUT=3" run vllm/start.sh
eq "timeout exit" "$rc" 1
has "timeout message" "$out" "no answer from port 8100 after 3s"
has "timeout shows the server log" "$out" "stub server log line 2"
has "timeout removes the container" "$(tail -n 1 "$T/docker.log")" "^docker rm -f nv-vllm$"
# a container that exited
fresh; EXTRA="STUB_READY=no STUB_EXIT=yes" run vllm/start.sh
eq "exited exit" "$rc" 1
has "exited message" "$out" "nv-vllm is not running"
# bad arguments
fresh; run vllm/start.sh --track huge
eq "bad track exit" "$rc" 2; has "bad track message" "$out" "track must be small or real"
fresh; run vllm/start.sh --nonsense
eq "bad flag exit" "$rc" 2; has "bad flag message" "$out" "usage:"

# ---- the module 5 solution's TensorRT-LLM start file --------------------------------------------------------------
fresh; run trtllm/start.sh --print-settings
eq "trtllm settings exit" "$rc" 0
eq "trtllm settings small" "$out" "served_model_name=assistant
model=Org/Small-Model
port=8200
context_limit_tokens=4096
kv_cache_free_gpu_memory_fraction=0.85
max_batch_size=64
max_num_tokens=8192"
fresh; run trtllm/start.sh --track real --print-settings
has "trtllm real kv fraction" "$out" "^kv_cache_free_gpu_memory_fraction=0.70$"
has "trtllm real batch" "$out" "^max_batch_size=16$"
fresh; EXTRA="NV_DRY_RUN=1" run trtllm/start.sh
eq "trtllm dry-run command" "$out" "docker run -d --name nv-trtllm --gpus all --ipc=host -v $N/.cache/hf:/root/.cache/huggingface -p 8200:8200 --ulimit memlock=-1 --ulimit stack=67108864 example.test/trtllm@sha256:bbb trtllm-serve Org/Small-Model --host 0.0.0.0 --port 8200 --served_model_name assistant --max_seq_len 4096 --max_batch_size 64 --max_num_tokens 8192 --kv_cache_free_gpu_memory_fraction 0.85"
fresh; run trtllm/start.sh
eq "trtllm start exit" "$rc" 0; has "trtllm ready" "$out" "^ready after [0-9]*s: nv-trtllm answers on port 8200$"
# the context limit is the same number on both engines, for both tracks (the comparison is only fair if it is)
for track in small real; do
  fresh
  a="$(cd "$N" && NV_LAB="$N" bash llm/vllm/start.sh --track $track --print-settings | sed -n 's/^context_limit_tokens=//p')"
  b="$(cd "$N" && NV_LAB="$N" bash llm/trtllm/start.sh --track $track --print-settings | sed -n 's/^context_limit_tokens=//p')"
  eq "same context limit on both engines ($track)" "$a" "$b"
done

# ---- stop ---------------------------------------------------------------------------------------------------------
fresh; run vllm/stop.sh
eq "stop exit" "$rc" 0
has "stop removes the container" "$(cat "$T/docker.log")" "^docker rm -f nv-vllm$"
has "stop reports the GPU" "$out" "^GPU free: 0 MiB used$"
fresh; EXTRA="STUB_GPU=5000 NV_GPU_WAIT=2" run trtllm/stop.sh
eq "gpu busy exit" "$rc" 1
has "gpu busy message" "$out" "GPU not free after 2s: 5000 MiB used"
has "trtllm stop removes nv-trtllm" "$(cat "$T/docker.log")" "^docker rm -f nv-trtllm$"
fresh; rm "$T/bin/nvidia-smi"; run vllm/stop.sh
eq "no nvidia-smi exit" "$rc" 0
has "no nvidia-smi message" "$out" "no nvidia-smi on this host: GPU check skipped"

# ---- the model revision is read from the Hugging Face cache -------------------------------------------------------
fresh
mkdir -p "$N/.cache/hf/hub/models--Org--Small-Model/refs"; printf 'abc123def\n' > "$N/.cache/hf/hub/models--Org--Small-Model/refs/main"
out="$(NV_LAB="$N" bash -c "source '$N/llm/lib.sh'; llm_model_revision Org/Small-Model; llm_model_revision Org/Absent")"
eq "revision read" "$out" "abc123def
unknown"

echo "llm-start.test.sh: $tests tests, $fails failed"
[[ $fails -eq 0 ]]
