"""Earliest arrival by priority-queue search over each station's departures."""

from bisect import bisect_left
from heapq import heappop, heappush

checksum = 17
for timetable in range(23):
    outgoing = [[] for _ in range(48)]
    for leg in range(768):
        start = (13*leg + 29*timetable + 7*(leg//17)) % 48
        hops = 1 + (11*leg + 5*timetable) % 15
        depart = 3*leg + (leg+timetable) % 3
        arrive = depart + 9 + 2*hops + (7*leg+timetable) % 37
        outgoing[start].append((depart, arrive, (start+hops) % 48))
    for query in range(81):
        source = (13*query + 11*timetable) % 48
        first = (29*query + 73*timetable) % 1320
        best = [(8192,1024)]*48
        best[source] = first, 0
        pending = [(first,0,source)]
        while pending:
            time, trips, stop = heappop(pending)
            if best[stop] != (time,trips):
                continue
            threshold = time + (4 + stop % 7 if trips else 0)
            connections = outgoing[stop]
            lower = bisect_left(connections,(threshold,0,0))
            for departure, arrival, end in connections[lower:]:
                if (arrival,trips+1) < best[end]:
                    best[end] = arrival,trips+1
                    heappush(pending,(arrival,trips+1,end))
        for stop,(time,trips) in enumerate(best):
            value = 41 + stop if time == 8192 else time - first + 101*trips
            checksum = (31*checksum + value) % 16777213
print(checksum)
