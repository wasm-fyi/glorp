EX: list[int] = [0] * 48
EY: list[int] = [0] * 48
VX: list[int] = [0] * 48
VY: list[int] = [0] * 48
HALF: list[int] = [0] * 48
CELL_HEAD: list[int] = [0] * 64
NODE_ENT: list[int] = [0] * 192
NODE_NXT: list[int] = [0] * 192


def benchmark() -> int:
    # Uniform 8x8 spatial hash grid (64 cells), 48 moving AABBs, linked-list cell buckets
    n_ent: int = 48
    grid_w: int = 8
    ncells: int = 64
    ex: list[int] = EX
    ey: list[int] = EY
    vx: list[int] = VX
    vy: list[int] = VY
    half: list[int] = HALF
    cell_head: list[int] = CELL_HEAD
    # Max 4 cell entries per entity -> 192 nodes
    node_ent: list[int] = NODE_ENT
    node_nxt: list[int] = NODE_NXT
    checksum: int = 0
    seed: int = 6007
    i: int = 0
    while i < n_ent:
        seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
        ex[i] = (seed >> 8) & 255
        seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
        ey[i] = (seed >> 8) & 255
        vx[i] = (((seed >> 8) & 7) - 3)
        vy[i] = (((seed >> 11) & 7) - 3)
        half[i] = 6 + ((seed >> 6) & 7)
        i = i + 1
    step: int = 0
    while step < 48:
        c: int = 0
        while c < ncells:
            cell_head[c] = -1
            c = c + 1
        pool: int = 0
        i = 0
        while i < n_ent:
            ex[i] = (ex[i] + vx[i]) & 255
            ey[i] = (ey[i] + vy[i]) & 255
            h: int = half[i]
            x0: int = (ex[i] - h) >> 5
            x1: int = (ex[i] + h) >> 5
            y0: int = (ey[i] - h) >> 5
            y1: int = (ey[i] + h) >> 5
            if x0 < 0:
                x0 = 0
            if x1 >= grid_w:
                x1 = grid_w - 1
            if y0 < 0:
                y0 = 0
            if y1 >= grid_w:
                y1 = grid_w - 1
            cy: int = y0
            while cy <= y1:
                cx: int = x0
                while cx <= x1:
                    if pool < 192:
                        cid: int = cy * grid_w + cx
                        node_ent[pool] = i
                        node_nxt[pool] = cell_head[cid]
                        cell_head[cid] = pool
                        pool = pool + 1
                    cx = cx + 1
                cy = cy + 1
            i = i + 1
        overlaps: int = 0
        c = 0
        while c < ncells:
            n1: int = cell_head[c]
            while n1 != -1:
                a: int = node_ent[n1]
                n2: int = node_nxt[n1]
                while n2 != -1:
                    b: int = node_ent[n2]
                    dx: int = ex[a] - ex[b]
                    if dx < 0:
                        dx = -dx
                    dy: int = ey[a] - ey[b]
                    if dy < 0:
                        dy = -dy
                    rad: int = half[a] + half[b]
                    if dx <= rad and dy <= rad:
                        overlaps = overlaps + 1
                    n2 = node_nxt[n2]
                n1 = node_nxt[n1]
            c = c + 1
        checksum = (checksum * 29 + overlaps * 17 + pool) % 16777213
        step = step + 1
    return checksum & 0x7FFFFFFF
