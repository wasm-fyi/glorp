HEAD: list[int] = [0] * 49
TO: list[int] = [0] * 144
DISC: list[int] = [0] * 48
LOW: list[int] = [0] * 48
ON_STK: list[int] = [0] * 48
COMP: list[int] = [0] * 48
TAR_STK: list[int] = [0] * 48
DFS_U: list[int] = [0] * 48
DFS_E: list[int] = [0] * 48


def benchmark() -> int:
    # 48-node directed graph in CSR (3 outgoing edges per node = 144 edges)
    n: int = 48
    head: list[int] = HEAD
    to: list[int] = TO
    disc: list[int] = DISC
    low: list[int] = LOW
    on_stk: list[int] = ON_STK
    comp: list[int] = COMP
    tar_stk: list[int] = TAR_STK
    dfs_u: list[int] = DFS_U
    dfs_e: list[int] = DFS_E

    rng: int = 123499
    e_idx: int = 0
    u: int = 0
    while u < n:
        head[u] = e_idx
        k: int = 0
        while k < 3:
            rng = (rng * 1597 + 51749) & 1048575
            # Bias toward local clusters + occasional back-edges to form non-trivial SCCs
            if k == 0:
                v: int = (u + 1 + ((rng >> 10) & 3)) % n
            else:
                v = (rng >> 6) % n
            to[e_idx] = v
            e_idx = e_idx + 1
            k = k + 1
        disc[u] = -1
        comp[u] = -1
        on_stk[u] = 0
        u = u + 1
    head[n] = e_idx

    timer: int = 0
    tar_top: int = 0
    scc_count: int = 0
    largest_scc: int = 0

    start: int = 0
    while start < n:
        if disc[start] == -1:
            d_top: int = 0
            disc[start] = timer
            low[start] = timer
            timer = timer + 1
            tar_stk[tar_top] = start
            tar_top = tar_top + 1
            on_stk[start] = 1
            dfs_u[d_top] = start
            dfs_e[d_top] = head[start]
            d_top = d_top + 1

            while d_top > 0:
                cur: int = dfs_u[d_top - 1]
                ei: int = dfs_e[d_top - 1]
                if ei < head[cur + 1]:
                    dfs_e[d_top - 1] = ei + 1
                    nxt: int = to[ei]
                    if disc[nxt] == -1:
                        disc[nxt] = timer
                        low[nxt] = timer
                        timer = timer + 1
                        tar_stk[tar_top] = nxt
                        tar_top = tar_top + 1
                        on_stk[nxt] = 1
                        dfs_u[d_top] = nxt
                        dfs_e[d_top] = head[nxt]
                        d_top = d_top + 1
                    elif on_stk[nxt] == 1:
                        if disc[nxt] < low[cur]:
                            low[cur] = disc[nxt]
                else:
                    d_top = d_top - 1
                    if d_top > 0:
                        par: int = dfs_u[d_top - 1]
                        if low[cur] < low[par]:
                            low[par] = low[cur]
                    if low[cur] == disc[cur]:
                        sz: int = 0
                        while True:
                            tar_top = tar_top - 1
                            w: int = tar_stk[tar_top]
                            on_stk[w] = 0
                            comp[w] = scc_count
                            sz = sz + 1
                            if w == cur:
                                break
                        if sz > largest_scc:
                            largest_scc = sz
                        scc_count = scc_count + 1
        start = start + 1

    # Count condensation DAG edges (edges between distinct SCCs)
    cond_edges: int = 0
    checksum: int = (scc_count * 997 + largest_scc * 37) % 16777213
    u = 0
    while u < n:
        ei2: int = head[u]
        while ei2 < head[u + 1]:
            if comp[u] != comp[to[ei2]]:
                cond_edges = cond_edges + 1
            ei2 = ei2 + 1
        checksum = (checksum * 17 + comp[u] + low[u]) % 16777213
        u = u + 1
    return (checksum + cond_edges * 13) % 16777213
