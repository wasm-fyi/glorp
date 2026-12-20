"""Compute preemptive earliest-deadline radio service with a priority queue."""

from heapq import heappop, heappush

pending = []
jobs = sent = expired = 0
digest = 17
for tick in range(980):
    if tick < 900 and tick % 7 < 2:
        for lane in range(2 if tick % 47 < 4 else 1):
            heappush(pending, (tick + 5 + (tick * 17 + lane * 11) % 46, jobs,
                               1 + (tick * 13 + lane * 3) % 7))
            jobs += 1
    while pending and pending[0][0] < tick:
        heappop(pending)
        expired += 1
    if pending:
        deadline, job, slices = heappop(pending)
        if slices == 1:
            sent += 1
            digest = (digest * 31 + job * 13 + tick) % 16777213
        else:
            heappush(pending, (deadline, job, slices - 1))
print((digest * 31 + 17 * sent + 43 * expired) % 16777213)
