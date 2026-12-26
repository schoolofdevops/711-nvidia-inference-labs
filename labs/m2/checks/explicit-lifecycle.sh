#!/usr/bin/env bash
# results/m2/lifecycle.log, the server's own load and unload lines, tells the story of the lab in order:
# both models loaded, the encoder failed to load, the encoder loaded after the repair, the classifier was
# unloaded and loaded again.
ID=m2-explicit-lifecycle
source "$(dirname "$0")/lib.sh"
f="$NV_LAB/results/m2/lifecycle.log"
[[ -s "$f" ]] || fail "no results/m2/lifecycle.log yet; save the server's load and unload lines before you remove the container"
events="$(grep -E "successfully loaded|successfully unloaded|failed to load" "$f" \
  | sed -E -e "s/.*successfully loaded '([A-Za-z0-9_]+)'.*/\1 L/" -e "s/.*successfully unloaded '([A-Za-z0-9_]+)'.*/\1 U/" -e "s/.*failed to load '([A-Za-z0-9_]+)'.*/\1 F/" \
  | grep -E '^[A-Za-z0-9_]+ [LUF]$')"
[[ -n "$events" ]] || fail "results/m2/lifecycle.log has no load, unload or failed-load lines"
verdict="$(printf '%s\n' "$events" | awk '
  $1=="delay_classifier" && $2=="L" { if (!c1) c1=NR; if (cu) c2=NR }
  $1=="delay_classifier" && $2=="U" { if (c1 && !cu) cu=NR }
  $1=="embedder_onnx" && $2=="L"    { if (!ef) e1=NR; else e2=NR }
  $1=="embedder_onnx" && $2=="F"    { if (e1 && !ef) ef=NR }
  END {
    if (!c1) print "the log never shows delay_classifier loaded"
    else if (!e1) print "the log never shows embedder_onnx loaded"
    else if (!ef) print "the log never shows embedder_onnx failing to load after it had loaded (the wrong-shape step)"
    else if (!e2) print "the log never shows embedder_onnx loaded again after the failure (the repair)"
    else if (!cu) print "the log never shows delay_classifier unloaded"
    else if (!c2) print "the log never shows delay_classifier loaded again after it was unloaded"
    else print "ok"
  }')"
[[ "$verdict" == ok ]] || fail "$verdict"
pass
