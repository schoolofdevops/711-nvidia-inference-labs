# Module 3: start

Module 3 begins where module 2 ends: the model repository holds `delay_classifier` (and the encoder's configuration),
and no server is running. This restore point owns no file, because the one file module 3 changes,
`models/delay_classifier/config.pbtxt`, is module 2's own solution file. To start module 3 from a known state, run
`scripts/restore.sh m2 --solution` (and, only if you also want the encoder served, `scripts/prepare-embedder.sh`).
Your `results/` and `decision/` files are never deleted by a restore.
