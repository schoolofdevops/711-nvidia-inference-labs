#!/usr/bin/env bash
# results/m4/profile-bounds.txt: requests inside the engine's profile are served, requests outside it are refused with the reason.
ID=m4-profile-bounds
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/results/m4/profile-bounds.txt"
[[ -s "$f" ]] || fail "no results/m4/profile-bounds.txt yet; run data/search/engine_input.py for each size and keep its output"
grep -q '^length 64 batch 8 -> HTTP 200$' "$f" || fail "the request of length 64 and batch 8 (inside the profile) was not served; the line 'length 64 batch 8 -> HTTP 200' is missing"
grep -q '^length 129 batch 1 -> HTTP 500$' "$f" || fail "the request of length 129 (one above the profile's maximum of 128) should be refused; the line 'length 129 batch 1 -> HTTP 500' is missing or says it was served"
grep -q '^length 64 batch 33 -> HTTP 400$' "$f" || fail "a batch of 33 (one above the profile's maximum of 32) should be refused with HTTP 400; the line is missing or says it was served"
grep -Eq 'between 8 and 128' "$f" || fail "the file should show the server's own message with the profile's range (between 8 and 128)"
pass
