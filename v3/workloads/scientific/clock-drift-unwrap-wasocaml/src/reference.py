"""Recover clock drift by choosing the closest epoch for a wrapped counter."""

digest = 17
last = [4030 + 4 * node for node in range(9)]
last_host = [0] * len(last)
for epoch in range(1, 733):
    host = epoch * 83
    for node, ticks in enumerate(last):
        if (7 * epoch + 3 * node) % 29 < 4:
            continue
        actual = 4030 + 4 * node + host * (997 + 2 * node) // 1000
        wire = (actual + (13 * epoch + 7 * node) % 9 - 4) % 4096
        expected = ticks + host - last_host[node]
        base = (expected // 4096) * 4096 + wire
        current = min((base - 4096, base, base + 4096), key=lambda value: (abs(value - expected), value))
        digest = (digest * 31 + 17 * (current - ticks) + 37 * (current - expected) + 911 + node) % 16777213
        last[node], last_host[node] = current, host
print(digest)
