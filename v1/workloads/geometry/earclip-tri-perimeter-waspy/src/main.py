def cross2(ax: int, ay: int, bx: int, by: int, cx: int, cy: int) -> int:
    return (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)


def point_in_tri(
    ax: int, ay: int, bx: int, by: int, cx: int, cy: int, px: int, py: int
) -> int:
    c1: int = cross2(ax, ay, bx, by, px, py)
    c2: int = cross2(bx, by, cx, cy, px, py)
    c3: int = cross2(cx, cy, ax, ay, px, py)
    if c1 >= 0 and c2 >= 0 and c3 >= 0:
        return 1
    return 0


def benchmark() -> int:
    # 24-vertex CCW star-shaped polygons triangulated via ear clipping
    n: int = 24
    px: list[int] = [0] * 24
    py: list[int] = [0] * 24
    nxt: list[int] = [0] * 24
    prv: list[int] = [0] * 24
    cos_t: list[int] = [
        256, 247, 222, 181, 128, 66, 0, -66, -128, -181, -222, -247,
        -256, -247, -222, -181, -128, -66, 0, 66, 128, 181, 222, 247,
    ]
    sin_t: list[int] = [
        0, 66, 128, 181, 222, 247, 256, 247, 222, 181, 128, 66,
        0, -66, -128, -181, -222, -247, -256, -247, -222, -181, -128, -66,
    ]

    checksum: int = 0
    tris_total: int = 0
    poly: int = 0
    while poly < 24:
        i: int = 0
        while i < n:
            rad: int = 240 if (i & 1) == 0 else (120 + ((i * 7 + poly * 11) & 63))
            px[i] = 400 + ((rad * cos_t[i]) >> 8)
            py[i] = 400 + ((rad * sin_t[i]) >> 8)
            nxt[i] = (i + 1) % n
            prv[i] = (i + n - 1) % n
            i = i + 1

        rem: int = n
        cur: int = 0
        guard: int = 0
        poly_area2: int = 0
        while rem > 3 and guard < 400:
            guard = guard + 1
            p: int = prv[cur]
            q: int = nxt[cur]
            area2: int = cross2(px[p], py[p], px[cur], py[cur], px[q], py[q])
            is_ear: int = 0
            if area2 > 0:
                is_ear = 1
                scan: int = nxt[q]
                while scan != p:
                    if point_in_tri(
                        px[p], py[p], px[cur], py[cur], px[q], py[q], px[scan], py[scan]
                    ) == 1:
                        is_ear = 0
                        break
                    scan = nxt[scan]
            if is_ear == 1:
                poly_area2 = poly_area2 + area2
                tris_total = tris_total + 1
                nxt[p] = q
                prv[q] = p
                rem = rem - 1
                cur = q
            else:
                cur = q

        # Final remaining triangle
        p2: int = prv[cur]
        q2: int = nxt[cur]
        last_a: int = cross2(px[p2], py[p2], px[cur], py[cur], px[q2], py[q2])
        if last_a < 0:
            last_a = -last_a
        poly_area2 = poly_area2 + last_a
        tris_total = tris_total + 1
        checksum = (checksum * 31 + (poly_area2 % 16777213)) % 16777213
        poly = poly + 1

    return (checksum + tris_total * 19) % 16777213
