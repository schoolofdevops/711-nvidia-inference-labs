#!/usr/bin/env bash
# Tests for scripts/build-manifest.sh, scripts/engine-check.sh and scripts/rebuild-engine.sh. nvidia-smi and docker are stubs;
# the build logs in tests/support are real trtexec logs of the probe batch (TensorRT 11.5.0, builds b63 and b61).
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/nv-lab/tests/engine-scripts.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }

fresh() {
  T="$(mktemp -d)"; N="$T/nv-lab"; mkdir -p "$N/scripts" "$N/data/search" "$N/models/embedder_onnx/1" "$N/results/m4" "$N/engines" "$T/bin"
  cp "$REAL/scripts/"{build-manifest.sh,engine-check.sh,rebuild-engine.sh} "$N/scripts/"; cp "$REAL/data/search/pipeline.json" "$N/data/search/"
  printf 'TRITON_IMAGE=example.test/triton@sha256:aaa\nTENSORRT_IMAGE=example.test/tensorrt@sha256:bbb\n' > "$N/pins.env"
  echo "prepared onnx bytes" > "$N/models/embedder_onnx/1/model.onnx"; echo "engine bytes" > "$N/engines/embedder_fp32.plan"
  cp "$HERE/support/trtexec-build-b63.log" "$N/results/m4/build.log"
  printf '#!/usr/bin/env bash\ncase "$*" in *compute_cap*) echo "NVIDIA L4, 8.9, 580.196.07" ;; *) echo "NVIDIA L4" ;; esac\n' > "$T/bin/nvidia-smi"; chmod +x "$T/bin/nvidia-smi"
  ln -s "$(command -v jq)" "$T/bin/jq"
}
sh_() { out="$(cd "$N" && env -i HOME="$HOME" PATH="$T/bin:/usr/bin:/bin" NV_LAB="$N" bash "scripts/$1" "${@:2}" 2>&1)"; rc=$?; }

# ---- build-manifest ------------------------------------------------------------------------------------------------
fresh; sh_ build-manifest.sh
eq "bm exit" "$rc" 0; has "bm verdict" "$out" "^PASS build-manifest$"
M="$N/engines/build-manifest.json"
eq "bm built" "$(jq .built "$M")" true
eq "bm tensorrt version" "$(jq -r .tensorrt_version "$M")" "11.5.0"
eq "bm build id" "$(jq -r .trtexec_build "$M")" "b63"
eq "bm seconds" "$(jq .build_seconds "$M")" "5.78006"
eq "bm profile" "$(jq -c .profile "$M")" '{"input_ids":{"min":"1x8","opt":"8x64","max":"32x128"},"attention_mask":{"min":"1x8","opt":"8x64","max":"32x128"}}'
eq "bm gpu" "$(jq -r .gpu "$M")" "NVIDIA L4"; eq "bm capability" "$(jq -r .compute_capability "$M")" "8.9"; eq "bm driver" "$(jq -r .driver "$M")" "580.196.07"
eq "bm builder image from pins" "$(jq -r .builder_image "$M")" "example.test/tensorrt@sha256:bbb"
eq "bm server image from pins" "$(jq -r .server_image "$M")" "example.test/triton@sha256:aaa"
eq "bm onnx hash" "$(jq -r .onnx_sha256 "$M")" "$(shasum -a 256 "$N/models/embedder_onnx/1/model.onnx" | cut -d' ' -f1)"
eq "bm engine bytes" "$(jq .engine_bytes "$M")" "$(wc -c < "$N/engines/embedder_fp32.plan" | tr -d ' ')"
eq "bm recipe" "$(jq -c '[.onnx, .engine, .precision]' "$M")" '["models/embedder_onnx/1/model.onnx","engines/embedder_fp32.plan","fp32"]'
eq "bm pins_sha is a hash" "$(jq -r .pins_sha "$M" | grep -c '^[0-9a-f]\{64\}$')" 1
has "bm prints the build" "$out" "built by : TensorRT 11.5.0 b63"
has "bm prints the gpu" "$out" "built for: NVIDIA L4, compute capability 8.9"
fresh; cp "$HERE/support/trtexec-build-b61.log" "$N/results/m4/build.log"; sh_ build-manifest.sh
eq "bm the older build id" "$(jq -r .trtexec_build "$N/engines/build-manifest.json")" "b61"
fresh; sh_ build-manifest.sh --precision fp16 --out "$N/engines/other.json"; eq "bm another precision and output" "$(jq -r .precision "$N/engines/other.json")" fp16
fresh; head -n 100 "$N/results/m4/build.log" | grep -v PASSED > "$T/l"; mv "$T/l" "$N/results/m4/build.log"; sh_ build-manifest.sh
eq "bm unfinished build exit" "$rc" 1; has "bm unfinished build says so" "$out" "^FAIL build-manifest: the log does not end"
fresh; rm "$N/results/m4/build.log"; sh_ build-manifest.sh; eq "bm no log exit" "$rc" 2; has "bm no log verdict" "$out" "^SKIP build-manifest: there is no build log"
fresh; rm "$N/engines/embedder_fp32.plan"; sh_ build-manifest.sh; eq "bm no engine exit" "$rc" 2; has "bm no engine verdict" "$out" "^SKIP build-manifest: there is no engine file"
fresh; rm "$T/bin/nvidia-smi"; sh_ build-manifest.sh; eq "bm no nvidia-smi exit" "$rc" 2; has "bm no nvidia-smi verdict" "$out" "^SKIP build-manifest: nvidia-smi"
fresh; sed -i.bak '/TENSORRT_IMAGE/d' "$N/pins.env"; sh_ build-manifest.sh; eq "bm no pin exit" "$rc" 2
fresh; sed -i.bak 's/--minShapes[^ ]* //;s/--optShapes[^ ]* //;s/--maxShapes[^ ]* //' "$N/results/m4/build.log"; sh_ build-manifest.sh
eq "bm no profile exit" "$rc" 1; has "bm no profile verdict" "$out" "^FAIL build-manifest: the log's command line has no"

# ---- engine-check --------------------------------------------------------------------------------------------------
built() { fresh; sh_ build-manifest.sh; }
built; sh_ engine-check.sh
eq "ec ok exit" "$rc" 0; has "ec ok verdict" "$out" "^engine OK$"; has "ec says builder" "$out" "^ok builder: TensorRT 11.5.0 b63"
eq "ec ok lines" "$(printf '%s\n' "$out" | grep -c '^ok ')" 7
built; sh_ engine-check.sh --builder-image example.test/tensorrt@sha256:old
eq "ec other builder exit" "$rc" 1; has "ec other builder reason" "$out" "^differs builder: built by example.test/tensorrt@sha256:bbb, the builder now is example.test/tensorrt@sha256:old"
has "ec other builder verdict" "$out" "^REBUILD: 1 reason(s)$"
built; sh_ engine-check.sh --server-image example.test/triton@sha256:new
eq "ec other server exit" "$rc" 1; has "ec other server reason" "$out" "^differs server: built to load in example.test/triton@sha256:aaa"
built; echo "another model" > "$N/models/embedder_onnx/1/model.onnx"; sh_ engine-check.sh
eq "ec changed onnx exit" "$rc" 1; has "ec changed onnx reason" "$out" "^differs onnx: the model file has changed"
built; printf '#!/usr/bin/env bash\necho "NVIDIA A10G"\n' > "$T/bin/nvidia-smi"; sh_ engine-check.sh
eq "ec other gpu exit" "$rc" 1; has "ec other gpu reason" "$out" "^differs gpu: built for NVIDIA L4, this GPU is NVIDIA A10G"
built; rm "$T/bin/nvidia-smi"; sh_ engine-check.sh
eq "ec no gpu tool still ok" "$rc" 0; has "ec no gpu tool says skipped" "$out" "^skipped gpu"
built; jq '.engine.profile.input_ids.max = "64x256"' "$N/data/search/pipeline.json" > "$T/p" && mv "$T/p" "$N/data/search/pipeline.json"; sh_ engine-check.sh
eq "ec other profile exit" "$rc" 1; has "ec other profile reason" "$out" "^differs profile: the engine has"
built; jq '.engine.precision = "fp16"' "$N/data/search/pipeline.json" > "$T/p" && mv "$T/p" "$N/data/search/pipeline.json"; sh_ engine-check.sh
eq "ec other precision exit" "$rc" 1; has "ec other precision reason" "$out" "^differs precision: the engine is fp32, the pipeline asks for fp16"
built; echo "tampered" > "$N/engines/embedder_fp32.plan"; sh_ engine-check.sh
eq "ec changed engine exit" "$rc" 1; has "ec changed engine reason" "$out" "^differs engine file"
built; rm "$N/engines/embedder_fp32.plan"; sh_ engine-check.sh; eq "ec missing engine exit" "$rc" 1; has "ec missing engine reason" "$out" "^differs engine file: .* missing"
built; sh_ engine-check.sh --builder-image x --server-image y; has "ec two reasons" "$out" "^REBUILD: 2 reason(s)$"
fresh; sh_ engine-check.sh; eq "ec no manifest exit" "$rc" 2; has "ec no manifest says cannot tell" "$out" "^engine-check: cannot tell: there is no manifest"
fresh; echo '{"built": false, "onnx": "x"}' > "$N/engines/build-manifest.json"; sh_ engine-check.sh
eq "ec recipe only exit" "$rc" 2; has "ec recipe only says what to run" "$out" "scripts/rebuild-engine.sh"
built; sh_ engine-check.sh --nonsense; eq "ec bad argument" "$rc" 2

# ---- rebuild-engine ------------------------------------------------------------------------------------------------
recipe() {
  fresh; rm "$N/engines/embedder_fp32.plan"; rm "$N/results/m4/build.log"
  jq -n --slurpfile c "$N/data/search/pipeline.json" '{schema: 1, built: false, onnx: $c[0].engine.onnx, engine: $c[0].engine.plan, precision: $c[0].engine.precision, profile: $c[0].engine.profile}' > "$N/engines/build-manifest.json"
  cat > "$T/bin/docker" <<EOS
#!/usr/bin/env bash
echo "\$*" >> "$T/docker.log"
[[ -f "$T/docker.fail" ]] && { echo "trtexec failed" ; exit 1; }
echo "engine written by the stand-in" > "$N/engines/embedder_fp32.plan"
cp "$HERE/support/trtexec-build-b63.log" /dev/stdout
EOS
  chmod +x "$T/bin/docker"
}
recipe; sh_ rebuild-engine.sh
eq "re exit" "$rc" 0; has "re verdict" "$out" "^PASS rebuild-engine$"
has "re docker gets the image" "$(cat "$T/docker.log")" "run --rm --gpus all -v $N:/w -w /w example.test/tensorrt@sha256:bbb /opt/tensorrt/bin/trtexec"
has "re docker gets the onnx" "$(cat "$T/docker.log")" "--onnx=/w/models/embedder_onnx/1/model.onnx"
has "re docker gets the profile" "$(cat "$T/docker.log")" "--minShapes=input_ids:1x8,attention_mask:1x8 --optShapes=input_ids:8x64,attention_mask:8x64 --maxShapes=input_ids:32x128,attention_mask:32x128 --skipInference"
eq "re manifest is now a build" "$(jq .built "$N/engines/build-manifest.json")" true
eq "re engine copied into the model folder" "$(cmp -s "$N/engines/embedder_fp32.plan" "$N/models/embedder_trt/1/model.plan" && echo same)" same
eq "re log kept" "$([[ -s "$N/results/m4/build.log" ]] && echo yes)" yes
sh_ engine-check.sh; eq "re the rebuilt engine passes the check" "$rc" 0
recipe; touch "$T/docker.fail"; sh_ rebuild-engine.sh; eq "re trtexec failure exit" "$rc" 1; has "re trtexec failure verdict" "$out" "^FAIL rebuild-engine: trtexec exited with 1"
recipe; rm "$N/engines/build-manifest.json"; sh_ rebuild-engine.sh; eq "re no recipe exit" "$rc" 2; has "re no recipe verdict" "$out" "^SKIP rebuild-engine: there is no engines/build-manifest.json"
recipe; jq 'del(.profile)' "$N/engines/build-manifest.json" > "$T/m" && mv "$T/m" "$N/engines/build-manifest.json"; sh_ rebuild-engine.sh; eq "re incomplete recipe exit" "$rc" 2; has "re incomplete recipe says which" "$out" 'recipe field "profile"'
recipe; rm "$N/models/embedder_onnx/1/model.onnx"; sh_ rebuild-engine.sh; eq "re no onnx exit" "$rc" 2; has "re no onnx says what to run" "$out" "prepare-embedder.sh"

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
