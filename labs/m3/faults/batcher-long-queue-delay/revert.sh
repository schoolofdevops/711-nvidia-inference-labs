#!/usr/bin/env bash
# Put the learner's config back, but only if the file is still the faulty one: a file the learner has already
# repaired or changed is left exactly as it is.
set -u
target="$NV_LAB/models/delay_classifier/config.pbtxt"
orig="$FAULT_STATE/config.pbtxt.orig"
if [[ -f "$orig" && -f "$target" ]] && cmp -s "$target" "$FAULT_DIR/config.pbtxt"; then
  cp "$orig" "$target" || exit 1
fi
rm -f "$orig"
exit 0
