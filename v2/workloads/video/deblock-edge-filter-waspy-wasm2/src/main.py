def abs_v(x: int) -> int:
    return x if x >= 0 else -x


def clamp_v(v: int, lo: int, hi: int) -> int:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def filter_edge(img: list[int], idx0: int, step: int, alpha: int, beta: int, tc: int) -> int:
    p1: int = img[idx0 - 2 * step]
    p0: int = img[idx0 - step]
    q0: int = img[idx0]
    q1: int = img[idx0 + step]
    if abs_v(p0 - q0) < alpha and abs_v(p1 - p0) < beta and abs_v(q1 - q0) < beta:
        delta: int = clamp_v(((q0 - p0) * 4 + (p1 - q1) + 4) >> 3, -tc, tc)
        img[idx0 - step] = clamp_v(p0 + delta, 0, 255)
        img[idx0] = clamp_v(q0 - delta, 0, 255)
        return 1
    return 0


def benchmark() -> int:
    # 16x16 luma macroblock with 4x4 sub-block edges
    w: int = 16
    img: list[int] = [0] * (w * w)
    seed: int = 62143
    checksum: int = 0
    filtered_edges: int = 0

    frame: int = 0
    while frame < 48:
        y: int = 0
        while y < w:
            x: int = 0
            while x < w:
                seed = (seed * 1571 + 19531) & 0x7FFF
                # Blocky base + slight edge discontinuities at 4x4 boundaries
                bx: int = x >> 2
                by: int = y >> 2
                img[y * w + x] = (60 + bx * 14 + by * 11 + (seed & 15)) & 255
                x = x + 1
            y = y + 1

        alpha: int = 24
        beta: int = 12
        # Vertical 4x4 edges at x = 4, 8, 12
        ex: int = 4
        while ex < w:
            bs: int = 2 if (ex == 8) else 1
            tc: int = bs * 4
            y = 0
            while y < w:
                filtered_edges = filtered_edges + filter_edge(img, y * w + ex, 1, alpha, beta, tc)
                y = y + 1
            ex = ex + 4

        # Horizontal 4x4 edges at y = 4, 8, 12
        ey: int = 4
        while ey < w:
            bs2: int = 2 if (ey == 8) else 1
            tc2: int = bs2 * 4
            x = 0
            while x < w:
                filtered_edges = filtered_edges + filter_edge(img, ey * w + x, w, alpha, beta, tc2)
                x = x + 1
            ey = ey + 4

        i: int = 0
        while i < 256:
            checksum = (checksum * 29 + img[i]) % 16777213
            i = i + 1
        frame = frame + 1

    return (checksum + filtered_edges * 7) % 16777213
