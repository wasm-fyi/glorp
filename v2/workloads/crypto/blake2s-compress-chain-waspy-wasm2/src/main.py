def add32(a: int, b: int) -> int:
    lo: int = (a & 0xFFFF) + (b & 0xFFFF)
    hi: int = (((a >> 16) & 0xFFFF) + ((b >> 16) & 0xFFFF) + (lo >> 16)) & 0xFFFF
    res: int = (lo & 0xFFFF) | ((hi & 0x7FFF) << 16)
    if (hi & 0x8000) != 0:
        res = res | -2147483648
    return res


def shl32(x: int, r: int) -> int:
    mask: int = (1 << (31 - r)) - 1
    res: int = (x & mask) << r
    if ((x >> (31 - r)) & 1) != 0:
        res = res | -2147483648
    return res


def ushr32(x: int, r: int) -> int:
    return (x >> r) & ((1 << (32 - r)) - 1)


def rotr32(x: int, r: int) -> int:
    return ushr32(x, r) | shl32(x, 32 - r)


def g_mix(v: list[int], a: int, b: int, c: int, d: int, x: int, y: int) -> int:
    va: int = add32(add32(v[a], v[b]), x)
    vd: int = rotr32(v[d] ^ va, 16)
    vc: int = add32(v[c], vd)
    vb: int = rotr32(v[b] ^ vc, 12)
    va = add32(add32(va, vb), y)
    vd = rotr32(vd ^ va, 8)
    vc = add32(vc, vd)
    vb = rotr32(vb ^ vc, 7)
    v[a] = va
    v[b] = vb
    v[c] = vc
    v[d] = vd
    return 0


def benchmark() -> int:
    iv: list[int] = [
        0x6A09E667, -1150833019, 0x3C6EF372, -1521486534,
        0x510E527F, -1694144372, 0x1F83D9AB, 0x5BE0CD19,
    ]
    h: list[int] = [0] * 8
    v: list[int] = [0] * 16
    m: list[int] = [0] * 16
    i: int = 0
    while i < 8:
        h[i] = iv[i]
        i = i + 1
    h[0] = h[0] ^ 0x01010020
    checksum: int = 0
    blk: int = 0
    while blk < 96:
        i = 0
        while i < 16:
            m[i] = ((blk + 1) * 7919 + i * 104729) & 0x7FFFFFFF
            i = i + 1
        i = 0
        while i < 8:
            v[i] = h[i]
            v[i + 8] = iv[i]
            i = i + 1
        v[12] = v[12] ^ ((blk + 1) * 64)
        if blk == 95:
            v[14] = v[14] ^ -1
        r: int = 0
        while r < 10:
            s: int = (r * 3) & 15
            g_mix(v, 0, 4, 8, 12, m[s], m[(s + 1) & 15])
            g_mix(v, 1, 5, 9, 13, m[(s + 2) & 15], m[(s + 3) & 15])
            g_mix(v, 2, 6, 10, 14, m[(s + 4) & 15], m[(s + 5) & 15])
            g_mix(v, 3, 7, 11, 15, m[(s + 6) & 15], m[(s + 7) & 15])
            g_mix(v, 0, 5, 10, 15, m[(s + 8) & 15], m[(s + 9) & 15])
            g_mix(v, 1, 6, 11, 12, m[(s + 10) & 15], m[(s + 11) & 15])
            g_mix(v, 2, 7, 8, 13, m[(s + 12) & 15], m[(s + 13) & 15])
            g_mix(v, 3, 4, 9, 14, m[(s + 14) & 15], m[(s + 15) & 15])
            r = r + 1
        i = 0
        while i < 8:
            h[i] = h[i] ^ v[i] ^ v[i + 8]
            i = i + 1
        checksum = (checksum * 23 + ((h[0] ^ h[4]) & 0x7FFFFFFF) % 16777213) % 16777213
        blk = blk + 1
    i = 0
    while i < 8:
        checksum = (checksum * 31 + (h[i] & 0x7FFFFFFF) % 16777213) % 16777213
        i = i + 1
    return checksum & 0x7FFFFFFF
