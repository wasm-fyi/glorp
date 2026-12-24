def ushr32(x: int, r: int) -> int:
    if r == 1:
        return (x >> 1) & 0x7FFFFFFF
    return (x >> r) & ((1 << (32 - r)) - 1)


def shl32(x: int, r: int) -> int:
    if r == 31:
        if (x & 1) != 0:
            return -2147483648
        return 0
    mask: int = (1 << (31 - r)) - 1
    res: int = (x & mask) << r
    if ((x >> (31 - r)) & 1) != 0:
        res = res | -2147483648
    return res


def add64(lo: list[int], hi: list[int], dst: int, src: int) -> int:
    a0: int = lo[dst] & 0xFFFF
    a1: int = (lo[dst] >> 16) & 0xFFFF
    a2: int = hi[dst] & 0xFFFF
    a3: int = (hi[dst] >> 16) & 0xFFFF
    b0: int = lo[src] & 0xFFFF
    b1: int = (lo[src] >> 16) & 0xFFFF
    b2: int = hi[src] & 0xFFFF
    b3: int = (hi[src] >> 16) & 0xFFFF
    s0: int = a0 + b0
    s1: int = a1 + b1 + (s0 >> 16)
    s2: int = a2 + b2 + (s1 >> 16)
    s3: int = a3 + b3 + (s2 >> 16)
    lo[dst] = (s0 & 0xFFFF) | shl32(s1 & 0xFFFF, 16)
    hi[dst] = (s2 & 0xFFFF) | shl32(s3 & 0xFFFF, 16)
    return 0


def rotl64(lo: list[int], hi: list[int], idx: int, r: int) -> int:
    l: int = lo[idx]
    h: int = hi[idx]
    if r == 32:
        lo[idx] = h
        hi[idx] = l
    elif r < 32:
        nr: int = 32 - r
        lo[idx] = shl32(l, r) | ushr32(h, nr)
        hi[idx] = shl32(h, r) | ushr32(l, nr)
    else:
        rr: int = r - 32
        nr2: int = 32 - rr
        lo[idx] = shl32(h, rr) | ushr32(l, nr2)
        hi[idx] = shl32(l, rr) | ushr32(h, nr2)
    return 0


def sipround(lo: list[int], hi: list[int]) -> int:
    add64(lo, hi, 0, 1)
    rotl64(lo, hi, 1, 13)
    lo[1] = lo[1] ^ lo[0]
    hi[1] = hi[1] ^ hi[0]
    rotl64(lo, hi, 0, 32)
    add64(lo, hi, 2, 3)
    rotl64(lo, hi, 3, 16)
    lo[3] = lo[3] ^ lo[2]
    hi[3] = hi[3] ^ hi[2]
    add64(lo, hi, 0, 3)
    rotl64(lo, hi, 3, 21)
    lo[3] = lo[3] ^ lo[0]
    hi[3] = hi[3] ^ hi[0]
    add64(lo, hi, 2, 1)
    rotl64(lo, hi, 1, 17)
    lo[1] = lo[1] ^ lo[2]
    hi[1] = hi[1] ^ hi[2]
    rotl64(lo, hi, 2, 32)
    return 0


def benchmark() -> int:
    lo: list[int] = [0] * 4
    hi: list[int] = [0] * 4
    checksum: int = 0
    msg: int = 0
    while msg < 120:
        k0_lo: int = (0x07060504 + msg * 13) & 0x7FFFFFFF
        k0_hi: int = (0x03020100 + msg * 29) & 0x7FFFFFFF
        k1_lo: int = (0x0F0E0D0C + msg * 47) & 0x7FFFFFFF
        k1_hi: int = (0x0B0A0908 + msg * 53) & 0x7FFFFFFF
        lo[0] = 0x70736575 ^ k0_lo
        hi[0] = 0x736F6D65 ^ k0_hi
        lo[1] = 0x6E646F6D ^ k1_lo
        hi[1] = 0x646F7261 ^ k1_hi
        lo[2] = 0x6E657261 ^ k0_lo
        hi[2] = 0x6C796765 ^ k0_hi
        lo[3] = 0x79746573 ^ k1_lo
        hi[3] = 0x74656462 ^ k1_hi
        blk: int = 0
        while blk < 12:
            mlo: int = (msg * 7919 + blk * 104729 + 12345) & 0x7FFFFFFF
            mhi: int = (blk * 65537 + msg * 31337 + 54321) & 0x7FFFFFFF
            lo[3] = lo[3] ^ mlo
            hi[3] = hi[3] ^ mhi
            sipround(lo, hi)
            sipround(lo, hi)
            lo[0] = lo[0] ^ mlo
            hi[0] = hi[0] ^ mhi
            blk = blk + 1
        lo[2] = lo[2] ^ 0xFF
        sipround(lo, hi)
        sipround(lo, hi)
        sipround(lo, hi)
        sipround(lo, hi)
        dlo: int = (lo[0] ^ lo[1] ^ lo[2] ^ lo[3]) & 0x7FFFFFFF
        dhi: int = (hi[0] ^ hi[1] ^ hi[2] ^ hi[3]) & 0x7FFFFFFF
        checksum = (checksum * 31 + (dlo % 16777213) + (dhi % 16777213)) % 16777213
        msg = msg + 1
    return checksum & 0x7FFFFFFF
