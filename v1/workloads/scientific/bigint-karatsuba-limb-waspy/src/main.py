def schoolbook_mul(a: list[int], ao: int, b: list[int], bo: int, n: int, out: list[int], oo: int) -> None:
    i: int = 0
    while i < 2 * n:
        out[oo + i] = 0
        i = i + 1
    i = 0
    while i < n:
        ai: int = a[ao + i]
        carry: int = 0
        j: int = 0
        while j < n:
            cur: int = out[oo + i + j] + ai * b[bo + j] + carry
            out[oo + i + j] = cur & 32767
            carry = cur >> 15
            j = j + 1
        out[oo + i + n] = out[oo + i + n] + carry
        i = i + 1


def add_shifted(dst: list[int], src: list[int], src_len: int, shift: int) -> None:
    carry: int = 0
    i: int = 0
    while i < src_len:
        s: int = dst[shift + i] + src[i] + carry
        dst[shift + i] = s & 32767
        carry = s >> 15
        i = i + 1
    k: int = shift + src_len
    while carry > 0 and k < 32:
        s2: int = dst[k] + carry
        dst[k] = s2 & 32767
        carry = s2 >> 15
        k = k + 1


def benchmark() -> int:
    n: int = 16
    half: int = 8
    a: list[int] = [0] * n
    b: list[int] = [0] * n
    z0: list[int] = [0] * n
    z2: list[int] = [0] * n
    s_a: list[int] = [0] * (half + 1)
    s_b: list[int] = [0] * (half + 1)
    z1: list[int] = [0] * (n + 2)
    prod: list[int] = [0] * 32
    acc: list[int] = [0] * 32

    seed: int = 9187
    it: int = 0
    while it < 64:
        i: int = 0
        while i < n:
            seed = (seed * 1301 + 7919) & 0x7FFF
            a[i] = seed
            seed = (seed * 1301 + 7919) & 0x7FFF
            b[i] = seed
            i = i + 1

        schoolbook_mul(a, 0, b, 0, half, z0, 0)
        schoolbook_mul(a, half, b, half, half, z2, 0)

        ca: int = 0
        cb: int = 0
        i = 0
        while i < half:
            ta: int = a[i] + a[half + i] + ca
            s_a[i] = ta & 32767
            ca = ta >> 15
            tb: int = b[i] + b[half + i] + cb
            s_b[i] = tb & 32767
            cb = tb >> 15
            i = i + 1
        s_a[half] = ca
        s_b[half] = cb

        schoolbook_mul(s_a, 0, s_b, 0, half + 1, z1, 0)
        # z1 = z1 - z0 - z2
        borrow: int = 0
        i = 0
        while i < n:
            d: int = z1[i] - z0[i] - z2[i] - borrow
            if d < 0:
                borrow = (-d + 32767) >> 15
                d = d + (borrow << 15)
            else:
                borrow = 0
            z1[i] = d & 32767
            i = i + 1
        while borrow > 0 and i < n + 2:
            d2: int = z1[i] - borrow
            if d2 < 0:
                z1[i] = d2 + 32768
                borrow = 1
            else:
                z1[i] = d2
                borrow = 0
            i = i + 1

        i = 0
        while i < 32:
            prod[i] = 0
            i = i + 1
        add_shifted(prod, z0, n, 0)
        add_shifted(prod, z1, n + 2, half)
        add_shifted(prod, z2, n, n)
        add_shifted(acc, prod, 32, 0)
        it = it + 1

    checksum: int = 0
    i = 0
    while i < 32:
        checksum = (checksum * 131 + acc[i]) % 16777213
        i = i + 1
    return checksum
