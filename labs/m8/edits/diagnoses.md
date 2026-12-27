# Two flawed runs

Both runs replayed the same trace as the core path. Their files are in `traces/m8/flawed-run-1/` and `flawed-run-2/`.

## Flawed run 1: the targets had no effect

The planner was on, but `planner.target` was `load`, not `sla`. In that mode the planner scales on how busy the workers are and never
reads `evaluation.sla`, so the 500 ms and 50 ms targets were only used to score the run afterwards. Setting a number under
`evaluation` changed nothing the planner does. The giveaway is in the config diff: one word on the `target` line. The fix is
`target: sla`.

## Flawed run 2: the GPU budget was used up

`planner.max_num_gpus` was 2 and the run started with one prefill and one decode worker, which is already 2 GPUs. The planner could
decide to scale but had no GPU to add, so its timeline holds no scaling event after the start. The targets were set correctly and
the planner was asked to use them, yet it could not act. The fix is a budget above the starting size (4 here), chosen from the
GPUs the team can really spend.
