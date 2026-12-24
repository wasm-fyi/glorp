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


def xtea_enc(block: list[int], key: list[int]) -> int:
    v0: int = block[0]
    v1: int = block[1]
    s: int = 0
    delta: int = -1640531527
    r: int = 0
    while r < 32:
        t0: int = add32(shl32(v1, 4) ^ ushr32(v1, 5), v1) ^ add32(s, key[s & 3])
        v0 = add32(v0, t0)
        s = add32(s, delta)
        t1: int = add32(shl32(v0, 4) ^ ushr32(v0, 5), v0) ^ add32(s, key[ushr32(s, 11) & 3])
        v1 = add32(v1, t1)
        r = r + 1
    block[0] = v0
    block[1] = v1
    return 0


def benchmark() -> int:
    key: list[int] = [0x12345678, 0x23456789, 0x3456789A, 0x456789AB]
    state: list[int] = [0, 0]
    checksum: int = 0
    msg: int = 0
    while msg < 80:
        state[0] = 0
        state[1] = 0
        key[0] = key[0] ^ (msg * 65537 + 131071)
        blk: int = 0
        while blk < 16:
            p0: int = (msg * 7919 + blk * 104729) & 0x7FFFFFFF
            p1: int = (blk * 31337 + msg * 12345) & 0x7FFFFFFF
            state[0] = state[0] ^ p0
            state[1] = state[1] ^ p1
            xtea_enc(state, key)
            blk = blk + 1
        t0: int = state[0] & 0x7FFFFFFF
        t1: int = state[1] & 0x7FFFFFFF
        checksum = (checksum * 29 + (t0 % 16777213) + (t1 % 16777213)) % 16777213
        msg = msg + 1
    return checksum & 0x7FFFFFFF
