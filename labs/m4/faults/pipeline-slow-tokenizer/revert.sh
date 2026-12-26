#!/usr/bin/env bash
# Remove the delay file. Nothing else was changed, so there is nothing of yours to protect.
set -u
rm -f "$NV_LAB/models/query_tokenizer/1/slow_ms"
exit 0
