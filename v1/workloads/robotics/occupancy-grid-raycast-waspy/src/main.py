def clamp_lo(v: int) -> int:
    if v < -64:
        return -64
    if v > 64:
        return 64
    return v

def get_cell(packed: list[int], idx: int) -> int:
    word: int = packed[idx >> 1]
    raw: int = word & 0xFF
    if (idx & 1) == 1:
        raw = (word >> 8) & 0xFF
    return raw - 128

def set_cell(packed: list[int], idx: int, val: int) -> int:
    enc: int = (val + 128) & 0xFF
    w_idx: int = idx >> 1
    word: int = packed[w_idx]
    if (idx & 1) == 0:
        packed[w_idx] = (word & 0xFF00) | enc
    else:
        packed[w_idx] = (word & 0x00FF) | (enc << 8)
    return 0

PACKED: list[int] = [0x8080] * 512

def benchmark() -> int:
    w: int = 32
    h: int = 32
    # Pack 2 cells per int (offset-128) -> 512 ints for full 32x32 log-odds grid
    packed: list[int] = PACKED
    ri: int = 0
    while ri < 512:
        packed[ri] = 0x8080
        ri += 1
    seed: int = 7331
    ray: int = 0
    while ray < 48:
        seed = (seed * 25173 + 13849) & 0xFFFF
        x0: int = 12 + (ray & 7)
        y0: int = 12 + ((ray >> 3) & 7)
        x1: int = seed & 31
        y1: int = (seed >> 5) & 31
        dx: int = x1 - x0
        sx: int = 1
        if dx < 0:
            dx = -dx
            sx = -1
        dy: int = y1 - y0
        sy: int = 1
        if dy < 0:
            dy = -dy
            sy = -1
        err: int = dx - dy
        cx: int = x0
        cy: int = y0
        steps: int = 0
        while steps < 64:
            idx: int = cy * w + cx
            cur_v: int = get_cell(packed, idx)
            if cx == x1 and cy == y1:
                set_cell(packed, idx, clamp_lo(cur_v + 12))
                break
            set_cell(packed, idx, clamp_lo(cur_v - 4))
            e2: int = err * 2
            if e2 > -dy:
                err -= dy
                cx += sx
            if e2 < dx:
                err += dx
                cy += sy
            steps += 1
        ray += 1
    occ_cells: int = 0
    free_cells: int = 0
    digest: int = 0
    i: int = 0
    while i < w * h:
        v: int = get_cell(packed, i)
        if v > 0:
            occ_cells += 1
        elif v < 0:
            free_cells += 1
        digest = (digest * 17 + v + 64) % 16777213
        i += 1
    return (digest + occ_cells * 131 + free_cells * 19) % 16777213
