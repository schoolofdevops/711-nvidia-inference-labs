---
old_pins_sha: paste the pins_sha of the older environment (step a2)
new_pins_sha: paste the pins_sha of the pinned environment (step a5)
outcome: changed
rollback: ok
---

# Upgrade drill: Triton and TensorRT, previous release to the pinned release

What changed: the engine built by the previous release did not load on the pinned server (`unable to load plan file to auto complete config`). The classifier answered the same on both.
Fix: rebuild the engine with the pinned builder (`scripts/rebuild-engine.sh`). The route that avoids the rebuild is `--versionCompatible`, see the optional section.
Rollback: source pins.next.env, run `scripts/upgrade-drill.sh run rollback`, and compare its pins_sha and passed count with the first run.
