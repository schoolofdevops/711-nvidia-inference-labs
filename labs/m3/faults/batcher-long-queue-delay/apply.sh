#!/usr/bin/env bash
# Replace the classifier's config.pbtxt with the one that has a 100000 microsecond queue delay. The learner's own file
# is kept in FAULT_STATE. Exit 2 when the classifier has not been laid out yet. The server reads the file when it starts.
set -u
target="$NV_LAB/models/delay_classifier/config.pbtxt"
[[ -f "$target" ]] || { echo "models/delay_classifier/config.pbtxt does not exist yet" >&2; exit 2; }
mkdir -p "$FAULT_STATE"
cp "$target" "$FAULT_STATE/config.pbtxt.orig" || exit 1
cp "$FAULT_DIR/config.pbtxt" "$target" || exit 1
