#!/usr/bin/env bash
# Optional: the poll-mode section left a three-line note and the server's own log of what poll mode did.
ID=m2-poll-notes
source "$(dirname "$0")/lib.sh"
n="$NV_LAB/results/m2/poll-notes.md"; l="$NV_LAB/results/m2/poll-lifecycle.log"
[[ -s "$n" ]] || fail "no results/m2/poll-notes.md yet; write three lines about what you saw"
[[ "$(grep -c . "$n")" -ge 3 ]] || fail "results/m2/poll-notes.md should have at least three lines"
[[ -s "$l" ]] || fail "no results/m2/poll-lifecycle.log yet; save the server's load lines from the poll run"
[[ "$(grep -c "loading: embedder_onnx" "$l")" -ge 2 ]] || fail "the log shows the encoder loading once; poll mode should have loaded it again after your edit"
grep -q "failed to load 'embedder_onnx'" "$l" || fail "the log has no failed load of the encoder; the wrong dims edit should have made the reload fail"
pass
