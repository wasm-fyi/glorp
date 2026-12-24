def orient(ax: int, ay: int, bx: int, by: int, cx: int, cy: int) -> int:
    v: int = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
    if v > 0:
        return 1
    if v < 0:
        return -1
    return 0


def on_seg(ax: int, ay: int, bx: int, by: int, px: int, py: int) -> int:
    minx: int = ax if ax < bx else bx
    maxx: int = ax if ax > bx else bx
    miny: int = ay if ay < by else by
    maxy: int = ay if ay > by else by
    if px >= minx and px <= maxx and py >= miny and py <= maxy:
        return 1
    return 0


def segs_intersect(
    ax: int, ay: int, bx: int, by: int, cx: int, cy: int, dx: int, dy: int
) -> int:
    # Fast bounding-box rejection
    amaxx: int = ax if ax > bx else bx
    cminx: int = cx if cx < dx else dx
    if amaxx < cminx:
        return 0
    cmaxx: int = cx if cx > dx else dx
    aminx: int = ax if ax < bx else bx
    if cmaxx < aminx:
        return 0
    amaxy: int = ay if ay > by else by
    cminy: int = cy if cy < dy else dy
    if amaxy < cminy:
        return 0
    cmaxy: int = cy if cy > dy else dy
    aminy: int = ay if ay < by else by
    if cmaxy < aminy:
        return 0

    o1: int = orient(ax, ay, bx, by, cx, cy)
    o2: int = orient(ax, ay, bx, by, dx, dy)
    o3: int = orient(cx, cy, dx, dy, ax, ay)
    o4: int = orient(cx, cy, dx, dy, bx, by)

    if o1 != o2 and o3 != o4:
        return 1
    if o1 == 0 and on_seg(ax, ay, bx, by, cx, cy) == 1:
        return 1
    if o2 == 0 and on_seg(ax, ay, bx, by, dx, dy) == 1:
        return 1
    if o3 == 0 and on_seg(cx, cy, dx, dy, ax, ay) == 1:
        return 1
    if o4 == 0 and on_seg(cx, cy, dx, dy, bx, by) == 1:
        return 1
    return 0


def benchmark() -> int:
    n: int = 80
    x1: list[int] = [0] * 80
    y1: list[int] = [0] * 80
    x2: list[int] = [0] * 80
    y2: list[int] = [0] * 80

    rng: int = 515051
    i: int = 0
    while i < n:
        rng = (rng * 1597 + 51749) & 1048575
        ax: int = (rng >> 4) % 500
        ay: int = (rng >> 10) % 500
        rng = (rng * 1597 + 51749) & 1048575
        dx: int = ((rng >> 4) % 240) - 120
        dy: int = ((rng >> 10) % 240) - 120
        x1[i] = ax
        y1[i] = ay
        x2[i] = ax + dx
        y2[i] = ay + dy
        i = i + 1

    hits: int = 0
    checksum: int = 0
    i = 0
    while i < n:
        j: int = i + 1
        while j < n:
            if segs_intersect(x1[i], y1[i], x2[i], y2[i], x1[j], y1[j], x2[j], y2[j]) == 1:
                hits = hits + 1
                checksum = (checksum + (i * 13 + j * 7)) % 16777213
            j = j + 1
        i = i + 1

    return (checksum + hits * 1009) % 16777213
