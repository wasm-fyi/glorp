def benchmark() -> int:
    frames: int = 8
    sig_len: int = 128
    taps: int = 9
    kernels: int = 4
    sig: list[int] = [0] * sig_len
    fir: list[int] = [0] * (kernels * taps)
    seed: int = 6123
    k: int = 0
    while k < kernels:
        t: int = 0
        while t < taps:
            seed = (seed * 25173 + 13849) & 0xFFFF
            fir[k * taps + t] = (seed & 63) - 32
            t += 1
        k += 1
    out_len: int = sig_len - taps + 1
    digest: int = 0
    f: int = 0
    while f < frames:
        i: int = 0
        while i < sig_len:
            seed = (seed * 25173 + 13849) & 0xFFFF
            sig[i] = (seed & 255) - 128
            i += 1
        k = 0
        while k < kernels:
            base_k: int = k * taps
            n: int = 0
            while n < out_len:
                acc: int = 0
                t = 0
                while t < taps:
                    acc += sig[n + t] * fir[base_k + t]
                    t += 1
                scaled: int = acc >> 5
                if scaled < 0:
                    scaled = -scaled
                digest = (digest * 13 + scaled) % 16777213
                n += 1
            k += 1
        f += 1
    return digest
