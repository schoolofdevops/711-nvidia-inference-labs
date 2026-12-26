"""Open many connections at the same moment, send one request on each, and count the answers.

    python burst_client.py PORT CONNECTIONS

A measuring tool at concurrency 32 does exactly this when it starts: 32 connections at once. A service whose listen
queue is shorter than that drops some of them. Prints "answered N of M".
"""
import socket
import sys
import threading

port, n = int(sys.argv[1]), int(sys.argv[2])
go = threading.Barrier(n)
ok = []


def one():
    try:
        go.wait()
        s = socket.create_connection(("127.0.0.1", port), timeout=10)
        s.sendall(b"GET /v2/health/ready HTTP/1.1\r\nHost: x\r\n\r\n")
        if s.recv(64).startswith(b"HTTP/1.1 200"):
            ok.append(1)
        s.close()
    except OSError:
        pass


ts = [threading.Thread(target=one) for _ in range(n)]
[t.start() for t in ts]
[t.join() for t in ts]
print("answered %d of %d" % (len(ok), n))
