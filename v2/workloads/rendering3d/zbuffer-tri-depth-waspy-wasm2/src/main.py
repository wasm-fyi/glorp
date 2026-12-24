def edge_fn(ax: int, ay: int, bx: int, by: int, px: int, py: int) -> int:
    return (px - ax) * (by - ay) - (py - ay) * (bx - ax)

ZBUF: list[int] = [65535] * 256
CBUF: list[int] = [0] * 256
TX0: list[int] = [0] * 16
TY0: list[int] = [0] * 16
TZ0: list[int] = [0] * 16
TX1: list[int] = [0] * 16
TY1: list[int] = [0] * 16
TZ1: list[int] = [0] * 16
TX2: list[int] = [0] * 16
TY2: list[int] = [0] * 16
TZ2: list[int] = [0] * 16

def benchmark() -> int:
    # Tile-based 48x48 Z-buffer rasterizer (3x3 tiles of 16x16 pixels)
    tw: int = 16
    th: int = 16
    zbuf: list[int] = ZBUF
    cbuf: list[int] = CBUF
    n_tris: int = 16
    tx0: list[int] = TX0
    ty0: list[int] = TY0
    tz0: list[int] = TZ0
    tx1: list[int] = TX1
    ty1: list[int] = TY1
    tz1: list[int] = TZ1
    tx2: list[int] = TX2
    ty2: list[int] = TY2
    tz2: list[int] = TZ2
    seed: int = 4848
    t: int = 0
    while t < n_tris:
        seed = (seed * 25173 + 13849) & 0xFFFF
        x0: int = seed % 44
        y0: int = (seed >> 6) % 44
        z0: int = 1000 + (t * 250) + (seed & 127)
        seed = (seed * 25173 + 13849) & 0xFFFF
        x1: int = (x0 + 8 + (seed & 15)) % 48
        y1: int = (y0 + 2 + ((seed >> 4) & 15)) % 48
        z1: int = 1000 + (t * 200) + ((seed >> 8) & 127)
        seed = (seed * 25173 + 13849) & 0xFFFF
        x2: int = (x0 + 2 + (seed & 15)) % 48
        y2: int = (y0 + 10 + ((seed >> 4) & 15)) % 48
        z2: int = 1000 + (t * 220) + ((seed >> 8) & 127)
        if edge_fn(x0, y0, x1, y1, x2, y2) < 0:
            tx0[t] = x0
            ty0[t] = y0
            tz0[t] = z0
            tx1[t] = x2
            ty1[t] = y2
            tz1[t] = z2
            tx2[t] = x1
            ty2[t] = y1
            tz2[t] = z1
        else:
            tx0[t] = x0
            ty0[t] = y0
            tz0[t] = z0
            tx1[t] = x1
            ty1[t] = y1
            tz1[t] = z1
            tx2[t] = x2
            ty2[t] = y2
            tz2[t] = z2
        t += 1
    digest: int = 0
    tile_y: int = 0
    while tile_y < 48:
        tile_x: int = 0
        while tile_x < 48:
            i: int = 0
            while i < tw * th:
                zbuf[i] = 65535
                cbuf[i] = 0
                i += 1
            t = 0
            while t < n_tris:
                x0 = tx0[t]
                y0 = ty0[t]
                z0 = tz0[t]
                x1 = tx1[t]
                y1 = ty1[t]
                z1 = tz1[t]
                x2 = tx2[t]
                y2 = ty2[t]
                z2 = tz2[t]
                area: int = edge_fn(x0, y0, x1, y1, x2, y2)
                if area > 0:
                    py: int = tile_y
                    while py < tile_y + th:
                        px: int = tile_x
                        while px < tile_x + tw:
                            w0: int = edge_fn(x1, y1, x2, y2, px, py)
                            w1: int = edge_fn(x2, y2, x0, y0, px, py)
                            w2: int = edge_fn(x0, y0, x1, y1, px, py)
                            if w0 >= 0 and w1 >= 0 and w2 >= 0:
                                z: int = (w0 * z0 + w1 * z1 + w2 * z2) // area
                                idx: int = (py - tile_y) * tw + (px - tile_x)
                                if z < zbuf[idx]:
                                    zbuf[idx] = z
                                    cbuf[idx] = t + 1
                            px += 1
                        py += 1
                t += 1
            i = 0
            while i < tw * th:
                if cbuf[i] != 0:
                    digest = (digest * 23 + zbuf[i] + cbuf[i] * 17) % 16777213
                i += 1
            tile_x += tw
        tile_y += th
    return digest
