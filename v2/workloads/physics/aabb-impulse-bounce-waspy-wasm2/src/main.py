def benchmark() -> int:
    n: int = 16
    x: list[int] = [0] * n
    y: list[int] = [0] * n
    vx: list[int] = [0] * n
    vy: list[int] = [0] * n
    hw: list[int] = [0] * n
    hh: list[int] = [0] * n
    seed: int = 3210
    i: int = 0
    while i < n:
        seed = (seed * 25173 + 13849) & 0xFFFF
        x[i] = 100 + (i & 3) * 180 + (seed & 31)
        y[i] = 100 + (i >> 2) * 180 + ((seed >> 5) & 31)
        vx[i] = ((seed >> 8) & 63) - 32
        seed = (seed * 25173 + 13849) & 0xFFFF
        vy[i] = ((seed >> 8) & 63) - 32
        hw[i] = 28 + (i & 7) * 2
        hh[i] = 24 + ((i + 3) & 7) * 2
        i += 1
    arena: int = 800
    collisions: int = 0
    step: int = 0
    while step < 48:
        i = 0
        while i < n:
            x[i] = x[i] + vx[i]
            y[i] = y[i] + vy[i]
            if x[i] - hw[i] < 0:
                x[i] = hw[i]
                vx[i] = (-vx[i] * 7) // 8
            elif x[i] + hw[i] > arena:
                x[i] = arena - hw[i]
                vx[i] = (-vx[i] * 7) // 8
            if y[i] - hh[i] < 0:
                y[i] = hh[i]
                vy[i] = (-vy[i] * 7) // 8
            elif y[i] + hh[i] > arena:
                y[i] = arena - hh[i]
                vy[i] = (-vy[i] * 7) // 8
            i += 1
        # Pairwise AABB overlap + positional separation + elastic impulse
        i = 0
        while i < n:
            j: int = i + 1
            while j < n:
                dx: int = x[j] - x[i]
                adx: int = dx
                if adx < 0:
                    adx = -adx
                ox: int = hw[i] + hw[j] - adx
                if ox > 0:
                    dy: int = y[j] - y[i]
                    ady: int = dy
                    if ady < 0:
                        ady = -ady
                    oy: int = hh[i] + hh[j] - ady
                    if oy > 0:
                        collisions += 1
                        if ox < oy:
                            sep: int = (ox + 1) // 2
                            if dx < 0:
                                x[i] = x[i] + sep
                                x[j] = x[j] - sep
                            else:
                                x[i] = x[i] - sep
                                x[j] = x[j] + sep
                            tvx: int = vx[i]
                            vx[i] = vx[j]
                            vx[j] = tvx
                        else:
                            sep = (oy + 1) // 2
                            if dy < 0:
                                y[i] = y[i] + sep
                                y[j] = y[j] - sep
                            else:
                                y[i] = y[i] - sep
                                y[j] = y[j] + sep
                            tvy: int = vy[i]
                            vy[i] = vy[j]
                            vy[j] = tvy
                j += 1
            i += 1
        step += 1
    checksum: int = collisions * 131
    i = 0
    while i < n:
        checksum = (checksum * 19 + x[i] + y[i] + 2048) % 16777213
        i += 1
    return checksum
