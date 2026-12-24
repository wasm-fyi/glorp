HEAD: list[int] = [0] * 65
TO: list[int] = [0] * 192
INDEG: list[int] = [0] * 64
LAYER: list[int] = [0] * 64
DUR: list[int] = [0] * 64
CRIT: list[int] = [0] * 64
QUEUE: list[int] = [0] * 64


def benchmark() -> int:
    # 64-node synthetic DAG with up to 192 edges
    n: int = 64
    head: list[int] = HEAD
    to: list[int] = TO
    indeg: list[int] = INDEG
    layer: list[int] = LAYER
    dur: list[int] = DUR
    crit: list[int] = CRIT
    queue: list[int] = QUEUE

    rng: int = 909091
    checksum: int = 0

    trial: int = 0
    while trial < 6:
        i: int = 0
        while i < n:
            indeg[i] = 0
            layer[i] = 0
            rng = (rng * 1597 + 51749) & 1048575
            dur[i] = 2 + ((rng >> 8) & 15)
            crit[i] = dur[i]
            i = i + 1

        # Build strictly forward edges (u -> v with u < v) so graph is guaranteed acyclic
        e_idx: int = 0
        u: int = 0
        while u < n:
            head[u] = e_idx
            rem: int = n - 1 - u
            if rem > 0:
                deg: int = 3 if rem >= 3 else rem
                k: int = 0
                while k < deg and e_idx < 192:
                    rng = (rng * 1597 + 51749) & 1048575
                    span: int = 1 + ((rng >> 6) % rem)
                    if span > 12:
                        span = 1 + (span % 12)
                    if u + span >= n:
                        span = rem
                    v: int = u + span
                    to[e_idx] = v
                    indeg[v] = indeg[v] + 1
                    e_idx = e_idx + 1
                    k = k + 1
            u = u + 1
        head[n] = e_idx

        # Kahn's topological sort computing execution layers & critical path lengths
        q_head: int = 0
        q_tail: int = 0
        i = 0
        while i < n:
            if indeg[i] == 0:
                queue[q_tail] = i
                q_tail = q_tail + 1
            i = i + 1

        max_layer: int = 0
        max_crit: int = 0
        processed: int = 0
        while q_head < q_tail:
            cur: int = queue[q_head]
            q_head = q_head + 1
            processed = processed + 1
            if layer[cur] > max_layer:
                max_layer = layer[cur]
            if crit[cur] > max_crit:
                max_crit = crit[cur]

            ei: int = head[cur]
            while ei < head[cur + 1]:
                nxt: int = to[ei]
                if layer[cur] + 1 > layer[nxt]:
                    layer[nxt] = layer[cur] + 1
                cand_c: int = crit[cur] + dur[nxt]
                if cand_c > crit[nxt]:
                    crit[nxt] = cand_c
                indeg[nxt] = indeg[nxt] - 1
                if indeg[nxt] == 0:
                    queue[q_tail] = nxt
                    q_tail = q_tail + 1
                ei = ei + 1

        checksum = (checksum * 31 + processed * 7 + max_layer * 53 + max_crit * 19) % 16777213
        i = 0
        while i < n:
            checksum = (checksum + layer[i] * 3 + crit[i]) % 16777213
            i = i + 1
        trial = trial + 1

    return checksum
