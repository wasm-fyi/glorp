def benchmark() -> int:
    # 4 parallel Schroeder comb filters + 2 series all-pass diffusers
    c0: list[int] = [0] * 53
    c1: list[int] = [0] * 67
    c2: list[int] = [0] * 79
    c3: list[int] = [0] * 89
    ap0: list[int] = [0] * 29
    ap1: list[int] = [0] * 37
    p0: int = 0
    p1: int = 0
    p2: int = 0
    p3: int = 0
    pa0: int = 0
    pa1: int = 0
    checksum: int = 0
    n: int = 0
    while n < 2400:
        # Synthetic impulse train with varying excitation amplitude
        inp: int = 0
        if (n % 97) == 0:
            inp = 8192 - ((n * 19) & 4095)
        elif (n % 97) == 1:
            inp = -4096
        y0: int = c0[p0]
        c0[p0] = inp + ((y0 * 212) >> 8)
        p0 = p0 + 1
        if p0 == 53:
            p0 = 0
        y1: int = c1[p1]
        c1[p1] = inp + ((y1 * 206) >> 8)
        p1 = p1 + 1
        if p1 == 67:
            p1 = 0
        y2: int = c2[p2]
        c2[p2] = inp + ((y2 * 198) >> 8)
        p2 = p2 + 1
        if p2 == 79:
            p2 = 0
        y3: int = c3[p3]
        c3[p3] = inp + ((y3 * 190) >> 8)
        p3 = p3 + 1
        if p3 == 89:
            p3 = 0
        comb_sum: int = (y0 + y1 + y2 + y3) >> 2
        # Series all-pass diffuser 1 (g = 0.5)
        d0: int = ap0[pa0]
        v0: int = comb_sum + (d0 >> 1)
        ap0[pa0] = v0
        out0: int = d0 - (v0 >> 1)
        pa0 = pa0 + 1
        if pa0 == 29:
            pa0 = 0
        # Series all-pass diffuser 2 (g = 0.5)
        d1: int = ap1[pa1]
        v1: int = out0 + (d1 >> 1)
        ap1[pa1] = v1
        out1: int = d1 - (v1 >> 1)
        pa1 = pa1 + 1
        if pa1 == 37:
            pa1 = 0
        checksum = (checksum * 13 + (out1 + 65536)) % 16777213
        n = n + 1
    return checksum & 0x7FFFFFFF
