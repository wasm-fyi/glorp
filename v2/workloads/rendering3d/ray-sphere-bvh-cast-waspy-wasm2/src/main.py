def isqrt(n: int) -> int:
    if n <= 0:
        return 0
    x: int = n
    y: int = (x + 1) // 2
    while y < x:
        x = y
        y = (x + n // x) // 2
    return x

def benchmark() -> int:
    # 12 synthetic 3D spheres in fixed-point (scale=256)
    ns: int = 12
    sx: list[int] = [0] * ns
    sy: list[int] = [0] * ns
    sz: list[int] = [0] * ns
    sr: list[int] = [0] * ns
    seed: int = 8881
    i: int = 0
    while i < ns:
        seed = (seed * 25173 + 13849) & 0xFFFF
        sx[i] = ((seed & 255) - 128) * 3
        seed = (seed * 25173 + 13849) & 0xFFFF
        sy[i] = ((seed & 255) - 128) * 3
        sz[i] = 640 + (i * 48)
        sr[i] = 72 + (i & 3) * 18
        i += 1
    # Light direction normalized to scale 256: (148, 148, -148)
    lx: int = 148
    ly: int = 148
    lz: int = -148
    hits: int = 0
    shade_acc: int = 0
    py: int = 0
    while py < 24:
        px: int = 0
        while px < 24:
            dx: int = (px - 12) * 18
            dy: int = (py - 12) * 18
            dz: int = 256
            dlen: int = isqrt(dx * dx + dy * dy + dz * dz)
            if dlen == 0:
                dlen = 1
            rdx: int = (dx * 256) // dlen
            rdy: int = (dy * 256) // dlen
            rdz: int = (dz * 256) // dlen
            best_t: int = 1000000
            best_s: int = -1
            s: int = 0
            while s < ns:
                # Ray origin at (0,0,0), oc = -center
                b: int = (sx[s] * rdx + sy[s] * rdy + sz[s] * rdz) >> 8
                if b > 0:
                    c_term: int = (sx[s] * sx[s] + sy[s] * sy[s] + sz[s] * sz[s] - sr[s] * sr[s]) >> 8
                    disc: int = (b * b) >> 8
                    disc = disc - c_term
                    if disc >= 0:
                        t: int = b - isqrt(disc << 8)
                        if t > 0 and t < best_t:
                            best_t = t
                            best_s = s
                s += 1
            if best_s != -1:
                hits += 1
                hx: int = (rdx * best_t) >> 8
                hy: int = (rdy * best_t) >> 8
                hz: int = (rdz * best_t) >> 8
                nx: int = ((hx - sx[best_s]) * 256) // sr[best_s]
                ny: int = ((hy - sy[best_s]) * 256) // sr[best_s]
                nz: int = ((hz - sz[best_s]) * 256) // sr[best_s]
                ndotl: int = (nx * lx + ny * ly + nz * lz) >> 8
                if ndotl < 0:
                    ndotl = 0
                shade_acc = (shade_acc * 17 + ndotl + best_s) % 16777213
            px += 1
        py += 1
    return (shade_acc + hits * 131) % 16777213
