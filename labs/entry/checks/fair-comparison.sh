#!/usr/bin/env bash
# Task 1: the answer names run B as the fair one, says why (the warm-up / first block), and cites the reversal.
ID=entry-fair-comparison
ANSWER=fair-comparison.md
source "$(dirname "$0")/lib.sh"
need_field verdict
v="$(lower "$VALUE")"
# the run letter must come first: "run B", "B", "the second run"
has '^((the )?(run )?b([^a-z]|$)|(the )?second)' "$v" || fail "verdict: name the fair run by its letter, for example \"run B\" (you wrote: $VALUE)"
need_field reason
has 'warm|first block|block 1|cold|discard|after (the )?(server )?(start|restart)|first (run|pass|measurement)' "$VALUE" \
  || fail "reason: say what run A did wrong; the rest of the setup is the same in both runs"
need_field evidence
has '52\.5|18\.4|18\.5' "$VALUE" || fail "evidence: quote the TensorRT-LLM time to first token from block 1 and from block 2 (the numbers are in run-b.json)"
pass
