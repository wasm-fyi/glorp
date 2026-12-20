"""Evaluate an RC board using precomputed per-node electrical neighbors."""

digest = 17
for board in range(53):
    topology = []
    for node in range(156):
        y, x = divmod(node, 13)
        h, v = 1 + (node * 7 + board) % 3, 1 + (node * 17 + board * 13) % 3
        c = 15 + (board * 19 + node * 5) % 21
        neighbors = ((node, c), (node - 1 if x else 156, h), (node + 1 if x < 12 else 157, h),
                     (node - 13 if y else node, v), (node + 13 if y < 11 else node, v))
        topology.append((sum(weight for _, weight in neighbors), neighbors))
    current = [0] * 156
    for tick in range(152):
        supply = 950 + board * 17 if tick % 41 < 26 else 140 + board * 3
        nodes = current + [supply, 0]
        current = [sum(nodes[index] * weight for index, weight in edges) // total
                   for total, edges in topology]
        if tick % 7 == 0:
            reading = sum(current[node] * weight for node, weight in ((36, 1), (75, 2), (91, 3), (142, 5)))
            digest = (digest * 31 + 17 * reading + tick) % 16777213
print(digest)
