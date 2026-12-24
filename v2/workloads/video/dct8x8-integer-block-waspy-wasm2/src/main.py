def dct1d_8(src: list[int], soff: int, sstride: int, dst: list[int], doff: int, dstride: int) -> None:
    # Integer Loeffler-like 8-point DCT-II butterfly (scaled fixed-point)
    x0: int = src[soff]
    x1: int = src[soff + sstride]
    x2: int = src[soff + 2 * sstride]
    x3: int = src[soff + 3 * sstride]
    x4: int = src[soff + 4 * sstride]
    x5: int = src[soff + 5 * sstride]
    x6: int = src[soff + 6 * sstride]
    x7: int = src[soff + 7 * sstride]

    s07: int = x0 + x7
    d07: int = x0 - x7
    s16: int = x1 + x6
    d16: int = x1 - x6
    s25: int = x2 + x5
    d25: int = x2 - x5
    s34: int = x3 + x4
    d34: int = x3 - x4

    # Even part
    e0: int = s07 + s34
    e1: int = s16 + s25
    e2: int = s16 - s25
    e3: int = s07 - s34

    dst[doff] = (e0 + e1) * 181 >> 8
    dst[doff + 4 * dstride] = (e0 - e1) * 181 >> 8
    dst[doff + 2 * dstride] = (e3 * 236 + e2 * 98) >> 8
    dst[doff + 6 * dstride] = (e3 * 98 - e2 * 236) >> 8

    # Odd part
    dst[doff + dstride] = (d07 * 251 + d16 * 213 + d25 * 142 + d34 * 50) >> 8
    dst[doff + 3 * dstride] = (d07 * 213 - d16 * 50 - d25 * 251 - d34 * 142) >> 8
    dst[doff + 5 * dstride] = (d07 * 142 - d16 * 251 + d25 * 50 + d34 * 213) >> 8
    dst[doff + 7 * dstride] = (d07 * 50 - d16 * 142 + d25 * 213 - d34 * 251) >> 8


def benchmark() -> int:
    blk: list[int] = [0] * 64
    tmp: list[int] = [0] * 64
    out: list[int] = [0] * 64

    seed: int = 15287
    checksum: int = 0
    mb: int = 0
    while mb < 96:
        i: int = 0
        while i < 64:
            seed = (seed * 1381 + 19009) & 0x7FFF
            blk[i] = (seed & 255) - 128
            i = i + 1

        # Row DCTs
        r: int = 0
        while r < 8:
            dct1d_8(blk, r * 8, 1, tmp, r * 8, 1)
            r = r + 1
        # Column DCTs
        c: int = 0
        while c < 8:
            dct1d_8(tmp, c, 8, out, c, 8)
            c = c + 1

        # Quantize with frequency-dependent step and hash
        i = 0
        while i < 64:
            qstep: int = 8 + ((i >> 3) + (i & 7)) * 2
            q: int = out[i] // qstep
            aq: int = q if q >= 0 else -q
            checksum = (checksum * 31 + aq) % 16777213
            i = i + 1
        mb = mb + 1

    return checksum
