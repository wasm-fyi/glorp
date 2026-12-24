def plot_band(band: list[int], y0: int, x: int, y: int, val: int) -> int:
    if x < 0 or x >= 64 or y < y0 or y >= y0 + 16:
        return 0
    idx: int = (y - y0) * 64 + x
    wi: int = idx // 3
    sh: int = (idx % 3) * 8
    cur: int = (band[wi] >> sh) & 255
    nv: int = cur + val
    if nv > 255:
        nv = 255
    mask: int = 255 << sh
    band[wi] = (band[wi] & (~mask)) | (nv << sh)
    return 0


def draw_line_band(band: list[int], y0: int, x0: int, y_start: int, x1: int, y1: int, aa: int) -> int:
    dx: int = x1 - x0
    sx: int = 1
    if dx < 0:
        dx = -dx
        sx = -1
    dy: int = y1 - y_start
    sy: int = 1
    if dy < 0:
        dy = -dy
        sy = -1

    err: int = dx - dy
    x: int = x0
    y: int = y_start
    steps: int = 0
    while steps < 130:
        plot_band(band, y0, x, y, 160)
        if aa == 1:
            # Anti-aliased neighbor coverage proportional to residual error
            e_abs: int = err if err >= 0 else -err
            denom: int = dx + dy + 1
            cov: int = 96 - (e_abs * 96) // denom
            if cov > 0:
                plot_band(band, y0, x, y + sy, cov >> 1)
                plot_band(band, y0, x + sx, y, cov >> 1)
        if x == x1 and y == y1:
            break
        e2: int = err << 1
        if e2 > -dy:
            err = err - dy
            x = x + sx
        if e2 < dx:
            err = err + dx
            y = y + sy
        steps = steps + 1
    return 0


BAND: list[int] = [0] * 342
LX0: list[int] = [0] * 48
LY0: list[int] = [0] * 48
LX1: list[int] = [0] * 48
LY1: list[int] = [0] * 48


def benchmark() -> int:
    # Full 64x64 grayscale framebuffer rendered in 4 horizontal 64x16 bands (342 packed 24-bit ints)
    band: list[int] = BAND
    lx0: list[int] = LX0
    ly0: list[int] = LY0
    lx1: list[int] = LX1
    ly1: list[int] = LY1

    rng: int = 445567
    i: int = 0
    while i < 48:
        rng = (rng * 1597 + 51749) & 1048575
        lx0[i] = (rng >> 6) & 63
        ly0[i] = (rng >> 12) & 63
        rng = (rng * 1597 + 51749) & 1048575
        lx1[i] = (rng >> 6) & 63
        ly1[i] = (rng >> 12) & 63
        i = i + 1

    checksum: int = 0
    b_idx: int = 0
    while b_idx < 4:
        k: int = 0
        while k < 342:
            band[k] = 0
            k = k + 1
        y_base: int = b_idx * 16
        i = 0
        while i < 48:
            draw_line_band(band, y_base, lx0[i], ly0[i], lx1[i], ly1[i], i & 1)
            i = i + 1
        k = 0
        while k < 342:
            w: int = band[k]
            checksum = (checksum * 17 + (w & 255) + ((w >> 8) & 255) + ((w >> 16) & 255)) % 16777213
            k = k + 1
        b_idx = b_idx + 1

    return checksum
