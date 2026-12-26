ready_at: 14:12:04
model_ready_at: 14:13:28
cause: The readiness probe is a tcpSocket check on the status port (9090). It succeeds as soon as the worker's status server starts listening (14:12:03), long before the engine has loaded the model. The /health path of that same server answered 503 until the model was registered.
fix: Make the readiness probe an httpGet on /health, and add a startupProbe on the same path with a failure threshold long enough for the model load (about 90 seconds here, longer for a bigger model), so the liveness probe does not kill a slow start.
evidence: rollout-events.txt shows Ready True at 14:12:04. worker.log shows "System HTTP listener started" at 14:12:03, a 503 every 10 seconds from 14:12:06 to 14:13:26, "Registered base model 'assistant'" at 14:13:28 and the first answered request at 14:13:50. The curl lines in rollout-events.txt return 404 until the model is registered.

## Answer key notes

- Pod Ready to model usable is about 84 seconds in this log (14:12:04 to 14:13:28).
- The check accepts model_ready_at from 14:13:28 (registration) to 14:13:50 (first request answered).
- 14:13:36 still shows one 503 after registration; the log does not say which client sent the 503s, so do not
  build the answer on that line.
