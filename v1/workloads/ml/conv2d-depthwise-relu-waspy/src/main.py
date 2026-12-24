def relu6_fixed(v: int) -> int:
    if v < 0:
        return 0
    if v > 96:
        return 96
    return v

FMAP: list[int] = [0] * 256
WEIGHTS: list[int] = [0] * 9
CONV_OUT: list[int] = [0] * 196


def benchmark() -> int:
    ch: int = 6
    h: int = 16
    w: int = 16
    oh: int = h - 2
    ow: int = w - 2
    fmap: list[int] = FMAP
    weights: list[int] = WEIGHTS
    conv_out: list[int] = CONV_OUT
    seed: int = 7411
    checksum: int = 0
    c: int = 0
    while c < ch:
        i: int = 0
        while i < h * w:
            seed = (seed * 25173 + 13849) & 0xFFFF
            fmap[i] = (seed & 127) - 40
            i += 1
        i = 0
        while i < 9:
            seed = (seed * 25173 + 13849) & 0xFFFF
            weights[i] = (seed & 31) - 14
            i += 1
        y: int = 0
        while y < oh:
            x: int = 0
            while x < ow:
                acc: int = 0
                ky: int = 0
                while ky < 3:
                    kx: int = 0
                    while kx < 3:
                        acc += fmap[(y + ky) * w + (x + kx)] * weights[ky * 3 + kx]
                        kx += 1
                    ky += 1
                conv_out[y * ow + x] = relu6_fixed(acc >> 4)
                x += 1
            y += 1
        py: int = 0
        while py + 1 < oh:
            px: int = 0
            while px + 1 < ow:
                m0: int = conv_out[py * ow + px]
                m1: int = conv_out[py * ow + px + 1]
                m2: int = conv_out[(py + 1) * ow + px]
                m3: int = conv_out[(py + 1) * ow + px + 1]
                best: int = m0
                if m1 > best:
                    best = m1
                if m2 > best:
                    best = m2
                if m3 > best:
                    best = m3
                checksum = (checksum * 23 + best + c) % 16777213
                px += 2
            py += 2
        c += 1
    return checksum
