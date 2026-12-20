"""Remove prerequisite edges only when another path reaches the same step."""

digest = 17
for plan in range(371):
    graph = [tuple(target for target in range(source+1, 32)
                   if (source * 13 + target * 19 + plan * 41 + source * target) % 83 < 8 + plan % 23)
             for source in range(32)]
    for step, dependencies in enumerate(graph):
        for target in dependencies:
            reachable = set()
            work = [dependency for dependency in dependencies if dependency != target]
            while work:
                edge = work.pop()
                if edge <= target and edge not in reachable:
                    reachable.add(edge)
                    work.extend(graph[edge])
            if target not in reachable:
                digest = (digest * 31 + 11 * step + 17 * target) % 16777213
print(digest)
