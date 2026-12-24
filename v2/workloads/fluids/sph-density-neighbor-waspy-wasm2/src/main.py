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
    # 36 2D SPH particles in fixed-point (scale = 256), smoothing radius h = 256
    n: int = 36
    px: list[int] = [0] * 36
    py: list[int] = [0] * 36
    vx: list[int] = [0] * 36
    vy: list[int] = [0] * 36
    rho: list[int] = [0] * 36
    fx: list[int] = [0] * 36
    fy: list[int] = [0] * 36

    # 6x6 compact particle cluster with slight perturbation
    i: int = 0
    while i < n:
        gx: int = i % 6
        gy: int = i // 6
        px[i] = 200 + gx * 160 + ((i * 17) & 31)
        py[i] = 200 + gy * 160 + ((i * 29) & 31)
        vx[i] = 0
        vy[i] = 0
        i = i + 1

    h: int = 256
    h2: int = h * h
    rest_rho: int = 800

    step: int = 0
    while step < 8:
        # Compute cubic-spline SPH densities
        i = 0
        while i < n:
            dens: int = 256
            j: int = 0
            while j < n:
                if i != j:
                    dx: int = px[i] - px[j]
                    dy: int = py[i] - py[j]
                    r2: int = dx * dx + dy * dy
                    if r2 < h2:
                        r: int = isqrt(r2)
                        q: int = h - r  # 0..256
                        # Cubic-like kernel weight: q^3 >> 16
                        w: int = ((q * q) >> 8) * q >> 8
                        dens = dens + w
                j = j + 1
            rho[i] = dens
            fx[i] = 0
            fy[i] = 0
            i = i + 1

        # Compute symmetric pressure forces
        i = 0
        while i < n:
            pi: int = rho[i] - rest_rho
            if pi < 0:
                pi = 0
            j = i + 1
            while j < n:
                dx2: int = px[i] - px[j]
                dy2: int = py[i] - py[j]
                r2b: int = dx2 * dx2 + dy2 * dy2
                if r2b > 0 and r2b < h2:
                    r2s: int = isqrt(r2b)
                    if r2s < 1:
                        r2s = 1
                    pj: int = rho[j] - rest_rho
                    if pj < 0:
                        pj = 0
                    q2: int = h - r2s
                    grad: int = (q2 * q2) >> 10
                    mag: int = ((pi + pj) * grad) >> 10
                    dfx: int = (mag * dx2) // r2s
                    dfy: int = (mag * dy2) // r2s
                    fx[i] = fx[i] + dfx
                    fy[i] = fy[i] + dfy
                    fx[j] = fx[j] - dfx
                    fy[j] = fy[j] - dfy
                j = j + 1
            i = i + 1

        # Symplectic Euler integration with box boundaries
        i = 0
        while i < n:
            vx[i] = (vx[i] + (fx[i] >> 3)) * 15 // 16
            vy[i] = (vy[i] + (fy[i] >> 3) + 4) * 15 // 16
            px[i] = px[i] + (vx[i] >> 2)
            py[i] = py[i] + (vy[i] >> 2)
            if px[i] < 64:
                px[i] = 64
                vx[i] = -vx[i] >> 1
            elif px[i] > 1400:
                px[i] = 1400
                vx[i] = -vx[i] >> 1
            if py[i] < 64:
                py[i] = 64
                vy[i] = -vy[i] >> 1
            elif py[i] > 1400:
                py[i] = 1400
                vy[i] = -vy[i] >> 1
            i = i + 1
        step = step + 1

    checksum: int = 0
    i = 0
    while i < n:
        checksum = (checksum * 31 + px[i] + py[i] + rho[i]) % 16777213
        i = i + 1
    return checksum
