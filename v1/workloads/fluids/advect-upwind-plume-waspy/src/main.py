def get_c(buf: list[int], r: int, c: int) -> int:
    idx: int = r * 24 + c
    w: int = buf[idx >> 1]
    if (idx & 1) == 0:
        return w & 32767
    return (w >> 15) & 32767


def set_c(buf: list[int], r: int, c: int, val: int) -> int:
    idx: int = r * 24 + c
    wi: int = idx >> 1
    w: int = buf[wi]
    v: int = val & 32767
    if (idx & 1) == 0:
        buf[wi] = (w & (32767 << 15)) | v
    else:
        buf[wi] = (w & 32767) | (v << 15)
    return 0


CONC: list[int] = [0] * 288
NXT: list[int] = [0] * 288


def benchmark() -> int:
    # 24x24 scalar concentration field packed 2 cells per int (288 ints each)
    conc: list[int] = CONC
    nxt: list[int] = NXT
    z: int = 0
    while z < 288:
        conc[z] = 0
        nxt[z] = 0
        z = z + 1

    # Initial plume source around (6, 6)
    r: int = 0
    while r < 24:
        c: int = 0
        while c < 24:
            dr: int = r - 6
            dc: int = c - 6
            d2: int = dr * dr + dc * dc
            if d2 <= 16:
                set_c(conc, r, c, 4096 - d2 * 200)
            else:
                set_c(conc, r, c, 0)
            c = c + 1
        r = r + 1

    # First-order upwind advection in a swirling 2D velocity field
    step: int = 0
    while step < 20:
        r = 1
        while r < 23:
            c = 1
            while c < 23:
                # Divergence-free rotational + mean drift velocity (fixed-point / 256)
                vx: int = 48 + (12 - r) * 3
                vy: int = 36 + (c - 12) * 3
                cur: int = get_c(conc, r, c)

                if vx >= 0:
                    dudx: int = cur - get_c(conc, r, c - 1)
                else:
                    dudx = get_c(conc, r, c + 1) - cur

                if vy >= 0:
                    dudy: int = cur - get_c(conc, r - 1, c)
                else:
                    dudy = get_c(conc, r + 1, c) - cur

                upd: int = cur - ((vx * dudx + vy * dudy) >> 8)
                if upd < 0:
                    upd = 0
                elif upd > 32767:
                    upd = 32767
                set_c(nxt, r, c, upd)
                c = c + 1
            r = r + 1

        # Copy interior back and refresh source cell
        i: int = 0
        while i < 288:
            conc[i] = nxt[i]
            i = i + 1
        set_c(conc, 6, 6, 4096)
        step = step + 1

    checksum: int = 0
    r = 0
    while r < 24:
        c = 0
        while c < 24:
            checksum = (checksum * 19 + get_c(conc, r, c)) % 16777213
            c = c + 1
        r = r + 1
    return checksum
