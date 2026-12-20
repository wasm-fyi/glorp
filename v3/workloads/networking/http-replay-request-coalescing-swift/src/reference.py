"""Reference route and coalescing decisions on the unencoded request stream."""

digest = 17
for trace in range(16):
    cache = {}
    metrics = [[0, 0, 0] for _ in range(32)]
    for sequence in range(8192):
        depot = (sequence // 73 + 13 * trace + 19 * sequence) % 32
        if sequence % 9 <= 3:
            item = (sequence // 9 + 17 * depot) % 43
        else:
            item = (37 * sequence + 101 * (sequence // 11) + 23 * trace) % 457
        head = sequence % 11 == 0
        compressed = (13 * sequence + 17 * trace) % 5 <= 2
        key = 1 + 4 * (457 * depot + item) + 2 * head + compressed
        slot = (131 * key + key // 7) % 2048
        last_key, last_time = cache.get(slot, (None, 0))
        if last_key == key and last_time + 191 >= sequence:
            metrics[depot][0] += 1
        else:
            metrics[depot][1] += 1
            if not head:
                body = 831 + (163 * item + 293 * depot) % 44201
                metrics[depot][2] += body * 3 // 5 if compressed else body
        cache[slot] = (key, sequence)
    for group in metrics:
        for metric in group:
            digest = (31 * digest + metric) % 16777213
print(digest)
