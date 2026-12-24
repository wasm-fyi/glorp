def encode_uleb(buf: list[int], pos: int, v: int) -> int:
    x: int = v
    while x >= 128:
        buf[pos] = (x & 127) | 128
        pos = pos + 1
        x = x >> 7
    buf[pos] = x & 127
    return pos + 1


def encode_sleb(buf: list[int], pos: int, v: int) -> int:
    x: int = v
    more: int = 1
    while more == 1:
        byte: int = x & 127
        x = x >> 7
        sign_bit: int = byte & 64
        if (x == 0 and sign_bit == 0) or (x == -1 and sign_bit != 0):
            more = 0
        else:
            byte = byte | 128
        buf[pos] = byte
        pos = pos + 1
    return pos


def decode_uleb(buf: list[int], pos: int, limit: int, out: list[int]) -> int:
    res: int = 0
    shift: int = 0
    while pos < limit and shift < 28:
        b: int = buf[pos]
        pos = pos + 1
        res = res | ((b & 127) << shift)
        if (b & 128) == 0:
            out[0] = res
            out[1] = 0
            return pos
        shift = shift + 7
    out[0] = 0
    out[1] = 1  # overflow guard triggered
    return pos


def decode_sleb(buf: list[int], pos: int, limit: int, out: list[int]) -> int:
    res: int = 0
    shift: int = 0
    b: int = 0
    while pos < limit and shift < 28:
        b = buf[pos]
        pos = pos + 1
        res = res | ((b & 127) << shift)
        shift = shift + 7
        if (b & 128) == 0:
            if (b & 64) != 0 and shift < 31:
                res = res | (-(1 << shift))
            out[0] = res
            out[1] = 0
            return pos
    out[0] = 0
    out[1] = 1
    return pos


def benchmark() -> int:
    buf: list[int] = [0] * 256
    out: list[int] = [0] * 2
    seed: int = 44123
    checksum: int = 0

    block: int = 0
    while block < 128:
        pos: int = 0
        n_pairs: int = 24
        i: int = 0
        while i < n_pairs:
            seed = (seed * 1613 + 17851) & 0x7FFF
            uval: int = (seed << 5) | (i & 31)
            seed = (seed * 1613 + 17851) & 0x7FFF
            sval: int = (seed - 16384) * 7
            pos = encode_uleb(buf, pos, uval)
            pos = encode_sleb(buf, pos, sval)
            i = i + 1

        rpos: int = 0
        i = 0
        while i < n_pairs:
            rpos = decode_uleb(buf, rpos, pos, out)
            u_dec: int = out[0]
            rpos = decode_sleb(buf, rpos, pos, out)
            s_dec: int = out[0]
            if s_dec < 0:
                s_dec = -s_dec
            checksum = (checksum * 29 + (u_dec & 0xFFFF) + (s_dec & 0xFFFF)) % 16777213
            i = i + 1
        block = block + 1

    return checksum
