# KV cache reuse

Verdict in results/m5/reuse-comparison.json, measured on the time to first token: I copy it here with its reason.
Class B requests share a long prefix, so with reuse on the server can skip work it did for an earlier request.
The option I changed appeared in the server's own configuration line, so I know the setting reached the server.
