"""Queue model for a bandwidth-limited link with deficit scheduling."""

from collections import deque

digest = 17
for link in range(27):
    queues = [deque() for _ in range(24)]
    deficit, sent, discarded = [0]*24,[0]*24,[0]*24
    for tick in range(553):
        for q, backlog in enumerate(queues):
            arrivals = (17*q+19*tick+43*(tick//7)+23*link)%5
            for request in range(arrivals):
                amount = 53+(37*tick+113*q+89*request+61*link)%1217
                if len(backlog) == 64:
                    discarded[q] += 1
                else:
                    backlog.append((tick,amount))
        available = 6589+(137*tick+317*link)%5231
        for q in [(tick+i)%24 for i in range(24)]:
            queue = queues[q]
            if queue:
                deficit[q] += 170+59*(q%7)+link%17
            while queue:
                arrival, size = queue[0]
                latency = tick-arrival
                if latency > 17+q%13:
                    discarded[q] += 1
                    queue.popleft()
                    continue
                if size > min(deficit[q],available):
                    break
                queue.popleft()
                deficit[q] -= size
                available -= size
                sent[q] += size
                digest = (31*digest+size+13*q+7*latency)%16777213
            if not queue:
                deficit[q] = 0
    for q in range(24):
        digest = (31*digest+sent[q]+11*discarded[q]+7*len(queues[q]))%16777213
print(digest)
