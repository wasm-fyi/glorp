def clamp_i8(v: int) -> int:
    if v < -128:
        return -128
    if v > 127:
        return 127
    return v

A_MAT: list[int] = [0] * 256
B_MAT: list[int] = [0] * 256
CH_MUL: list[int] = [0] * 16
CH_SHIFT: list[int] = [0] * 16
CH_ZP: list[int] = [0] * 16


def benchmark() -> int:
    m: int = 16
    k_dim: int = 16
    n: int = 16
    a: list[int] = A_MAT
    b: list[int] = B_MAT
    ch_mul: list[int] = CH_MUL
    ch_shift: list[int] = CH_SHIFT
    ch_zp: list[int] = CH_ZP
    seed: int = 1984
    c: int = 0
    while c < n:
        ch_mul[c] = 17 + (c & 7) * 3
        ch_shift[c] = 10 + (c & 1)
        ch_zp[c] = (c & 15) - 8
        c += 1
    checksum: int = 0
    tile: int = 0
    while tile < 3:
        i: int = 0
        while i < m * k_dim:
            seed = (seed * 25173 + 13849) & 0xFFFF
            a[i] = (seed & 255) - 128
            i += 1
        i = 0
        while i < k_dim * n:
            seed = (seed * 25173 + 13849) & 0xFFFF
            b[i] = (seed & 255) - 128
            i += 1
        r: int = 0
        while r < m:
            c = 0
            while c < n:
                acc: int = 0
                k: int = 0
                while k < k_dim:
                    acc += a[r * k_dim + k] * b[k * n + c]
                    k += 1
                req: int = ((acc * ch_mul[c]) >> ch_shift[c]) + ch_zp[c]
                q: int = clamp_i8(req)
                checksum = (checksum * 31 + q + 128) % 16777213
                c += 1
            r += 1
        tile += 1
    return checksum
