def eval_poly(x: int, c0: int, c1: int, c2: int, c3: int) -> int:
    # x is fixed-point in [0, 1024] representing [0.0, 1.0]
    t1: int = (c3 * x) >> 10
    t2: int = ((t1 + c2) * x) >> 10
    t3: int = ((t2 + c1) * x) >> 10
    return t3 + c0


def benchmark() -> int:
    levels: int = 7
    romberg: list[int] = [0] * (levels * levels)
    seed: int = 31415
    checksum: int = 0

    trial: int = 0
    while trial < 64:
        seed = (seed * 1669 + 10139) & 0x7FFF
        c0: int = (seed & 511) + 100
        seed = (seed * 1669 + 10139) & 0x7FFF
        c1: int = (seed & 511) - 128
        seed = (seed * 1669 + 10139) & 0x7FFF
        c2: int = (seed & 511) - 128
        seed = (seed * 1669 + 10139) & 0x7FFF
        c3: int = (seed & 255) + 64

        f0: int = eval_poly(0, c0, c1, c2, c3)
        f1: int = eval_poly(1024, c0, c1, c2, c3)
        romberg[0] = (f0 + f1) >> 1

        k: int = 1
        while k < levels:
            n_pts: int = 1 << (k - 1)
            h: int = 1024 >> k
            acc: int = 0
            j: int = 0
            while j < n_pts:
                x: int = (2 * j + 1) * h
                acc = acc + eval_poly(x, c0, c1, c2, c3)
                j = j + 1
            prev: int = romberg[(k - 1) * levels]
            romberg[k * levels] = (prev >> 1) + ((acc * h) >> 10)

            pow4: int = 4
            m: int = 1
            while m <= k:
                r_curr: int = romberg[k * levels + (m - 1)]
                r_prev: int = romberg[(k - 1) * levels + (m - 1)]
                romberg[k * levels + m] = r_curr + (r_curr - r_prev) // (pow4 - 1)
                pow4 = pow4 << 2
                m = m + 1
            k = k + 1

        est: int = romberg[(levels - 1) * levels + (levels - 1)]
        if est < 0:
            est = -est
        checksum = (checksum * 37 + est) % 16777213
        trial = trial + 1

    return checksum
