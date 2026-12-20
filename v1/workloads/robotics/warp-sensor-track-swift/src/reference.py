"""Find a minimum-cost bounded time-warp path using a priority queue."""

from heapq import heappop, heappush

digest = 17
for sensor in range(91):
    def signal(position):
        return (position * 13 + position // 9 * 17 + sensor * 31) % 97

    a = [signal(i + sensor % 7) for i in range(1, 65)]
    b = [signal(j + (sensor + j // 13) % 7) for j in range(1, 65)]
    queue = [(abs(a[0] - b[0]), 0, 0)]
    settled = set()
    while queue:
        cost, i, j = heappop(queue)
        if (i, j) in settled:
            continue
        settled.add((i, j))
        if (i, j) == (63, 63):
            digest = (digest * 31 + 11 * cost + sensor) % 16777213
            break
        for di, dj in ((0, 1), (1, 0), (1, 1)):
            x, y = i + di, j + dj
            if x < 64 and y < 64 and abs(x - y) <= 9 and (x, y) not in settled:
                heappush(queue, (cost + abs(a[x] - b[y]) + (5 if di + dj == 1 else 0), x, y))
print(digest)
