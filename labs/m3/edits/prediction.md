single-nobatch: every request runs alone, so the achieved batch will be 1.0; my guess is about 5000 inferences a second and a p99 near 10 ms.
dyn-1x: at 32 clients the batcher should find requests to group, so the achieved batch will be well above 1; I guess it raises throughput, and at one client a request will wait the whole 5 ms delay.
dyn-2x: a second instance may help or may not on a few CPUs; I will read the table instead of assuming.
