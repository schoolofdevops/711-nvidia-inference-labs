# What the frontend and the router said when a worker disappeared

Write each of these in your own words, with the evidence line you used.

1. What the clients saw: how many requests got a 503 and when, and which worker served the rest.
2. What the frontend logged at the first failed request.
3. What the discovery folder still held right after the worker was removed, and when its entries expired.
4. What this means for a client that does not retry.
