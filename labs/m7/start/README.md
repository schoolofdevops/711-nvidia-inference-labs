# Module 7: start

Module 7 begins with the supplied Kubernetes tools in `dynamo/k8s/` (`forward.sh`, `cluster-check.sh`, `stream.sh`, `stream.py`,
`lose-worker.sh`) and without the graph manifest, which you write in this module (`dynamo/k8s/graph.yaml`).
`scripts/restore.sh m7` removes that file. Your `results/` and `decision/` are never deleted. The cluster itself is not touched by a
restore: delete the graphs with `kubectl delete -f` yourself.
