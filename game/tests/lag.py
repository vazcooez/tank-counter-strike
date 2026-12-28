#!/usr/bin/env python3
"""UDP relay that adds delay and loss: lag.py LISTEN_PORT SERVER_PORT PING_MS LOSS_PERCENT"""
import heapq, random, select, socket, sys, time
listen, server, ping, loss = int(sys.argv[1]), int(sys.argv[2]), float(sys.argv[3]) / 2000, float(sys.argv[4]) / 100
front = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); front.bind(("127.0.0.1", listen))
backs, who, wait, n = {}, {}, [], 0
while True:
    late = max(0, wait[0][0] - time.time()) if wait else 1
    for s in select.select([front, *who], [], [], late)[0]:
        try:
            data, a = s.recvfrom(4096)
        except ConnectionError:
            continue
        if s is front:
            if a not in backs:
                backs[a] = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); backs[a].connect(("127.0.0.1", server)); who[backs[a]] = a
            to = (backs[a], None)
        else:
            to = (front, who[s])
        if random.random() >= loss:
            n += 1; heapq.heappush(wait, (time.time() + ping * random.uniform(0.9, 1.1), n, data, to))
    while wait and wait[0][0] <= time.time():
        _, _, data, (s, a) = heapq.heappop(wait)
        try:
            s.sendto(data, a) if a else s.send(data)
        except OSError:
            pass
