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


def ror32(x: int, r: int) -> int:
    return ushr32(x, r) | shl32(x, 32 - r)


def rol32(x: int, r: int) -> int:
    return shl32(x, r) | ushr32(x, 32 - r)


def benchmark() -> int:
    # Speck-64/128: 27 rounds, 32-bit words, 4-word key schedule
    rk: list[int] = [0] * 27
    l_arr: list[int] = [0] * 30
    payload: list[int] = [0] * 64
    checksum: int = 0
    stream_id: int = 0
    while stream_id < 60:
        rk[0] = (0x03020100 + stream_id * 17) & 0x7FFFFFFF
        l_arr[0] = (0x0B0A0908 + stream_id * 31) & 0x7FFFFFFF
        l_arr[1] = (0x13121110 + stream_id * 43) & 0x7FFFFFFF
        l_arr[2] = (0x1B1A1918 + stream_id * 59) & 0x7FFFFFFF
        i: int = 0
        while i < 26:
            li: int = add32(rk[i], ror32(l_arr[i], 8)) ^ i
            l_arr[i + 3] = li
            rk[i + 1] = rol32(rk[i], 3) ^ li
            i = i + 1
        i = 0
        while i < 64:
            payload[i] = (stream_id * 997 + i * 131) & 0x7FFFFFFF
            i = i + 1
        blk: int = 0
        while blk < 32:
            x: int = (0x13572468 ^ stream_id) & 0x7FFFFFFF
            y: int = blk
            r: int = 0
            while r < 27:
                x = add32(ror32(x, 8), y) ^ rk[r]
                y = rol32(y, 3) ^ x
                r = r + 1
            c0: int = (payload[blk * 2] ^ x) & 0x7FFFFFFF
            c1: int = (payload[blk * 2 + 1] ^ y) & 0x7FFFFFFF
            checksum = (checksum * 19 + (c0 % 16777213) + (c1 % 16777213)) % 16777213
            blk = blk + 1
        stream_id = stream_id + 1
    return checksum & 0x7FFFFFFF
