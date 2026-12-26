# Module 3: solution

`models/delay_classifier/config.pbtxt` as the reference answer leaves it: the classifier on one CPU instance with
dynamic batching and a 5000 microsecond queue delay. Which configuration is the best one depends on the machine
that measured it, so your own choice may differ. On the course's reference run the table ranked a configuration
without the batcher cheapest at 32 clients; this file keeps the batching one because the optional sections of the
lab start from it.

`scripts/restore.sh m3 --solution` puts it in place. It never deletes or overwrites your `results/` or `decision/`.
