def isqrt(n: int) -> int:
    if n <= 0:
        return 0
    x: int = n
    y: int = (x + 1) >> 1
    while y < x:
        x = y
        y = (x + n // x) >> 1
    return x


def smin_poly(a: int, b: int, k: int) -> int:
    # Quadratic polynomial smooth minimum in fixed-point (scale = 64)
    diff: int = a - b
    if diff < 0:
        diff = -diff
    h: int = k - diff
    if h < 0:
        h = 0
    m: int = a if a < b else b
    return m - (h * h) // (4 * k)


def benchmark() -> int:
    num_circles: int = 8
    cx: list[int] = [0] * 8
    cy: list[int] = [0] * 8
    rad: list[int] = [0] * 8
    scanline: list[int] = [0] * 32

    i: int = 0
    while i < num_circles:
        cx[i] = (6 + ((i * 7) % 20)) << 6
        cy[i] = (6 + ((i * 11) % 20)) << 6
        rad[i] = (4 + (i & 3)) << 6
        i = i + 1

    k_smooth: int = 192  # Blend radius = 3.0 pixels (fixed-point * 64)
    inside_px: int = 0
    checksum: int = 0

    y: int = 0
    while y < 32:
        py: int = (y << 6) + 32
        x: int = 0
        while x < 32:
            px: int = (x << 6) + 32
            d: int = 32767
            i = 0
            while i < num_circles:
                dx: int = px - cx[i]
                dy: int = py - cy[i]
                cd: int = isqrt(dx * dx + dy * dy) - rad[i]
                if i == 0:
                    d = cd
                else:
                    d = smin_poly(d, cd, k_smooth)
                i = i + 1
            if d <= 0:
                inside_px = inside_px + 1
            # Map signed distance to 0..255 grayscale ramp
            shade: int = 128 - (d >> 3)
            if shade < 0:
                shade = 0
            elif shade > 255:
                shade = 255
            scanline[x] = shade
            x = x + 1

        x = 0
        while x < 32:
            checksum = (checksum * 17 + scanline[x]) % 16777213
            x = x + 1
        y = y + 1

    return (checksum + inside_px * 131) % 16777213
