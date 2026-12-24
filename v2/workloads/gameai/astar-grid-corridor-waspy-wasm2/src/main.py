def manhattan(a: int, b: int, w: int) -> int:
    ar: int = a // w
    ac: int = a % w
    br: int = b // w
    bc: int = b % w
    dr: int = ar - br
    if dr < 0:
        dr = -dr
    dc: int = ac - bc
    if dc < 0:
        dc = -dc
    return dr + dc


def heap_push(hf: list[int], hn: list[int], size: int, f: int, node: int) -> int:
    i: int = size
    hf[i] = f
    hn[i] = node
    while i > 0:
        p: int = (i - 1) >> 1
        if hf[p] <= hf[i]:
            break
        tf: int = hf[p]
        tn: int = hn[p]
        hf[p] = hf[i]
        hn[p] = hn[i]
        hf[i] = tf
        hn[i] = tn
        i = p
    return size + 1


def heap_pop(hf: list[int], hn: list[int], size: int) -> int:
    last: int = size - 1
    hf[0] = hf[last]
    hn[0] = hn[last]
    i: int = 0
    while True:
        l: int = (i << 1) + 1
        r: int = l + 1
        sm: int = i
        if l < last and hf[l] < hf[sm]:
            sm = l
        if r < last and hf[r] < hf[sm]:
            sm = r
        if sm == i:
            break
        tf: int = hf[i]
        tn: int = hn[i]
        hf[i] = hf[sm]
        hn[i] = hn[sm]
        hf[sm] = tf
        hn[sm] = tn
        i = sm
    return last


WALLS: list[int] = [0] * 144
G_SCORE: list[int] = [0] * 144
CLOSED: list[int] = [0] * 144
HEAP_F: list[int] = [0] * 144
HEAP_N: list[int] = [0] * 144


def benchmark() -> int:
    # 12x12 dungeon grids (144 cells)
    w: int = 12
    n: int = 144
    walls: list[int] = WALLS
    g_score: list[int] = G_SCORE
    closed: list[int] = CLOSED
    heap_f: list[int] = HEAP_F
    heap_n: list[int] = HEAP_N

    checksum: int = 0
    found_cnt: int = 0
    rng: int = 884423

    trial: int = 0
    while trial < 12:
        i: int = 0
        while i < n:
            rng = (rng * 1597 + 51749) & 1048575
            walls[i] = 1 if ((rng >> 12) & 7) < 2 else 0
            g_score[i] = 999999
            closed[i] = 0
            i = i + 1

        start: int = 0
        goal: int = n - 1
        walls[start] = 0
        walls[goal] = 0
        # Carve guaranteed diagonal-step corridor gaps to keep maps interesting
        k: int = 0
        while k < w - 1:
            walls[k * w + k] = 0
            walls[k * w + k + 1] = 0
            k = k + 1

        g_score[start] = 0
        hsize: int = 0
        hsize = heap_push(heap_f, heap_n, hsize, manhattan(start, goal, w), start)
        expanded: int = 0
        best_dist: int = -1

        while hsize > 0:
            cur: int = heap_n[0]
            hsize = heap_pop(heap_f, heap_n, hsize)
            if closed[cur] == 1:
                continue
            closed[cur] = 1
            expanded = expanded + 1
            if cur == goal:
                best_dist = g_score[cur]
                break
            cr: int = cur // w
            cc: int = cur % w
            ng: int = g_score[cur] + 1
            d: int = 0
            while d < 4:
                nr: int = cr
                nc: int = cc
                if d == 0:
                    nr = cr - 1
                elif d == 1:
                    nr = cr + 1
                elif d == 2:
                    nc = cc - 1
                else:
                    nc = cc + 1
                if nr >= 0 and nr < w and nc >= 0 and nc < w:
                    nb: int = nr * w + nc
                    if walls[nb] == 0 and closed[nb] == 0 and ng < g_score[nb]:
                        g_score[nb] = ng
                        if hsize < 144:
                            hsize = heap_push(heap_f, heap_n, hsize, ng + manhattan(nb, goal, w), nb)
                d = d + 1

        if best_dist >= 0:
            found_cnt = found_cnt + 1
            checksum = (checksum * 31 + best_dist * 17 + expanded) % 16777213
        else:
            checksum = (checksum * 31 + expanded + 5) % 16777213
        trial = trial + 1

    return (checksum + found_cnt * 101) % 16777213
