# Entry challenge

Three tasks, about 90 minutes in all, on prepared material. They check that you can do what the course assumes you
can do at work: judge whether a two-engine comparison was fair, explain why a pod was Ready before its model could
answer, and say where the time went in a trace of split prefill and decode. No GPU, no server, no image pulls. You
need a laptop with `bash`, `jq` and `uv`.

## How it works

1. Work through the tasks in order. Each folder has a `TASK.md` with the steps and the answer template.
2. Write your answer in `answers/<name>.md`.
3. Run the check for that task from this folder. It reads the named fields of your answer, not your exact words.

| Task | Folder | Your answer file | Check | If it fails |
|---|---|---|---|---|
| 1. Was the comparison fair? | `task1-fair-comparison/` | `answers/fair-comparison.md` | `checks/fair-comparison.sh` | `remedial/fair-comparison.md` |
| 2. Ready, but not the model | `task2-ready-before-model/` | `answers/ready-gap.md` | `checks/ready-gap.sh` | `remedial/ready-gap.md` |
| 3. Where did the time go? | `task3-prefill-decode/` | `answers/time-split.md` | `checks/time-split.sh` | `remedial/time-split.md` |

## The pass rule

**You pass when all three checks print `PASS`.** A check prints one line: `PASS entry-<name>` or
`FAIL entry-<name>: <what to fix>`. If a check fails, read its remedial unit (10 to 15 minutes, with one small
exercise on the same material), fix your answer and run the check again. You can retry as often as you like.

Run all three:

```bash
for c in fair-comparison ready-gap time-split; do checks/$c.sh; done
```

A learner who needs a remedial unit for one task is still ready for the course after passing it. The full teaching of
each skill stays outside this course.

## Do not open `solution/` first

`solution/` holds a worked answer for each task, with notes. Open it after your own attempt, or after you pass, to
compare reasoning. The checks accept any wording that names the right result and cites the right evidence; the
solution is one example.

## What is real and what is not

Every artefact is labelled in its `TASK.md`. In short: the engine run cards (task 1) and the worker log (task 2) come
from the course's own measured runs on one NVIDIA L4 on 2026-12-24; the Kubernetes events and probe settings (task 2)
are synthetic, written for the task with times aligned to the real log; the trace (task 3) is simulated by the
Dynamo planner replay and is not a measurement.

## Layout

```text
README.md
checks.json            hint per check
checks/                lib.sh, one script per check, checks.test.sh (the tests of the checks)
answers/               your answers go here
task1-fair-comparison/ run-a.json, run-b.json, compare.py, TASK.md
task2-ready-before-model/ worker.log, rollout-events.txt, worker-deploy.yaml, TASK.md
task3-prefill-decode/  trace.jsonl, split.py, TASK.md
remedial/              one unit per task
solution/              answer key
```

To run the tests of the checks (no network, no GPU):

```bash
checks/checks.test.sh
```
