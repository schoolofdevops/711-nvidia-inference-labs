# Task 2: the pod was Ready, the model was not (about 25 minutes)

**Why this matters at work.** A rollout finishes, `kubectl get pod` says `1/1 Running`, the load balancer starts
sending traffic, and the first users get errors for another minute and a half. Someone has to say exactly when the
pod became Ready, when the model could answer, and which setting made the two moments differ. That is the postmortem
paragraph you will be asked to write.

**What you have.**

| File | What it is |
|---|---|
| `worker.log` | The worker pod's log, trimmed to the lines that matter. **Real**: a Dynamo 1.8.0 vLLM worker on Kubernetes, `Qwen/Qwen2.5-0.5B-Instruct`, one NVIDIA L4, 2026-12-24. Colour codes removed, ids replaced by `<id>` and `<ns>` |
| `rollout-events.txt` | `kubectl get pod -w` and `kubectl describe pod` output for this pod. **Synthetic**: written for this task, with times aligned to `worker.log` |
| `worker-deploy.yaml` | The part of the pod spec that holds the probes. **Synthetic**: written for this task |

The real log shows the worker's health path answering `503` every 10 seconds while the engine starts. The probes
and the pod events are written so that the rollout shows the problem a learner has to find.

## Steps

You work in `labs/entry/task2-ready-before-model`.

1. **Find the moment the pod became Ready.**

   ```bash
   grep -E "^  (Ready|ContainersReady)" rollout-events.txt
   ```

   Expected output:

   ```text
     ContainersReady             True     2026-12-24T14:12:04Z
     Ready                       True     2026-12-24T14:12:04Z
   ```

   Reading guide: Kubernetes decided the pod could take traffic at 14:12:04. The container itself started at
   14:11:41 (see the Started event in the same file).

2. **Find what the worker was doing at that moment, and when the model became usable.**

   ```bash
   grep -n -E "listener started|Registered base model|request completed" worker.log
   ```

   Expected output (point-in-time; the request id is replaced in this file):

   ```text
   2:2026-12-24T14:12:03.618678Z  INFO dynamo_runtime::distributed: System HTTP listener started address=0.0.0.0:9090 policy=Worker
   19:2026-12-24T14:13:28.593758Z  INFO _core: Registered base model 'assistant' MDC
   22:2026-12-24T14:13:50.379984Z  INFO handle_payload: dynamo_runtime::pipeline::network::ingress::push_handler: request completed request_id=<id>
   ```

   Reading guide: line 2 is a status server starting to listen on port 9090, one second before the pod became
   Ready. Line 19 is the model being registered so that it can be served. Line 22 is the first request answered.

3. **Count the failing health answers in between.**

   ```bash
   grep -c "503 Service" worker.log
   ```

   Expected output:

   ```text
   9
   ```

   Reading guide: the same status server returned `503` repeatedly while the engine was loading and compiling.
   Read the timestamps of those lines in `worker.log` to see where they start and stop. The log does not say which
   client sent them, so use them as evidence about the server, not about the probe.

4. **Read the readiness setting.**

   ```bash
   grep -n -A3 "readinessProbe" worker-deploy.yaml
   ```

   Expected output:

   ```text
   17:          readinessProbe:
   18-            tcpSocket:
   19-              port: system
   20-            initialDelaySeconds: 1
   ```

   Reading guide: a probe has a kind (`tcpSocket`, `httpGet`, `exec`) and the kind decides what counts as ready.
   Ask what each kind can see, and compare it with what the 503 answers were telling you.

## Write your answer

Create `labs/entry/answers/ready-gap.md`:

```text
ready_at: the time the pod became Ready (hh:mm:ss)
model_ready_at: the time the model could answer (hh:mm:ss)
cause: why Ready came first
fix: what you would change in the spec
evidence: the log or event lines that show it
```

The check reads the two times, looks for the right probe in your cause and a probe on the health path in your fix.
Run it from the `labs/entry` folder:

```bash
checks/ready-gap.sh
```
