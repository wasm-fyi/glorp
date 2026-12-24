def isqrt(n: int) -> int:
    if n <= 0:
        return 0
    x: int = n
    y: int = (x + 1) >> 1
    while y < x:
        x = y
        y = (x + n // x) >> 1
    return x


def benchmark() -> int:
    # 32-vertex star-shaped simple polygons (8-octant cosine/sine lookup approximation)
    n: int = 32
    vx: list[int] = [0] * 32
    vy: list[int] = [0] * 32
    # Fixed-point cos/sin table for 32 angles (radius = 256)
    cos_t: list[int] = [
        256, 251, 237, 213, 181, 142, 98, 50,
        0, -50, -98, -142, -181, -213, -237, -251,
        -256, -251, -237, -213, -181, -142, -98, -50,
        0, 50, 98, 142, 181, 213, 237, 251,
    ]
    sin_t: list[int] = [
        0, 50, 98, 142, 181, 213, 237, 251,
        256, 251, 237, 213, 181, 142, 98, 50,
        0, -50, -98, -142, -181, -213, -237, -251,
        -256, -251, -237, -213, -181, -142, -98, -50,
    ]

    checksum: int = 0
    poly: int = 0
    while poly < 60:
        cx: int = 500 + (poly * 17) % 300
        cy: int = 500 + (poly * 23) % 300
        i: int = 0
        while i < n:
            rad: int = 120 + (((i * 7 + poly * 13) & 31) * 5)
            vx[i] = cx + ((rad * cos_t[i]) >> 8)
            vy[i] = cy + ((rad * sin_t[i]) >> 8)
            i = i + 1

        # Shoelace 2*area, perimeter, bounding box, and centroid
        area2: int = 0
        perim: int = 0
        minx: int = vx[0]
        maxx: int = vx[0]
        miny: int = vy[0]
        maxy: int = vy[0]
        sum_x: int = 0
        sum_y: int = 0

        i = 0
        while i < n:
            j: int = (i + 1) & 31
            x0: int = vx[i]
            y0: int = vy[i]
            x1: int = vx[j]
            y1: int = vy[j]
            cross: int = x0 * y1 - x1 * y0
            area2 = area2 + cross
            dx: int = x1 - x0
            dy: int = y1 - y0
            perim = perim + isqrt(dx * dx + dy * dy)
            if x0 < minx:
                minx = x0
            if x0 > maxx:
                maxx = x0
            if y0 < miny:
                miny = y0
            if y0 > maxy:
                maxy = y0
            sum_x = sum_x + x0
            sum_y = sum_y + y0
            i = i + 1

        if area2 < 0:
            area2 = -area2
        bbox: int = (maxx - minx) + (maxy - miny)
        cent: int = (sum_x // n) + (sum_y // n)
        checksum = (checksum * 29 + (area2 % 16777213) + perim * 7 + bbox + cent) % 16777213
        poly = poly + 1

    return checksum
