def benchmark() -> int:
    # 1D Lax-Friedrichs shallow water equations (fixed-point scale = 1024)
    n: int = 64
    h: list[int] = [0] * 64
    hu: list[int] = [0] * 64
    hn: list[int] = [0] * 64
    hun: list[int] = [0] * 64

    # Initial dam-break / Gaussian wave perturbation
    i: int = 0
    while i < n:
        d: int = i - 24
        if d < 0:
            d = -d
        bump: int = 0
        if d < 10:
            bump = (10 - d) * 40
        h[i] = 1024 + bump
        hu[i] = 0
        i = i + 1

    # dt/dx = 1/4 -> factor = 1/8 for centered flux difference; g = 1024 (1.0)
    step: int = 0
    while step < 50:
        i = 1
        while i < n - 1:
            hl: int = h[i - 1]
            hr: int = h[i + 1]
            hul: int = hu[i - 1]
            hur: int = hu[i + 1]

            # Mass flux F1 = hu
            h_avg: int = (hl + hr) >> 1
            dh: int = (hur - hul) >> 3
            nh: int = h_avg - dh
            if nh < 64:
                nh = 64
            hn[i] = nh

            # Momentum flux F2 = hu^2 / h + 0.5 * g * h^2
            fl: int = ((hul * hul) // hl) + ((hl * hl) >> 11)
            fr: int = ((hur * hur) // hr) + ((hr * hr) >> 11)
            hu_avg: int = (hul + hur) >> 1
            dhu: int = (fr - fl) >> 3
            hun[i] = hu_avg - dhu
            i = i + 1

        # Reflective wall boundaries
        hn[0] = hn[1]
        hun[0] = -hun[1]
        hn[n - 1] = hn[n - 2]
        hun[n - 1] = -hun[n - 2]

        i = 0
        while i < n:
            h[i] = hn[i]
            hu[i] = hun[i]
            i = i + 1
        step = step + 1

    checksum: int = 0
    i = 0
    while i < n:
        v: int = hu[i]
        if v < 0:
            v = -v
        checksum = (checksum * 31 + h[i] + v) % 16777213
        i = i + 1
    return checksum
