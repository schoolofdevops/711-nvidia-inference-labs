#!/usr/bin/env bash
# Tests for the entry challenge checks. No cluster, no GPU, no network: every answer is a small file built here.
#   env -i HOME="$HOME" PATH="$PATH" TERM=dumb LANG=C.UTF-8 labs/entry/checks/checks.test.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
fails=0; tests=0
ok()  { tests=$((tests + 1)); }
bad() { tests=$((tests + 1)); fails=$((fails + 1)); printf 'not ok - %s\n' "$*"; }
# run <check> : runs it against $A, sets out (all output) and code
run() { out="$(ENTRY_ANSWERS="$A" bash "$HERE/$1" 2>&1)"; code=$?; }
# goodcase <check> <name> <id> : must exit 0 with exactly one line, "PASS <id>"
goodcase() { run "$1"; if [[ $code -eq 0 && "$out" == "PASS $3" ]]; then ok; else bad "$2: expected PASS $3, got code $code: $out"; fi; }
# badcase <check> <name> <id> <text> : must exit 1 with one line "FAIL <id>: ...<text>..."
badcase() { run "$1"; if [[ $code -eq 1 && "$out" == "FAIL $3: "*"$4"* && $(printf '%s\n' "$out" | wc -l | tr -d ' ') -eq 1 ]]; then ok; else bad "$2: expected FAIL $3 with [$4], got code $code: $out"; fi; }
fresh() { A="$(mktemp -d)"; }

# ---- entry-fair-comparison ----------------------------------------------------------------------------------------
C=fair-comparison.sh; I=entry-fair-comparison
good1() { cat > "$A/fair-comparison.md" <<'EOS'
verdict: run B
reason: Run A reports the first block after each server start, which includes the cold start of the engine; run B discards that
  warm-up block and reports block 2, where the settings and workload are the same.
evidence: TensorRT-LLM TTFT was 52.5 ms in its first block and 18.5 ms in its second, so the gap in run A reverses.
EOS
}
fresh; good1; goodcase $C "good answer" $I
fresh; cat > "$A/fair-comparison.md" <<'EOS'
Verdict:   B
Reason: block 1 is a cold block, run A did not discard a warm up
Evidence: trtllm ttft 52.52 then 18.46 (compare.py output)
EOS
goodcase $C "other layout and case" $I
fresh; cat > "$A/fair-comparison.md" <<'EOS'
verdict: the second run (B)
reason: first-block warmup was discarded in B
evidence: 18.46 vs 52.52 ms
EOS
goodcase $C "verdict in words" $I
fresh; badcase $C "no answer file" $I "no answer file"
fresh; : > "$A/fair-comparison.md"; badcase $C "empty file" $I "verdict"
fresh; good1; sed -i.bak 's/^verdict: run B/verdict: run A/' "$A/fair-comparison.md"; badcase $C "wrong verdict" $I "verdict"
fresh; good1; sed -i.bak 's/^verdict: run B/verdict: both are fair/' "$A/fair-comparison.md"; badcase $C "no verdict letter" $I "verdict"
fresh; good1; sed -i.bak 's/^reason:.*/reason: the numbers look closer in B/; /^  warm-up block/d' "$A/fair-comparison.md"; badcase $C "reason misses the warm-up" $I "reason"
fresh; good1; sed -i.bak 's/^evidence:.*/evidence: B looks better/' "$A/fair-comparison.md"; badcase $C "evidence has no number" $I "evidence"
fresh; cat > "$A/fair-comparison.md" <<'EOS'
verdict: run B
reason: <why>
evidence: <numbers>
EOS
badcase $C "template left as is" $I "reason"

# ---- entry-ready-gap ----------------------------------------------------------------------------------------------
C=ready-gap.sh; I=entry-ready-gap
good2() { cat > "$A/ready-gap.md" <<'EOS'
ready_at: 14:12:04
model_ready_at: 14:13:28
cause: The readiness probe is a tcpSocket check on port 9090, so the pod is Ready as soon as the status server listens (14:12:03),
  while /health kept returning 503 until the model was registered.
fix: Make the readiness probe an httpGet on /health and add a startupProbe with a long enough failure threshold.
evidence: worker.log shows 503 responses from 14:12:06 to 14:13:26 and "Registered base model" at 14:13:28; the describe output shows Ready at 14:12:04.
EOS
}
fresh; good2; goodcase $C "good answer" $I
fresh; good2; sed -i.bak 's/^ready_at: .*/ready_at: 2026-12-24T14:12:04Z/; s/^model_ready_at: .*/model_ready_at: about 14:13:30/' "$A/ready-gap.md"; goodcase $C "dates and prose around the time" $I
fresh; badcase $C "no answer file" $I "no answer file"
fresh; good2; sed -i.bak 's/^ready_at: .*/ready_at: 14:13:28/' "$A/ready-gap.md"; badcase $C "ready_at is the model time" $I "ready_at"
fresh; good2; sed -i.bak 's/^model_ready_at: .*/model_ready_at: 14:12:04/' "$A/ready-gap.md"; badcase $C "model_ready_at is the pod time" $I "model_ready_at"
fresh; good2; sed -i.bak 's/^model_ready_at: .*/model_ready_at: soon after/' "$A/ready-gap.md"; badcase $C "model_ready_at has no time" $I "model_ready_at"
fresh; good2; sed -i.bak 's/^cause:.*/cause: the image pull was slow/; /^  while \/health/d' "$A/ready-gap.md"; badcase $C "wrong cause" $I "cause"
fresh; good2; sed -i.bak 's/^fix:.*/fix: add more memory/' "$A/ready-gap.md"; badcase $C "wrong fix" $I "fix"
fresh; good2; sed -i.bak '/^evidence:/d' "$A/ready-gap.md"; badcase $C "no evidence" $I "evidence"

# ---- entry-time-split ---------------------------------------------------------------------------------------------
C=time-split.sh; I=entry-time-split
good3() { cat > "$A/time-split.md" <<'EOS'
verdict: decode
ttft_ms: 405
decode_ms: 7324
more_prefill_workers_help: no
evidence: request 10 spends 362 ms before decode admission and 7324 ms (94.8 %) between the first and the last token.
EOS
}
fresh; good3; goodcase $C "good answer" $I
fresh; good3; sed -i.bak 's/^ttft_ms: .*/ttft_ms: 405.0 ms/; s/^decode_ms: .*/decode_ms: 7.3 s/; s/^verdict: .*/verdict: Decode (the token loop)/' "$A/time-split.md"; goodcase $C "units and words" $I
fresh; badcase $C "no answer file" $I "no answer file"
fresh; good3; sed -i.bak 's/^verdict: .*/verdict: prefill/' "$A/time-split.md"; badcase $C "wrong verdict" $I "verdict"
fresh; good3; sed -i.bak 's/^ttft_ms: .*/ttft_ms: 7324/' "$A/time-split.md"; badcase $C "ttft off" $I "ttft_ms"
fresh; good3; sed -i.bak 's/^decode_ms: .*/decode_ms: 362/' "$A/time-split.md"; badcase $C "decode off" $I "decode_ms"
fresh; good3; sed -i.bak 's/^more_prefill_workers_help: .*/more_prefill_workers_help: yes/' "$A/time-split.md"; badcase $C "wrong on prefill workers" $I "more_prefill_workers_help"
fresh; good3; sed -i.bak '/^evidence:/d' "$A/time-split.md"; badcase $C "no evidence" $I "evidence"

# ---- every check prints exactly one line on success ---------------------------------------------------------------
fresh; good1; good2; good3
for s in fair-comparison ready-gap time-split; do
  run "$s.sh"; n="$(printf '%s\n' "$out" | wc -l | tr -d ' ')"; if [[ "$n" == 1 ]]; then ok; else bad "$s prints $n lines"; fi
done

printf '%d tests, %d failed\n' "$tests" "$fails"
[[ $fails -eq 0 ]]
