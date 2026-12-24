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
    n: int = 32
    px: list[int] = [0] * n
    py: list[int] = [0] * n
    vx: list[int] = [0] * n
    vy: list[int] = [0] * n
    mass: list[int] = [0] * n
    ax: list[int] = [0] * n
    ay: list[int] = [0] * n
    seed: int = 6789
    i: int = 0
    while i < n:
        seed = (seed * 25173 + 13849) & 0xFFFF
        px[i] = ((seed & 511) - 256) * 4
        seed = (seed * 25173 + 13849) & 0xFFFF
        py[i] = ((seed & 511) - 256) * 4
        vx[i] = ((i & 7) - 4) * 3
        vy[i] = (((i >> 3) & 3) - 2) * 3
        mass[i] = 16 + (i & 15) * 4
        i += 1
    soft: int = 4096
    step: int = 0
    while step < 16:
        i = 0
        while i < n:
            ax[i] = 0
            ay[i] = 0
            i += 1
        i = 0
        while i < n:
            j: int = i + 1
            while j < n:
                dx: int = (px[j] - px[i]) >> 2
                dy: int = (py[j] - py[i]) >> 2
                r2: int = dx * dx + dy * dy + soft
                r: int = isqrt(r2)
                denom: int = (r2 * r) >> 10
                if denom <= 0:
                    denom = 1
                fx: int = (dx * 4096) // denom
                fy: int = (dy * 4096) // denom
                ax[i] = ax[i] + (fx * mass[j]) // 64
                ay[i] = ay[i] + (fy * mass[j]) // 64
                ax[j] = ax[j] - (fx * mass[i]) // 64
                ay[j] = ay[j] - (fy * mass[i]) // 64
                j += 1
            i += 1
        i = 0
        while i < n:
            vx[i] = vx[i] + (ax[i] >> 3)
            vy[i] = vy[i] + (ay[i] >> 3)
            px[i] = px[i] + (vx[i] >> 2)
            py[i] = py[i] + (vy[i] >> 2)
            i += 1
        step += 1
    checksum: int = 0
    i = 0
    while i < n:
        checksum = (checksum * 19 + px[i] + py[i] + 32768) % 16777213
        i += 1
    return checksum
