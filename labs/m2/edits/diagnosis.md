Symptom: the known-predictions comparison failed on every row, and each returned value was close to one minus the expected one.
Cause: the classifier's model file was not the one in data/classifier (the checksums differed); nothing in config.pbtxt was wrong.
Repair: copied data/classifier/xgboost.json over models/delay_classifier/1/xgboost.json, unloaded and loaded the model again, and all 20 rows matched.
