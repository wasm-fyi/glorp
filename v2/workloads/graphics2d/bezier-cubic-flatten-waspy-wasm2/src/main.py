def abs_i(v: int) -> int:
    return -v if v < 0 else v


def flatness_err(
    x0: int, y0: int, x1: int, y1: int, x2: int, y2: int, x3: int, y3: int
) -> int:
    # Deviation of control points P1, P2 from chord P0-P3 (scaled by 3)
    ux: int = abs_i(3 * x1 - 2 * x0 - x3)
    uy: int = abs_i(3 * y1 - 2 * y0 - y3)
    vx: int = abs_i(3 * x2 - x0 - 2 * x3)
    vy: int = abs_i(3 * y2 - y0 - 2 * y3)
    mx: int = ux if ux > vx else vx
    my: int = uy if uy > vy else vy
    return mx + my


def benchmark() -> int:
    # Explicit stack for iterative de Casteljau cubic Bezier subdivision (max depth 16)
    sx0: list[int] = [0] * 32
    sy0: list[int] = [0] * 32
    sx1: list[int] = [0] * 32
    sy1: list[int] = [0] * 32
    sx2: list[int] = [0] * 32
    sy2: list[int] = [0] * 32
    sx3: list[int] = [0] * 32
    sy3: list[int] = [0] * 32
    sdep: list[int] = [0] * 32

    rng: int = 818181
    tol: int = 96  # Fixed-point (scale 16) flatness tolerance
    total_segs: int = 0
    total_len: int = 0
    checksum: int = 0

    curve: int = 0
    while curve < 32:
        rng = (rng * 1597 + 51749) & 1048575
        sx0[0] = ((rng >> 2) & 1023) << 4
        sy0[0] = ((rng >> 10) & 1023) << 4
        rng = (rng * 1597 + 51749) & 1048575
        sx1[0] = ((rng >> 2) & 1023) << 4
        sy1[0] = ((rng >> 10) & 1023) << 4
        rng = (rng * 1597 + 51749) & 1048575
        sx2[0] = ((rng >> 2) & 1023) << 4
        sy2[0] = ((rng >> 10) & 1023) << 4
        rng = (rng * 1597 + 51749) & 1048575
        sx3[0] = ((rng >> 2) & 1023) << 4
        sy3[0] = ((rng >> 10) & 1023) << 4
        sdep[0] = 0
        top: int = 1

        while top > 0:
            top = top - 1
            x0: int = sx0[top]
            y0: int = sy0[top]
            x1: int = sx1[top]
            y1: int = sy1[top]
            x2: int = sx2[top]
            y2: int = sy2[top]
            x3: int = sx3[top]
            y3: int = sy3[top]
            dep: int = sdep[top]

            if dep >= 8 or flatness_err(x0, y0, x1, y1, x2, y2, x3, y3) <= tol or top >= 30:
                total_segs = total_segs + 1
                seg_l: int = abs_i(x3 - x0) + abs_i(y3 - y0)
                total_len = (total_len + (seg_l >> 4)) % 16777213
                checksum = (checksum * 31 + ((x3 >> 4) ^ (y3 >> 4))) % 16777213
            else:
                # de Casteljau midpoint split
                x01: int = (x0 + x1) >> 1
                y01: int = (y0 + y1) >> 1
                x12: int = (x1 + x2) >> 1
                y12: int = (y1 + y2) >> 1
                x23: int = (x2 + x3) >> 1
                y23: int = (y2 + y3) >> 1
                x012: int = (x01 + x12) >> 1
                y012: int = (y01 + y12) >> 1
                x123: int = (x12 + x23) >> 1
                y123: int = (y12 + y23) >> 1
                xm: int = (x012 + x123) >> 1
                ym: int = (y012 + y123) >> 1

                # Push right half
                sx0[top] = xm
                sy0[top] = ym
                sx1[top] = x123
                sy1[top] = y123
                sx2[top] = x23
                sy2[top] = y23
                sx3[top] = x3
                sy3[top] = y3
                sdep[top] = dep + 1
                top = top + 1

                # Push left half
                sx0[top] = x0
                sy0[top] = y0
                sx1[top] = x01
                sy1[top] = y01
                sx2[top] = x012
                sy2[top] = y012
                sx3[top] = xm
                sy3[top] = ym
                sdep[top] = dep + 1
                top = top + 1
        curve = curve + 1

    return (checksum + total_segs * 101 + total_len) % 16777213
