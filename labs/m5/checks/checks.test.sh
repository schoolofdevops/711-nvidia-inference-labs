#!/usr/bin/env bash
# Tests for the module 5 check scripts. No server, no GPU: results are built from the supplied tools and the solution's files,
# the paired comparison is built by bench/paired_verdict.py from scripted per-request records, docker is a stub.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/m5/checks/checks.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LABS="$(cd "$HERE/../.." && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
eq()  { if [[ "$2" == "$3" ]]; then ok; else bad "$1: expected [$3] got [$2]"; fi; }
has() { if grep -q -- "$3" <<<"$2"; then ok; else bad "$1: no line matching [$3] in: $2"; fi; }
command -v jq > /dev/null || { echo "jq is needed to run these tests"; exit 2; }
command -v python3 > /dev/null || { echo "python3 is needed to run these tests"; exit 2; }

# build_comparison <dir> <a> <b> <measure> <itl a> <itl b> <ttft a> <ttft b> <origin> <track> <file name>: a comparison file with four blocks
build_comparison() {
  local d="$1" a="$2" b="$3" m="$4" ia="$5" ib="$6" ta="$7" tb="$8" origin="$9" track="${10}" name="${11}" i eng role itl ttft
  mkdir -p "$d/raw"; : > "$d/raw/blocks.jsonl"
  for i in 1 2 3 4; do
    case $i in 1|4) eng="$a"; role=a; itl="$ia"; ttft="$ta" ;; *) eng="$b"; role=b; itl="$ib"; ttft="$tb" ;; esac
    mkdir -p "$d/raw/$i" "$d/raw/$i-w"
    awk -v itl="$itl" -v ttft="$ttft" 'BEGIN { for (i = 0; i < 120; i++) printf "{\"i\":%d,\"ttft_ms\":%s,\"itl_ms\":%s,\"latency_ms\":500,\"output_tokens\":80,\"error\":null}\n", i, ttft, itl }' > "$d/raw/$i/requests.out.jsonl"
    cp "$d/raw/$i/requests.out.jsonl" "$d/raw/$i-w/requests.out.jsonl"
    jq -cn --argjson n "$i" --arg e "$eng" --arg r "$role" --arg dir "$d/raw/$i" --arg wd "$d/raw/$i-w" \
      '{block:$n, engine:$e, role:$r, restarted:($n != 3), start_s:(if $n == 3 then 0 else 90 end), seed:42, dir:$dir, warmup_dir:(if $n == 3 then null else $wd end)}' >> "$d/raw/blocks.jsonl"
  done
  jq -n --arg origin "$origin" --arg track "$track" --arg a "$a" --arg b "$b" --arg m "$m" \
    '{origin:$origin, path:"one-gpu", track:$track, gpu:"NVIDIA L4", pins_sha:"x", seed:42, started_at:"2026-12-25T10:00:00Z", a:$a, b:$b,
      mix:"a", rate:4, duration_s:45, warmup_s:30, measure:$m, min_diff:5, min_samples:100, schedule:"abba", model:"Org/Small", model_revision:"unknown",
      settings_a:{served_model_name:"assistant", port:"8100", context_limit_tokens:"4096"}, settings_b:{served_model_name:"assistant", port:"8200", context_limit_tokens:"4096"},
      unmatched_settings:[{setting:"x"},{setting:"y"},{setting:"z"}]}' > "$d/raw/meta.json"
  python3 "$LABS/nv-lab/bench/paired_verdict.py" build --manifest "$d/raw/blocks.jsonl" --meta "$d/raw/meta.json" --out "$d/$name" > /dev/null
  rm -rf "$d/raw"
}

# fresh: an nv-lab folder at the end of the lab: the solution's start file, the supplied tools, the files the learner leaves.
fresh() {
  T="$(mktemp -d)"; L="$T/labs"; N="$L/nv-lab"; mkdir -p "$N/results/m5" "$N/decision" "$N/llm/trtllm" "$T/bin" "$N/traces/m5/real" "$N/traces/m5/real-fp8"
  cp -R "$LABS/nv-lab/bench" "$N/bench"; rm -rf "$N/bench/__pycache__"
  cp "$LABS/nv-lab/llm/lib.sh" "$LABS/nv-lab/llm/tracks.env" "$N/llm/"; cp -R "$LABS/nv-lab/llm/vllm" "$N/llm/vllm"
  cp "$LABS/m5/solution/llm/trtllm/start.sh" "$LABS/nv-lab/llm/trtllm/stop.sh" "$N/llm/trtllm/"
  cp "$LABS/nv-lab/pins.env" "$N/pins.env"
  ln -s "$(command -v jq)" "$T/bin/jq"
  cp "$LABS/m5/edits/unmatched-settings.json" "$N/results/m5/unmatched-settings.json"
  for e in trtllm vllm; do
    jq -n --arg e "$e" '{origin:"learner-run", path:"one-gpu", track:"small", gpu:"NVIDIA L4", pins_sha:"x", seed:null, started_at:"2026-12-25T10:00:00Z", sample_size:10, errors:0,
      engine:$e, model:"assistant", endpoint:"x", passed:10, total:10,
      cases:[range(0;10) | {id:("case-" + tostring), describe:"d", pass:true, detail:"ok", error:null}]}' > "$N/results/m5/suite-$e.json"
  done
  build_comparison "$N/results/m5" vllm trtllm itl_ms 5 4 20 20 learner-run small comparison.json
  build_comparison "$N/traces/m5/real" vllm trtllm itl_ms 60 60 200 200 instructor-trace real comparison.json
  cp "$N/traces/m5/real/comparison.json" /dev/null
  cp "$LABS/m5/edits/decision-tensorrt-llm.md" "$N/decision/tensorrt-llm.md"
  echo "Verdict: $(jq -r .verdict "$N/results/m5/comparison.json")" >> "$N/decision/tensorrt-llm.md"
  : > "$T/containers"
  printf '#!/usr/bin/env bash\ncase "$1" in ps) cat "%s/containers" ;; *) exit 9 ;; esac\n' "$T" > "$T/bin/docker"; chmod +x "$T/bin/docker"
}
run() { # run <script>   output in $out, exit code in $rc
  out="$(env -i PATH="$T/bin:/usr/bin:/bin" NV_LABS="$L" NV_LAB="$N" NV_PYTHON=python3 bash "$HERE/$1" 2>&1)"; rc=$?
}
okcase() { run "$1"; eq "$2 exit" "$rc" 0; eq "$2 line" "$out" "PASS $3"; }
failcase() { run "$1"; eq "$2 exit" "$rc" 1; has "$2 reason" "$out" "^FAIL $3: .*$4"; }
skipcase() { run "$1"; eq "$2 exit" "$rc" 2; has "$2 reason" "$out" "^SKIP $3: .*$4"; }
mutate() { jq "$1" "$2" > "$T/m.json" && mv "$T/m.json" "$2"; }

# ---- trtllm-start-file ---------------------------------------------------------------------------------------------
fresh; okcase trtllm-start-file.sh "start file ok" m5-trtllm-start-file
fresh; rm "$N/llm/trtllm/start.sh"; failcase trtllm-start-file.sh "start file missing" m5-trtllm-start-file "no llm/trtllm/start.sh yet"
fresh; sed -i.bak 's/trtllm-serve/trtllm-server/g' "$N/llm/trtllm/start.sh"; failcase trtllm-start-file.sh "start file no trtllm-serve" m5-trtllm-start-file "never runs trtllm-serve"
fresh; sed -i.bak 's/served_model_name=assistant/served_model_name=model/' "$N/llm/trtllm/start.sh"; failcase trtllm-start-file.sh "start file wrong name" m5-trtllm-start-file "served name"
fresh; sed -i.bak 's/port=8200/port=8000/' "$N/llm/trtllm/start.sh"; failcase trtllm-start-file.sh "start file wrong port" m5-trtllm-start-file "the port is \[8000\]"
fresh; sed -i.bak 's/context_limit_tokens=\$LLM_CTX/context_limit_tokens=2048/' "$N/llm/trtllm/start.sh"; failcase trtllm-start-file.sh "start file other context" m5-trtllm-start-file "same limit"

# ---- suites --------------------------------------------------------------------------------------------------------
fresh; okcase suite-trtllm.sh "suite trtllm ok" m5-suite-trtllm
fresh; okcase suite-vllm.sh "suite vllm ok" m5-suite-vllm
fresh; rm "$N/results/m5/suite-trtllm.json"; failcase suite-trtllm.sh "suite trtllm missing" m5-suite-trtllm "no results/m5/suite-trtllm.json yet"
fresh; mutate '.engine = "vllm"' "$N/results/m5/suite-trtllm.json"; failcase suite-trtllm.sh "suite wrong label" m5-suite-trtllm "labelled vllm"
fresh; mutate '.cases |= .[0:5]' "$N/results/m5/suite-vllm.json"; failcase suite-vllm.sh "suite five cases" m5-suite-vllm "has 5 cases"
fresh; mutate '.cases[2].pass = "yes"' "$N/results/m5/suite-vllm.json"; failcase suite-vllm.sh "suite pass not boolean" m5-suite-vllm "true/false"
fresh; mutate 'del(.gpu)' "$N/results/m5/suite-vllm.json"; failcase suite-vllm.sh "suite no gpu field" m5-suite-vllm "no \"gpu\" field"
fresh; mutate '.path = "cpu"' "$N/results/m5/suite-vllm.json"; failcase suite-vllm.sh "suite wrong path" m5-suite-vllm "path cpu"
fresh; mutate '.track = "real"' "$N/results/m5/suite-vllm.json"; failcase suite-vllm.sh "suite wrong track" m5-suite-vllm "track real"
fresh; mutate '.origin = "instructor-trace"' "$N/results/m5/suite-vllm.json"; failcase suite-vllm.sh "suite not learner-run" m5-suite-vllm "expected learner-run"
fresh; okcase suite-same-cases.sh "same cases ok" m5-suite-same-cases
fresh; mutate '.cases[3].id = "other"' "$N/results/m5/suite-vllm.json"; failcase suite-same-cases.sh "same cases differ" m5-suite-same-cases "different cases"
fresh; rm "$N/results/m5/suite-vllm.json"; failcase suite-same-cases.sh "same cases one missing" m5-suite-same-cases "no results/m5/suite-vllm.json yet"

# ---- unmatched-settings --------------------------------------------------------------------------------------------
fresh; okcase unmatched-settings.sh "unmatched ok" m5-unmatched-settings
fresh; rm "$N/results/m5/unmatched-settings.json"; failcase unmatched-settings.sh "unmatched missing" m5-unmatched-settings "no results/m5/unmatched-settings.json yet"
fresh; mutate '.[0:2]' "$N/results/m5/unmatched-settings.json"; failcase unmatched-settings.sh "unmatched two" m5-unmatched-settings "2 settings"
fresh; mutate '.[1].why = ""' "$N/results/m5/unmatched-settings.json"; failcase unmatched-settings.sh "unmatched no reason" m5-unmatched-settings "lack a setting name"
fresh; mutate '.[0].vllm = "  "' "$N/results/m5/unmatched-settings.json"; failcase unmatched-settings.sh "unmatched blank value" m5-unmatched-settings "lack a setting name"
fresh; echo '{"a":1}' > "$N/results/m5/unmatched-settings.json"; failcase unmatched-settings.sh "unmatched not a list" m5-unmatched-settings "list of objects"

# ---- comparison ----------------------------------------------------------------------------------------------------
fresh; okcase comparison.sh "comparison ok" m5-comparison
fresh; rm "$N/results/m5/comparison.json"; failcase comparison.sh "comparison missing" m5-comparison "no results/m5/comparison.json yet"
fresh; mutate '.verdict = "better"' "$N/results/m5/comparison.json"; failcase comparison.sh "comparison bad verdict" m5-comparison "faster, slower or inconclusive"
fresh; mutate '.blocks |= .[0:3]' "$N/results/m5/comparison.json"; failcase comparison.sh "comparison three blocks" m5-comparison "3 blocks"
fresh; mutate '.blocks[1].role = "a"' "$N/results/m5/comparison.json"; failcase comparison.sh "comparison order" m5-comparison "order a, b, b, a"
fresh; mutate '.blocks[1].warmup_itl_ms_median = null' "$N/results/m5/comparison.json"; failcase comparison.sh "comparison no warm-up" m5-comparison "no warm-up"
fresh; mutate '.a = "trtllm" | .b = "vllm"' "$N/results/m5/comparison.json"; failcase comparison.sh "comparison swapped engines" m5-comparison "expected vllm with trtllm"
fresh; mutate '.measure = "ttft_ms"' "$N/results/m5/comparison.json"; failcase comparison.sh "comparison measure" m5-comparison "measures ttft_ms"
fresh; mutate '.unmatched_settings = []' "$N/results/m5/comparison.json"; failcase comparison.sh "comparison no unmatched" m5-comparison "fewer than 3 unmatched"
fresh; mutate '.settings_b.context_limit_tokens = "2048"' "$N/results/m5/comparison.json"; failcase comparison.sh "comparison other context" m5-comparison "different context limits"
fresh; mutate '.min_diff = 0' "$N/results/m5/comparison.json"; failcase comparison.sh "comparison min_diff zero" m5-comparison "positive numbers"
fresh; mutate 'del(.warmup_s)' "$N/results/m5/comparison.json"; failcase comparison.sh "comparison no warmup_s" m5-comparison "no \"warmup_s\" field"
fresh; rm "$N/results/m5/comparison.requests.jsonl"; failcase comparison.sh "comparison no requests file" m5-comparison "per-request file"

# ---- verdict-reproducible ------------------------------------------------------------------------------------------
fresh; okcase verdict-reproducible.sh "reproducible ok" m5-verdict-reproducible
fresh; mutate '.verdict = "slower"' "$N/results/m5/comparison.json"; failcase verdict-reproducible.sh "reproducible changed verdict" m5-verdict-reproducible "does not match"
fresh; jq -c 'if .engine == "trtllm" then .itl_ms = 9 else . end' "$N/results/m5/comparison.requests.jsonl" > "$T/r" && mv "$T/r" "$N/results/m5/comparison.requests.jsonl"
failcase verdict-reproducible.sh "reproducible changed requests" m5-verdict-reproducible "does not match"
fresh; rm "$N/results/m5/comparison.json"; failcase verdict-reproducible.sh "reproducible no file" m5-verdict-reproducible "no results/m5/comparison.json yet"

# ---- decision-tensorrt-llm -----------------------------------------------------------------------------------------
fresh; okcase decision-tensorrt-llm.sh "decision ok" m5-decision-tensorrt-llm
fresh; rm "$N/decision/tensorrt-llm.md"; failcase decision-tensorrt-llm.sh "decision missing" m5-decision-tensorrt-llm "no decision/tensorrt-llm.md yet"
fresh; sed -i.bak 's/^product: tensorrt-llm/product: triton/' "$N/decision/tensorrt-llm.md"; failcase decision-tensorrt-llm.sh "decision wrong product" m5-decision-tensorrt-llm "product: tensorrt-llm"
fresh; sed -i.bak 's/^decision: pending/decision: maybe/' "$N/decision/tensorrt-llm.md"; failcase decision-tensorrt-llm.sh "decision bad value" m5-decision-tensorrt-llm "decision: pending"
fresh; sed -i.bak 's/^decision: pending/decision: adopt-in-part/' "$N/decision/tensorrt-llm.md"; okcase decision-tensorrt-llm.sh "decision adopt-in-part" m5-decision-tensorrt-llm
fresh; sed -i.bak 's/^## Module 5.*/## Notes/' "$N/decision/tensorrt-llm.md"; failcase decision-tensorrt-llm.sh "decision no module 5 heading" m5-decision-tensorrt-llm "## Module 5"
fresh; sed -i.bak '/^Verdict: /d' "$N/decision/tensorrt-llm.md"; failcase decision-tensorrt-llm.sh "decision no verdict line" m5-decision-tensorrt-llm "Verdict:"
fresh; sed -i.bak 's/^Verdict: .*/Verdict: slower/' "$N/decision/tensorrt-llm.md"; failcase decision-tensorrt-llm.sh "decision wrong verdict" m5-decision-tensorrt-llm "says slower\|but results"
fresh; sed -i.bak 's#results/m5/suite-vllm.json#results/m5/gone.json#' "$N/decision/tensorrt-llm.md"; failcase decision-tensorrt-llm.sh "decision lists a missing file" m5-decision-tensorrt-llm "does not exist"
fresh; sed -i.bak '/^  - results\/m5\/comparison.json/d' "$N/decision/tensorrt-llm.md"; failcase decision-tensorrt-llm.sh "decision omits the comparison" m5-decision-tensorrt-llm "must list"
fresh; sed -i.bak '1d' "$N/decision/tensorrt-llm.md"; failcase decision-tensorrt-llm.sh "decision no front matter" m5-decision-tensorrt-llm "front matter"

# ---- servers-stopped -----------------------------------------------------------------------------------------------
fresh; okcase servers-stopped.sh "stopped ok" m5-servers-stopped
fresh; echo "nv-trtllm" > "$T/containers"; failcase servers-stopped.sh "trtllm left" m5-servers-stopped "nv-trtllm"
fresh; echo "nv-vllm" > "$T/containers"; failcase servers-stopped.sh "vllm left" m5-servers-stopped "scripts/reset.sh"
fresh; rm "$T/bin/docker"; run servers-stopped.sh; eq "no docker exit" "$rc" 2; has "no docker line" "$out" "^SKIP m5-servers-stopped: docker is not installed"

# ---- optional: real-verdict ----------------------------------------------------------------------------------------
notes() { printf '%s\n' "line one of my own" "line two of my own" "line three of my own" > "$1"; }
fresh; notes "$N/results/m5/real-verdict.md"; okcase real-verdict.sh "real ok" m5-real-verdict
fresh; rm "$N/traces/m5/real/comparison.json"; notes "$N/results/m5/real-verdict.md"; skipcase real-verdict.sh "real no trace" m5-real-verdict "not in this clone"
fresh; failcase real-verdict.sh "real no notes" m5-real-verdict "no results/m5/real-verdict.md"
fresh; printf 'one\n' > "$N/results/m5/real-verdict.md"; failcase real-verdict.sh "real short notes" m5-real-verdict "at least 3 lines"
fresh; printf '%s\n' "Small model: write the verdict from results" "two" "three" > "$N/results/m5/real-verdict.md"; failcase real-verdict.sh "real template left" m5-real-verdict "template"
fresh; notes "$N/results/m5/real-verdict.md"; mutate '.origin = "learner-run"' "$N/traces/m5/real/comparison.json"; failcase real-verdict.sh "real trace origin" m5-real-verdict "expected instructor-trace"
fresh; notes "$N/results/m5/real-verdict.md"; mutate '.verdict = "slower"' "$N/traces/m5/real/comparison.json"; failcase real-verdict.sh "real trace verdict changed" m5-real-verdict "does not match"

# ---- optional: reuse-comparison and speculative-comparison ---------------------------------------------------------
fresh; build_comparison "$N/results/m5" trtllm-noreuse trtllm ttft_ms 5 5 40 20 learner-run small reuse-comparison.json; notes "$N/results/m5/reuse-notes.md"
okcase reuse-comparison.sh "reuse ok" m5-reuse-comparison
rm "$N/results/m5/reuse-notes.md"; failcase reuse-comparison.sh "reuse no notes" m5-reuse-comparison "no results/m5/reuse-notes.md"
printf '%s\n' "Verdict: write it here" "two" > "$N/results/m5/reuse-notes.md"; failcase reuse-comparison.sh "reuse template left" m5-reuse-comparison "template"
notes "$N/results/m5/reuse-notes.md"; mutate '.measure = "itl_ms"' "$N/results/m5/reuse-comparison.json"; failcase reuse-comparison.sh "reuse wrong measure" m5-reuse-comparison "measures itl_ms"
fresh; failcase reuse-comparison.sh "reuse no file" m5-reuse-comparison "no results/m5/reuse-comparison.json yet"
fresh; build_comparison "$N/results/m5" trtllm trtllm-ngram itl_ms 5 4 20 20 learner-run small spec-comparison.json; notes "$N/results/m5/speculative-notes.md"
okcase speculative-comparison.sh "spec ok" m5-speculative-comparison
mutate '.blocks |= .[0:2]' "$N/results/m5/spec-comparison.json"; failcase speculative-comparison.sh "spec only two blocks (server did not start)" m5-speculative-comparison "2 blocks"
fresh; build_comparison "$N/results/m5" trtllm trtllm-ngram itl_ms 5 4 20 20 learner-run small spec-comparison.json; printf 'x\n' > "$N/results/m5/speculative-notes.md"; failcase speculative-comparison.sh "spec short notes" m5-speculative-comparison "at least 2 lines"

# ---- optional: fp8-notes -------------------------------------------------------------------------------------------
fresh; for e in trtllm vllm; do cp "$N/results/m5/suite-$e.json" "$N/traces/m5/real-fp8/suite-$e.json"; done; notes "$N/results/m5/fp8-notes.md"; okcase fp8-notes.sh "fp8 ok" m5-fp8-notes
fresh; notes "$N/results/m5/fp8-notes.md"; skipcase fp8-notes.sh "fp8 no trace" m5-fp8-notes "not in this clone"
fresh; for e in trtllm vllm; do cp "$N/results/m5/suite-$e.json" "$N/traces/m5/real-fp8/suite-$e.json"; done; failcase fp8-notes.sh "fp8 no notes" m5-fp8-notes "no results/m5/fp8-notes.md"
printf '%s\n' "Write one line" "two" "three" > "$N/results/m5/fp8-notes.md"; failcase fp8-notes.sh "fp8 template left" m5-fp8-notes "template"

# ---- the edit files the lab page shows pass their own checks
fresh; cp "$LABS/m5/edits/real-verdict.md" "$N/results/m5/real-verdict.md"; okcase real-verdict.sh "page real-verdict.md passes" m5-real-verdict
fresh; build_comparison "$N/results/m5" trtllm-noreuse trtllm ttft_ms 5 5 40 20 learner-run small reuse-comparison.json; cp "$LABS/m5/edits/reuse-notes.md" "$N/results/m5/reuse-notes.md"; okcase reuse-comparison.sh "page reuse-notes.md passes" m5-reuse-comparison
fresh; for e in trtllm vllm; do cp "$N/results/m5/suite-$e.json" "$N/traces/m5/real-fp8/suite-$e.json"; done; cp "$LABS/m5/edits/fp8-notes.md" "$N/results/m5/fp8-notes.md"; okcase fp8-notes.sh "page fp8-notes.md passes" m5-fp8-notes
fresh; build_comparison "$N/results/m5" trtllm trtllm-ngram itl_ms 5 4 20 20 learner-run small spec-comparison.json; cp "$LABS/m5/edits/speculative-notes.md" "$N/results/m5/speculative-notes.md"; okcase speculative-comparison.sh "page speculative-notes.md passes" m5-speculative-comparison
fresh; cp "$LABS/m5/edits/decision-tensorrt-llm.md" "$N/decision/tensorrt-llm.md"; echo "Verdict: $(jq -r .verdict "$N/results/m5/comparison.json")" >> "$N/decision/tensorrt-llm.md"; okcase decision-tensorrt-llm.sh "page decision record passes" m5-decision-tensorrt-llm
fresh; cp "$LABS/m5/edits/unmatched-settings.json" "$N/results/m5/unmatched-settings.json"; okcase unmatched-settings.sh "page unmatched settings pass" m5-unmatched-settings

# ---- every script prints exactly one final PASS, FAIL or SKIP line and the id its check list names ------------------
for j in checks.json optional.checks.json; do
  [[ -f "$LABS/m5/$j" ]] || continue
  for id in $(jq -r '.checks[].id' "$LABS/m5/$j"); do
    run_cmd="$(jq -r --arg id "$id" '.checks[] | select(.id == $id) | .run' "$LABS/m5/$j")"
    case "$run_cmd" in labs/m5/checks/*.sh) [[ -x "$LABS/m5/checks/$(basename "$run_cmd")" ]] && ok || bad "$id: $run_cmd is not executable" ;; esac
    case "$run_cmd" in labs/m5/checks/*.sh) fresh; run "$(basename "$run_cmd")"; last="$(printf '%s\n' "$out" | tail -n 1)"
      case "$last" in "PASS $id"*|"FAIL $id"*|"SKIP $id"*) ok ;; *) bad "$id: the last line is [$last]" ;; esac ;; esac
  done
done

echo "checks.test.sh: $tests tests, $fails failed"
[[ $fails -eq 0 ]]
