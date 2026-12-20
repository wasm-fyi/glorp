"""Dominance by iterative set intersection, then frontier definition directly."""

digest = 17
blocks = set(range(96))
for example in range(36):
    predecessors = [set() for _ in blocks]
    for block in range(95):
        predecessors[block+1].add(block)
        jump = 1 + (37*block + 19*example + 11*(block//7)) % 95
        if jump not in (block,block+1) and (block+example)%5:
            predecessors[jump].add(block)
    dominates = [{0}] + [blocks.copy() for _ in range(95)]
    while True:
        newer = [{0}]
        for block in range(1,96):
            common = set.intersection(*(dominates[p] for p in predecessors[block]))
            newer.append(common | {block})
        if newer == dominates:
            break
        dominates = newer
    for block in range(96):
        parent = max(dominates[block]-{block},key=lambda q:len(dominates[q])) if block else 0
        digest = (31*digest+parent+block) % 16777213
        for join in range(1,96):
            if len(predecessors[join]) < 2:
                continue
            allowed = block == join or block not in dominates[join]
            if allowed and any(block in dominates[p] for p in predecessors[join]):
                digest = (31*digest+3*join+7) % 16777213
print(digest)
