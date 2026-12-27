# One request through Dynamo, hop by hop

Request: `lab-first-1`, sent with `bash dynamo/local/ask.sh lab-first-1`. Frontend log lines: `results/m6/trace-hops.txt`.

## 1. The client sends the request

Write what the client sent, which header carries the request id, and which field asked for the worker id.

## 2. The frontend receives it

Write which log line shows the frontend took the request, and what kind of request it was.

## 3. The router picks a worker

Write the router mode, the worker id on the "Selected worker" line, and who made that choice.

## 4. The worker generates

Write what the worker did with the request and how the frontend learned which worker that was.

## 5. The answer returns

Write how the answer got back to the client and which field of the response names the worker.

## 6. Where the request waited

Write the client's total time, the frontend's latency_ms and its ttft_ms and avg_itl_ms, and say which of the three is time spent before the first token.

## 7. After the swap

Write what changed when the worker became a TensorRT-LLM worker (compare lab-first-1 with lab-swap-1) and what did not.
