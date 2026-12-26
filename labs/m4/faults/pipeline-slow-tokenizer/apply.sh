#!/usr/bin/env bash
# Write the delay file the query tokenizer reads on every request. No reload is needed: the model looks for the file each time.
# Exit 2 when the tokenizer model has not been laid out yet.
set -u
dir="$NV_LAB/models/query_tokenizer/1"
[[ -d "$dir" ]] || { echo "models/query_tokenizer/1 does not exist yet; run scripts/restore.sh m4" >&2; exit 2; }
echo 40 > "$dir/slow_ms" || exit 1
