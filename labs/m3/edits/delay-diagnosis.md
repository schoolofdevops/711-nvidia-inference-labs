Symptom: p99 latency was far over the budget and the throughput dropped, although the server had no errors.
Cause: the queue delay was set to 100 milliseconds; the achieved batch was as large as my 32 clients allow, yet the average time in the queue was about the whole delay, so every request waited for the delay to run out although all the company it could get had already arrived.
Repair: put the delay back to the value I had chosen, restart the server, measure again and read the queue time from the counters.
