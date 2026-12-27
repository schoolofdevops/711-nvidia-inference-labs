#!/usr/bin/env bash
# Tests for the Dynamo tools of module 6 (dynamo/local/). No Docker, no GPU: docker is a stub, the frontend is a small fake.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/dynamo-local.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
NV="$(cd "$HERE/.." && pwd)"
LABS="$(cd "$NV/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
hasnt() { if grep -q -- "$3" <<<"$2"; then bad "$1: unexpected [$3] in: $2"; else ok; fi; }
command -v jq > /dev/null && command -v python3 > /dev/null || { echo "jq and python3 are needed"; exit 2; }
export NV_PYTHON=python3
T="$(mktemp -d)"; trap 'kill $(jobs -p) 2> /dev/null; rm -rf "$T"' EXIT

# a copy of nv-lab with the learner's frontend file in place
cp -R "$NV" "$T/nv-lab" 2> /dev/null; rm -rf "$T/nv-lab/dynamo/local/state" "$T/nv-lab/dynamo/local/__pycache__"
cp "$LABS/m6/solution/dynamo/local/frontend.sh" "$T/nv-lab/dynamo/local/frontend.sh"
D="$T/nv-lab/dynamo/local"

# ---- frontend.sh, worker.sh, mock.sh: the docker commands they print ----------------------------------------------------
o="$(NV_DRY_RUN=1 bash "$D/frontend.sh" --router-mode kv 2>&1)"
has "frontend dry run" "$o" "python3 -m dynamo.frontend --http-port 8300 --discovery-backend file --router-mode kv"
has "frontend image" "$o" "dynamo-frontend@sha256"
has "frontend state mount" "$o" "dynamo/local/state:/tmp"
hasnt "frontend no gpu" "$o" "--gpus"
o="$(NV_DRY_RUN=1 bash "$D/frontend.sh" --image vllm 2>&1)"; has "frontend vllm image" "$o" "vllm-runtime@sha256"; has "frontend default round-robin" "$o" "--router-mode round-robin"
o="$(bash "$D/frontend.sh" --print-settings 2>&1)"; has "settings port" "$o" "^port=8300$"; has "settings discovery" "$o" "^discovery_backend=file$"; has "settings mode" "$o" "^router_mode=round-robin$"
o="$(bash "$D/frontend.sh" --bogus 2>&1)"; eq "frontend bad flag exit" "$?" 2
o="$(NV_DRY_RUN=1 bash "$D/worker.sh" vllm 2>&1)"
has "vllm worker" "$o" "python3 -m dynamo.vllm --model Qwen/Qwen2.5-0.5B-Instruct --discovery-backend file"
has "vllm name" "$o" "--served-model-name assistant"
has "vllm context" "$o" "--max-model-len 4096"
has "vllm gpu" "$o" "--gpus all"
has "vllm system port" "$o" "DYN_SYSTEM_PORT=8081"
o="$(NV_DRY_RUN=1 bash "$D/worker.sh" trtllm 2>&1)"
has "trtllm worker" "$o" "python3 -m dynamo.trtllm --model-path Qwen/Qwen2.5-0.5B-Instruct --served-model-name assistant --discovery-backend file --modality text --extra-engine-args /workspace/examples"
has "trtllm image" "$o" "tensorrtllm-runtime@sha256"
o="$(NV_DRY_RUN=1 bash "$D/worker.sh" vllm --slot 2 --gpu 1 2>&1)"; has "slot 2" "$o" "--name nv-dynamo-worker-2"; has "gpu 1" "$o" 'device=1'; has "slot 2 port" "$o" "DYN_SYSTEM_PORT=8082"
bash "$D/worker.sh" 2> /dev/null; eq "worker needs an engine" "$?" 2
o="$(bash "$D/worker.sh" trtllm --print-settings 2>&1)"; has "trtllm settings" "$o" "^served_model_name=assistant$"
o="$(NV_DRY_RUN=1 bash "$D/mock.sh" a 2>&1)"
has "mock a" "$o" "python3 -m dynamo.mocker --model-path Qwen/Qwen2.5-0.5B-Instruct --model-name assistant --discovery-backend file --speedup-ratio 10 --zmq-kv-events-ports 20080"
has "mock image" "$o" "dynamo-planner@sha256"; hasnt "mock no gpu" "$o" "--gpus"
o="$(NV_DRY_RUN=1 bash "$D/mock.sh" b --speedup 1 2>&1)"; has "mock b ports" "$o" "20081"; has "mock b speedup" "$o" "--speedup-ratio 1 "
bash "$D/mock.sh" c 2> /dev/null; eq "mock needs a or b" "$?" 2

# ---- stop.sh with a docker stub ------------------------------------------------------------------------------------------
mkdir -p "$T/bin"
printf '#!/usr/bin/env bash\necho "$@" >> "%s/docker.log"\ncase "$1" in ps) printf "nv-dynamo-frontend\\nnv-dynamo-mock-a\\n" ;; rm) exit 0 ;; run) exit 0 ;; *) exit 1 ;; esac\n' "$T" > "$T/bin/docker"; chmod +x "$T/bin/docker"
mkdir -p "$D/state/dynamo_store_kv/v1/instances"; touch "$D/state/dynamo_store_kv/v1/instances/x"
o="$(PATH="$T/bin:$PATH" NV_DOCKER="$T/bin/docker" bash "$D/stop.sh" all 2>&1)"
has "stop all removes frontend" "$o" "removed nv-dynamo-frontend"; has "stop all removes mock" "$o" "removed nv-dynamo-mock-a"; has "stop all cleans" "$o" "emptied the discovery folder"
eq "state emptied" "$(find "$D/state" -mindepth 1 | wc -l | tr -d ' ')" 0
bash "$D/stop.sh" nothing 2> /dev/null; eq "stop bad arg" "$?" 2

# ---- hops.py on a real slice of the probe's frontend log -------------------------------------------------------------------
RID=f4adc634-278a-4a34-85a0-9470129c1595
o="$(python3 "$D/hops.py" $RID < "$NV/tests/support/dynamo-frontend-sample.log" 2>&1)"; eq "hops found exit" "$?" 0
eq "hops five lines" "$(wc -l <<<"$o" | tr -d ' ')" 5
has "hops received" "$o" "request received"; has "hops selected" "$o" "Selected worker .*worker_id=8107007677456694280"; has "hops ttft" "$o" "ttft_ms=88.36"; has "hops latency" "$o" "latency_ms=208"
o="$(python3 "$D/hops.py" no-such-id < "$NV/tests/support/dynamo-frontend-sample.log" 2>&1)"; eq "hops missing exit" "$?" 1; has "hops missing text" "$o" "no line of the frontend's log"
NV_LAB="$T/nv-lab" python3 "$D/hops.py" $RID --save "$T/out" < "$NV/tests/support/dynamo-frontend-sample.log" > /dev/null
eq "hops saved lines" "$(wc -l < "$T/out/trace-hops.txt" | tr -d ' ')" 5
for k in origin path track workers gpu pins_sha seed started_at sample_size errors; do eq "meta has $k" "$(jq "has(\"$k\")" "$T/out/trace-hops.txt.meta.json")" true; done

# ---- route.py against a fake frontend ------------------------------------------------------------------------------------------
python3 "$NV/tests/support/fake_dynamo.py" 18301 sticky & python3 "$NV/tests/support/fake_dynamo.py" 18302 alternate &
sleep 1
R="python3 $D/route.py"
cd "$T/nv-lab" || exit 1
o="$($R --url http://127.0.0.1:18301/v1/chat/completions --router-mode kv --predict same-worker --n 12 --frontend-log "$NV/tests/support/dynamo-frontend-sample.log" --out results/m6/routing.json 2>&1)"; eq "kv run exit" "$?" 0
has "kv run text" "$o" "predicted same-worker, observed same-worker (matched)"
eq "kv observed" "$(jq -r .observed results/m6/routing.json)" same-worker
eq "kv matched" "$(jq -r .matched results/m6/routing.json)" true
eq "kv worker ids" "$(jq '.worker_ids | length' results/m6/routing.json)" 12
eq "kv reported mode" "$(jq -r .router_mode_reported results/m6/routing.json)" kv
eq "kv workers field" "$(jq -r .workers results/m6/routing.json)" mock
eq "prefix id shape" "$(jq -r '.prefix_id | test("^parcel-policy-[0-9a-f]{8}$")' results/m6/routing.json)" true
for k in origin path track workers gpu pins_sha seed started_at sample_size errors prediction observed worker_ids prefix_id; do eq "routing has $k" "$(jq "has(\"$k\")" results/m6/routing.json)" true; done
o="$($R --url http://127.0.0.1:18302/v1/chat/completions --control --router-mode round-robin --n 12 --frontend-log "$NV/tests/support/dynamo-frontend-rr.log" --into results/m6/routing.json 2>&1)"; eq "control exit" "$?" 0
has "control text" "$o" "differs from control: True"
eq "control observed" "$(jq -r .control.observed results/m6/routing.json)" alternate
eq "control file written" "$(test -s results/m6/routing-round-robin.json && echo yes)" yes
eq "same prefix in control" "$(jq -r '.prefix_id == .control.prefix_id' results/m6/routing.json)" true
o="$($R --url http://127.0.0.1:18302/v1/chat/completions --router-mode round-robin --predict same-worker --n 6 --frontend-log "$NV/tests/support/dynamo-frontend-rr.log" --out "$T/wrong.json" 2>&1)"
has "wrong prediction reported" "$o" "did not match"; eq "wrong prediction matched false" "$(jq -r .matched "$T/wrong.json")" false
o="$($R --url http://127.0.0.1:18301/v1/chat/completions --router-mode kv --predict same-worker --n 3 --frontend-log "$NV/tests/support/dynamo-frontend-rr.log" --out "$T/x.json" 2>&1)"; eq "mode mismatch exit" "$?" 1; has "mode mismatch text" "$o" "frontend reports round-robin"
$R --url http://127.0.0.1:18301/v1/chat/completions --router-mode kv --n 3 --out "$T/x.json" > /dev/null 2>&1; eq "no prediction exit" "$?" 2
$R --url http://127.0.0.1:18301/v1/chat/completions --router-mode kv --predict nonsense --n 3 --out "$T/x.json" > /dev/null 2>&1; eq "bad prediction exit" "$?" 2
$R --url http://127.0.0.1:18301/v1/chat/completions --control --router-mode round-robin --n 3 > /dev/null 2>&1; eq "control needs into" "$?" 2
o="$($R --url http://127.0.0.1:1/v1/chat/completions --observe --n 2 --timeout 2 --out "$T/o.json" 2>&1)"; eq "no frontend exit" "$?" 2
o="$($R --url http://127.0.0.1:18302/v1/chat/completions --observe --label loss --n 4 --out "$T/o.json" 2>&1)"; eq "observe exit" "$?" 0; eq "observe has no prediction" "$(jq 'has("prediction")' "$T/o.json")" false
eq "classify mixed" "$(python3 -c "import sys; sys.path.insert(0, '$D'); import route; print(route.classify(['a','a','b','a']))")" mixed
eq "classify alternate" "$(python3 -c "import sys; sys.path.insert(0, '$D'); import route; print(route.classify(['a','b','a','b']))")" alternate

# ---- ask.sh against the fake ----------------------------------------------------------------------------------------------------
o="$(NV_LAB="$T/nv-lab" DYN_PORT=18301 bash "$D/ask.sh" lab-first-1 2>&1)"; eq "ask exit" "$?" 0
has "ask summary" "$o" "request=lab-first-1 http=200 model=assistant worker=1111 tokens=8"
eq "ask saved" "$(jq -r .model "$T/nv-lab/results/m6/lab-first-1.json")" assistant
bash "$D/ask.sh" 2> /dev/null; eq "ask needs an id" "$?" 2

# ---- logs.sh with a docker stub ---------------------------------------------------------------------------------------------------
printf '#!/usr/bin/env bash\nif [[ "$1" == logs ]]; then [[ "$2" == nv-dynamo-frontend ]] || exit 1; cat "%s"; else exit 9; fi\n' "$NV/tests/support/dynamo-frontend-sample.log" > "$T/bin/docker2"; chmod +x "$T/bin/docker2"
o="$(NV_DOCKER="$T/bin/docker2" bash "$D/logs.sh" nv-dynamo-frontend 'Selected worker' 2>&1)"; eq "logs match exit" "$?" 0
has "logs match" "$o" "Selected worker"; if grep -q $'\033' <<<"$o"; then bad "logs left colour codes"; else ok; fi
eq "logs width" "$(NV_DOCKER="$T/bin/docker2" bash "$D/logs.sh" nv-dynamo-frontend 'Selected worker' --width 40 | awk '{ if (length($0) > m) m = length($0) } END { print m }')" 40
NV_DOCKER="$T/bin/docker2" bash "$D/logs.sh" nv-dynamo-frontend 'no such text' > /dev/null 2>&1; eq "logs no match exit" "$?" 1
NV_DOCKER="$T/bin/docker2" bash "$D/logs.sh" other > /dev/null 2>&1; eq "logs no container exit" "$?" 2

echo "dynamo-local: $tests tests, $fails failed"
[[ $fails -eq 0 ]]
