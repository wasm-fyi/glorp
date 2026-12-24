def synth_pixel(x: int, y: int) -> int:
    v: int = 70 + ((x * 3 + y * 5) & 63) + (((x * 17 + y * 31) & 31) - 16)
    if v < 0:
        return 0
    if v > 255:
        return 255
    return v

HIST: list[int] = [0] * 256
LUT: list[int] = [0] * 256


def build_equalize_lut(hist: list[int], total: int) -> list[int]:
    lut: list[int] = LUT
    acc: int = 0
    cdf_min: int = 0
    i: int = 0
    while i < 256:
        acc += hist[i]
        lut[i] = acc
        if cdf_min == 0 and acc > 0:
            cdf_min = acc
        i += 1
    denom: int = total - cdf_min
    if denom <= 0:
        denom = 1
    i = 0
    while i < 256:
        num: int = (lut[i] - cdf_min) * 255
        if num < 0:
            num = 0
        lut[i] = num // denom
        i += 1
    return lut

def benchmark() -> int:
    w: int = 64
    h: int = 64
    n: int = w * h
    hist: list[int] = HIST
    z: int = 0
    while z < 256:
        hist[z] = 0
        z += 1
    y: int = 0
    while y < h:
        x: int = 0
        while x < w:
            v: int = synth_pixel(x, y)
            hist[v] = hist[v] + 1
            x += 1
        y += 1
    lut: list[int] = build_equalize_lut(hist, n)
    digest: int = 0
    y = 0
    while y < h:
        x = 0
        while x < w:
            eq: int = lut[synth_pixel(x, y)]
            digest = (digest * 31 + eq + ((x + y) & 7)) % 16777213
            x += 1
        y += 1
    return digest
