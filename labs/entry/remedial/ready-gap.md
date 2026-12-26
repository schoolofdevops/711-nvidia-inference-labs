# Remedial unit: why a pod is Ready before its model is (10 to 15 minutes)

Use this when `checks/ready-gap.sh` did not pass. It uses the same `worker.log` and `worker-deploy.yaml`.

**Why it matters at work.** Ready decides when the load balancer starts sending users to a pod. If Ready comes
early, every rollout, restart and scale-up sends real traffic to a server that cannot answer yet.

## The analogy

A restaurant door sign says OPEN as soon as the lights are on. The kitchen is still heating the ovens. A guest who
walks in is seated and waits. The sign should check the kitchen, not the lights.

## What Kubernetes checks

- A **readiness probe** answers "send this pod traffic?". Until it succeeds the pod is `0/1`. After it succeeds
  the pod is `1/1`, and a Service includes it.
- The probe has a kind: `tcpSocket` (is something listening on this port?), `httpGet` (does this path return a
  2xx or 3xx status?) or `exec` (does this command exit 0?).
- A `tcpSocket` probe is true the moment the process opens the port. A model server opens its status port first and
  loads the model afterwards, so a TCP check is true too early.
- A **startupProbe** holds off the other probes until it succeeds once, with up to `failureThreshold x periodSeconds`
  seconds of grace. Without it, a liveness probe can restart a pod that is only slow to load.
- The model server usually offers a path that tells the truth. In your log the status server answers `503` on its
  health path until the model is registered, then answers normally. That is the path the readiness probe should ask.

## Exercise (5 minutes)

From `labs/entry/task2-ready-before-model`, copy the spec, then edit the copy so the readiness probe is an `httpGet` on
`/health` and a `startupProbe` allows 120 seconds:

```bash
cp worker-deploy.yaml my-deploy.yaml
```

Edit `my-deploy.yaml` (a text editor), replace the `tcpSocket` block under `readinessProbe` with:

```yaml
            httpGet:
              path: /health
              port: system
```

and add under the container, next to the other probes:

```yaml
          startupProbe:
            httpGet:
              path: /health
              port: system
            periodSeconds: 5
            failureThreshold: 24
```

Check your edit:

```bash
grep -n -E "tcpSocket|httpGet|startupProbe" my-deploy.yaml
```

Reading guide: `tcpSocket` should no longer appear under `readinessProbe`; `httpGet` appears for the readiness
probe, for the startup probe and for the existing liveness probe (`/live`). The startup probe's budget is
24 x 5 = 120 seconds, more than the 84 seconds this log needed.

Now return to the task, write `answers/ready-gap.md` and run `checks/ready-gap.sh` again.

*Material.* `worker.log` is real; the probes and events are synthetic (see the task page). The full teaching of
Kubernetes probes stays outside this course.
