def sin_q10(k: int) -> int:
    # k in 0..255 represents angle 2*pi*k/256, scaled by 1024
    a: int = k & 255
    sign: int = 1
    if a >= 128:
        a = a - 128
        sign = -1
    if a > 64:
        a = 128 - a
    val: int = (a * (128 - a)) >> 2
    return sign * val


def cos_q10(k: int) -> int:
    return sin_q10(k + 64)


def bit_reverse_8(x: int) -> int:
    r: int = 0
    b: int = 0
    while b < 8:
        r = (r << 1) | ((x >> b) & 1)
        b = b + 1
    return r


RE: list[int] = [0] * 256
IM: list[int] = [0] * 256


def benchmark() -> int:
    n: int = 256
    re: list[int] = RE
    im: list[int] = IM

    seed: int = 27183
    checksum: int = 0
    frame: int = 0
    while frame < 8:
        i: int = 0
        while i < n:
            seed = (seed * 1103 + 12345) & 0x7FFF
            re[i] = ((seed & 511) - 256) + (sin_q10(i * 3 + frame * 7) >> 3)
            im[i] = 0
            i = i + 1

        # Bit-reversal permutation
        i = 0
        while i < n:
            j: int = bit_reverse_8(i)
            if i < j:
                tr: int = re[i]
                re[i] = re[j]
                re[j] = tr
                ti: int = im[i]
                im[i] = im[j]
                im[j] = ti
            i = i + 1

        # Radix-2 Cooley-Tukey butterflies
        size: int = 2
        while size <= n:
            half: int = size >> 1
            step: int = n // size
            start: int = 0
            while start < n:
                k: int = 0
                while k < half:
                    ang: int = (k * step) & 255
                    wr: int = cos_q10(ang)
                    wi: int = -sin_q10(ang)
                    u_idx: int = start + k
                    v_idx: int = u_idx + half
                    vr: int = re[v_idx]
                    vi: int = im[v_idx]
                    tr2: int = (wr * vr - wi * vi) >> 10
                    ti2: int = (wr * vi + wi * vr) >> 10
                    ur: int = re[u_idx]
                    ui: int = im[u_idx]
                    re[u_idx] = (ur + tr2) >> 1
                    im[u_idx] = (ui + ti2) >> 1
                    re[v_idx] = (ur - tr2) >> 1
                    im[v_idx] = (ui - ti2) >> 1
                    k = k + 1
                start = start + size
            size = size << 1

        i = 0
        while i < n:
            ar: int = re[i] if re[i] >= 0 else -re[i]
            ai: int = im[i] if im[i] >= 0 else -im[i]
            checksum = (checksum * 31 + ar + ai) % 16777213
            i = i + 1
        frame = frame + 1

    return checksum
