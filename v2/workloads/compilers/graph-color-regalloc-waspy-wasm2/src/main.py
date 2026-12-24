def popcount24(x: int) -> int:
    c: int = 0
    v: int = x & 0xFFFFFF
    while v != 0:
        v = v & (v - 1)
        c = c + 1
    return c


def benchmark() -> int:
    # Chaitin-style simplify-and-select graph coloring for 24 virtual regs, K=6 colors
    n: int = 24
    k_colors: int = 6
    adj: list[int] = [0] * n
    removed: list[int] = [0] * n
    stack: list[int] = [0] * n
    color: list[int] = [0] * n
    cost: list[int] = [0] * n
    checksum: int = 0
    graph_id: int = 0
    while graph_id < 48:
        seed: int = 6151 + graph_id * 12289
        i: int = 0
        while i < n:
            adj[i] = 0
            removed[i] = 0
            color[i] = -1
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            cost[i] = 1 + ((seed >> 8) & 63)
            i = i + 1
        i = 0
        while i < n:
            j: int = i + 1
            while j < n:
                seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
                if ((seed >> 10) & 7) < 3:
                    adj[i] = adj[i] | (1 << j)
                    adj[j] = adj[j] | (1 << i)
                j = j + 1
            i = i + 1
        active_mask: int = (1 << n) - 1
        sp: int = 0
        while sp < n:
            picked: int = -1
            i = 0
            while i < n:
                if removed[i] == 0:
                    deg: int = popcount24(adj[i] & active_mask)
                    if deg < k_colors:
                        picked = i
                        break
                i = i + 1
            if picked == -1:
                # Potential spill: pick node with lowest spill cost / degree heuristic
                best_metric: int = 1000000000
                i = 0
                while i < n:
                    if removed[i] == 0:
                        deg = popcount24(adj[i] & active_mask) + 1
                        metric: int = (cost[i] * 16) // deg
                        if metric < best_metric:
                            best_metric = metric
                            picked = i
                    i = i + 1
            removed[picked] = 1
            active_mask = active_mask ^ (1 << picked)
            stack[sp] = picked
            sp = sp + 1
        spills: int = 0
        while sp > 0:
            sp = sp - 1
            u: int = stack[sp]
            used_colors: int = 0
            nbrs: int = adj[u]
            j = 0
            while j < n:
                if ((nbrs >> j) & 1) == 1 and color[j] >= 0:
                    used_colors = used_colors | (1 << color[j])
                j = j + 1
            assigned: int = -1
            c: int = 0
            while c < k_colors:
                if ((used_colors >> c) & 1) == 0:
                    assigned = c
                    break
                c = c + 1
            if assigned >= 0:
                color[u] = assigned
            else:
                spills = spills + 1
                color[u] = -1
        checksum = (checksum * 31 + spills * 97 + (color[0] + 2) * 13 + (color[n - 1] + 2)) % 16777213
        graph_id = graph_id + 1
    return checksum & 0x7FFFFFFF
