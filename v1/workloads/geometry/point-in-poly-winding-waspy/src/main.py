def is_left(x0: int, y0: int, x1: int, y1: int, px: int, py: int) -> int:
    return (x1 - x0) * (py - y0) - (px - x0) * (y1 - y0)


def winding_number(vx: list[int], vy: list[int], n: int, px: int, py: int) -> int:
    wn: int = 0
    i: int = 0
    while i < n:
        j: int = i + 1
        if j == n:
            j = 0
        y0: int = vy[i]
        y1: int = vy[j]
        if y0 <= py:
            if y1 > py:
                if is_left(vx[i], y0, vx[j], y1, px, py) > 0:
                    wn = wn + 1
        else:
            if y1 <= py:
                if is_left(vx[i], y0, vx[j], y1, px, py) < 0:
                    wn = wn - 1
        i = i + 1
    return wn


def benchmark() -> int:
    # Build a non-convex 24-vertex jagged star polygon
    n: int = 24
    vx: list[int] = [0] * 24
    vy: list[int] = [0] * 24
    cos_t: list[int] = [
        256, 247, 222, 181, 128, 66, 0, -66, -128, -181, -222, -247,
        -256, -247, -222, -181, -128, -66, 0, 66, 128, 181, 222, 247,
    ]
    sin_t: list[int] = [
        0, 66, 128, 181, 222, 247, 256, 247, 222, 181, 128, 66,
        0, -66, -128, -181, -222, -247, -256, -247, -222, -181, -128, -66,
    ]

    i: int = 0
    while i < n:
        # Alternating outer/inner radii create deep non-convex concavities
        rad: int = 380 if (i & 1) == 0 else 150
        vx[i] = 500 + ((rad * cos_t[i]) >> 8)
        vy[i] = 500 + ((rad * sin_t[i]) >> 8)
        i = i + 1

    rng: int = 334455
    inside_cnt: int = 0
    checksum: int = 0
    q: int = 0
    while q < 1000:
        rng = (rng * 1597 + 51749) & 1048575
        qx: int = 50 + ((rng >> 2) % 900)
        qy: int = 50 + ((rng >> 9) % 900)
        wn: int = winding_number(vx, vy, n, qx, qy)
        if wn != 0:
            inside_cnt = inside_cnt + 1
            checksum = (checksum * 19 + (qx & 255) + (qy & 255)) % 16777213
        q = q + 1

    return (checksum + inside_cnt * 1009) % 16777213
