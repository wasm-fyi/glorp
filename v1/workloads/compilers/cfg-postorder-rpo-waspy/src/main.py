def benchmark() -> int:
    # Iterative DFS to compute Reverse Postorder (RPO) and natural back-edge counts
    n: int = 48
    e0: list[int] = [0] * n
    e1: list[int] = [0] * n
    state: list[int] = [0] * n
    post: list[int] = [0] * n
    rpo: list[int] = [0] * n
    stk_node: list[int] = [0] * n
    stk_edge: list[int] = [0] * n
    checksum: int = 0
    cfg: int = 0
    while cfg < 80:
        seed: int = 8191 + cfg * 2971
        i: int = 0
        while i < n:
            state[i] = 0
            post[i] = -1
            rpo[i] = -1
            if i < n - 1:
                e0[i] = i + 1
                seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
                e1[i] = (seed >> 8) % n
            else:
                e0[i] = -1
                e1[i] = -1
            i = i + 1
        sp: int = 0
        post_idx: int = 0
        back_edges: int = 0
        stk_node[0] = 0
        stk_edge[0] = 0
        state[0] = 1
        sp = 1
        while sp > 0:
            u: int = stk_node[sp - 1]
            ei: int = stk_edge[sp - 1]
            if ei < 2:
                stk_edge[sp - 1] = ei + 1
                v: int = e0[u]
                if ei == 1:
                    v = e1[u]
                if v >= 0:
                    if state[v] == 0:
                        state[v] = 1
                        stk_node[sp] = v
                        stk_edge[sp] = 0
                        sp = sp + 1
                    elif state[v] == 1:
                        back_edges = back_edges + 1
            else:
                state[u] = 2
                post[u] = post_idx
                post_idx = post_idx + 1
                sp = sp - 1
        i = 0
        while i < n:
            if post[i] >= 0:
                rpo[i] = post_idx - 1 - post[i]
                checksum = (checksum * 23 + rpo[i] * (i + 1)) % 16777213
            i = i + 1
        checksum = (checksum * 31 + back_edges * 101 + post_idx) % 16777213
        cfg = cfg + 1
    return checksum & 0x7FFFFFFF
