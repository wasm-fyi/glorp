HEAD: list[int] = [0] * 65
TO: list[int] = [0] * 256
DEG: list[int] = [0] * 64
COLOR: list[int] = [0] * 64
DIST: list[int] = [0] * 64
QUEUE: list[int] = [0] * 64


def benchmark() -> int:
    # 64-node undirected graph in CSR (up to 256 directed half-edges)
    n: int = 64
    head: list[int] = HEAD
    to: list[int] = TO
    deg: list[int] = DEG
    color: list[int] = COLOR
    dist: list[int] = DIST
    queue: list[int] = QUEUE

    # Build a 64-node bipartite graph (even <-> odd) on even trials, and add an odd cycle on odd trials
    rng: int = 556677
    checksum: int = 0
    bip_pass: int = 0

    trial: int = 0
    while trial < 4:
        # Fixed 4 neighbors per node -> 256 half-edges total
        u: int = 0
        while u < n:
            head[u] = u * 4
            deg[u] = 0
            u = u + 1
        head[n] = 256

        # Construct symmetric edges: ring edges (u <-> u+1) + chord edges
        u = 0
        while u < n:
            base: int = u * 4
            to[base] = (u + 1) & 63
            to[base + 1] = (u + 63) & 63
            # Chord to opposite parity (preserves bipartiteness)
            ch: int = (u ^ 11) & 63
            to[base + 2] = ch
            # 4th edge: opposite parity on even trials, same parity (odd cycle!) on odd trials
            if (trial & 1) == 0:
                to[base + 3] = (u + 15) & 63
            else:
                to[base + 3] = (u + 14) & 63
            u = u + 1

        # Bipartiteness 2-coloring via BFS
        i: int = 0
        while i < n:
            color[i] = -1
            i = i + 1

        is_bip: int = 1
        start: int = 0
        while start < n:
            if color[start] == -1:
                color[start] = 0
                qh: int = 0
                qt: int = 0
                queue[qt] = start
                qt = qt + 1
                while qh < qt:
                    cur: int = queue[qh]
                    qh = qh + 1
                    ei: int = head[cur]
                    while ei < head[cur + 1]:
                        nb: int = to[ei]
                        if color[nb] == -1:
                            color[nb] = 1 - color[cur]
                            queue[qt] = nb
                            qt = qt + 1
                        elif color[nb] == color[cur]:
                            is_bip = 0
                        ei = ei + 1
            start = start + 1

        if is_bip == 1:
            bip_pass = bip_pass + 1

        # Multi-source BFS eccentricity sweeps from 8 sources for diameter lower bound
        max_ecc: int = 0
        src_k: int = 0
        while src_k < 8:
            rng = (rng * 1597 + 51749) & 1048575
            src: int = (src_k * 8 + ((rng >> 10) & 7)) & 63
            i = 0
            while i < n:
                dist[i] = -1
                i = i + 1
            dist[src] = 0
            qh2: int = 0
            qt2: int = 0
            queue[qt2] = src
            qt2 = qt2 + 1
            while qh2 < qt2:
                cur2: int = queue[qh2]
                qh2 = qh2 + 1
                d_cur: int = dist[cur2]
                if d_cur > max_ecc:
                    max_ecc = d_cur
                ei2: int = head[cur2]
                while ei2 < head[cur2 + 1]:
                    nb2: int = to[ei2]
                    if dist[nb2] == -1:
                        dist[nb2] = d_cur + 1
                        queue[qt2] = nb2
                        qt2 = qt2 + 1
                    ei2 = ei2 + 1
            src_k = src_k + 1

        checksum = (checksum * 31 + is_bip * 97 + max_ecc * 19) % 16777213
        trial = trial + 1

    return (checksum + bip_pass * 503) % 16777213
