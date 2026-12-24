def dsu_find(parent: list[int], x: int) -> int:
    root: int = x
    while parent[root] != root:
        root = parent[root]
    cur: int = x
    while parent[cur] != root:
        nxt: int = parent[cur]
        parent[cur] = root
        cur = nxt
    return root


EU: list[int] = [0] * 160
EV: list[int] = [0] * 160
EW: list[int] = [0] * 160
PARENT: list[int] = [0] * 64
RANK: list[int] = [0] * 64


def benchmark() -> int:
    # 64-node weighted graph with 160 edges
    n: int = 64
    m: int = 160
    eu: list[int] = EU
    ev: list[int] = EV
    ew: list[int] = EW
    parent: list[int] = PARENT
    rank: list[int] = RANK

    rng: int = 314159
    # Ensure spanning backbone + random cross edges
    i: int = 0
    while i < m:
        rng = (rng * 1597 + 51749) & 1048575
        if i < n - 1:
            u: int = i
            v: int = i + 1
        else:
            u = (rng >> 6) & 63
            v = (rng >> 12) & 63
            if u == v:
                v = (v + 1) & 63
        w: int = 1 + ((rng >> 4) % 500)
        eu[i] = u
        ev[i] = v
        ew[i] = w
        i = i + 1

    # Shell sort edges by weight ascending
    gap: int = m >> 1
    while gap > 0:
        i = gap
        while i < m:
            tu: int = eu[i]
            tv: int = ev[i]
            tw: int = ew[i]
            j: int = i
            while j >= gap and ew[j - gap] > tw:
                eu[j] = eu[j - gap]
                ev[j] = ev[j - gap]
                ew[j] = ew[j - gap]
                j = j - gap
            eu[j] = tu
            ev[j] = tv
            ew[j] = tw
            i = i + 1
        gap = gap >> 1

    # Kruskal MST with union-by-rank and path compression
    i = 0
    while i < n:
        parent[i] = i
        rank[i] = 0
        i = i + 1

    mst_weight: int = 0
    edges_used: int = 0
    checksum: int = 0
    i = 0
    while i < m and edges_used < n - 1:
        ru: int = dsu_find(parent, eu[i])
        rv: int = dsu_find(parent, ev[i])
        if ru != rv:
            if rank[ru] < rank[rv]:
                parent[ru] = rv
            elif rank[ru] > rank[rv]:
                parent[rv] = ru
            else:
                parent[rv] = ru
                rank[ru] = rank[ru] + 1
            mst_weight = mst_weight + ew[i]
            edges_used = edges_used + 1
            checksum = (checksum * 31 + ew[i] + eu[i] + ev[i]) % 16777213
        i = i + 1

    return (checksum + mst_weight * 17 + edges_used * 101) % 16777213
