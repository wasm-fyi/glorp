def clamp(v: int, lo: int, hi: int) -> int:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def benchmark() -> int:
    n: int = 48
    px: list[int] = [0] * 48
    py: list[int] = [0] * 48
    vx: list[int] = [0] * 48
    vy: list[int] = [0] * 48
    ax: list[int] = [0] * 48
    ay: list[int] = [0] * 48

    rng: int = 271829
    i: int = 0
    while i < n:
        rng = (rng * 1597 + 51749) & 1048575
        px[i] = 100 + ((rng >> 4) % 1800)
        rng = (rng * 1597 + 51749) & 1048575
        py[i] = 100 + ((rng >> 4) % 1800)
        vx[i] = ((rng >> 4) & 63) - 32
        vy[i] = ((rng >> 10) & 63) - 32
        i = i + 1

    sep_r2: int = 120 * 120
    vis_r2: int = 360 * 360

    step: int = 0
    while step < 16:
        i = 0
        while i < n:
            sep_x: int = 0
            sep_y: int = 0
            ali_x: int = 0
            ali_y: int = 0
            coh_x: int = 0
            coh_y: int = 0
            cnt: int = 0
            j: int = 0
            while j < n:
                if i != j:
                    dx: int = px[j] - px[i]
                    dy: int = py[j] - py[i]
                    d2: int = dx * dx + dy * dy
                    if d2 < vis_r2:
                        ali_x = ali_x + vx[j]
                        ali_y = ali_y + vy[j]
                        coh_x = coh_x + px[j]
                        coh_y = coh_y + py[j]
                        cnt = cnt + 1
                        if d2 < sep_r2:
                            sep_x = sep_x - dx
                            sep_y = sep_y - dy
                j = j + 1

            fx: int = sep_x >> 3
            fy: int = sep_y >> 3
            if cnt > 0:
                avg_vx: int = ali_x // cnt
                avg_vy: int = ali_y // cnt
                fx = fx + ((avg_vx - vx[i]) >> 3)
                fy = fy + ((avg_vy - vy[i]) >> 3)
                avg_px: int = coh_x // cnt
                avg_py: int = coh_y // cnt
                fx = fx + ((avg_px - px[i]) >> 5)
                fy = fy + ((avg_py - py[i]) >> 5)

            # Soft arena boundary steering
            if px[i] < 160:
                fx = fx + 12
            elif px[i] > 1840:
                fx = fx - 12
            if py[i] < 160:
                fy = fy + 12
            elif py[i] > 1840:
                fy = fy - 12

            ax[i] = clamp(fx, -24, 24)
            ay[i] = clamp(fy, -24, 24)
            i = i + 1

        i = 0
        while i < n:
            vx[i] = clamp(vx[i] + ax[i], -64, 64)
            vy[i] = clamp(vy[i] + ay[i], -64, 64)
            px[i] = clamp(px[i] + vx[i], 0, 2000)
            py[i] = clamp(py[i] + vy[i], 0, 2000)
            i = i + 1
        step = step + 1

    checksum: int = 0
    i = 0
    while i < n:
        checksum = (checksum * 31 + px[i] + py[i] + (vx[i] + 64) + (vy[i] + 64)) % 16777213
        i = i + 1
    return checksum
