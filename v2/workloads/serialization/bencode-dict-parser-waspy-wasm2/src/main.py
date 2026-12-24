def write_uint_ascii(buf: list[int], pos: int, v: int) -> int:
    if v == 0:
        buf[pos] = 48
        return pos + 1
    start: int = pos
    x: int = v
    while x > 0:
        buf[pos] = 48 + (x % 10)
        pos = pos + 1
        x = x // 10
    lo: int = start
    hi: int = pos - 1
    while lo < hi:
        tmp: int = buf[lo]
        buf[lo] = buf[hi]
        buf[hi] = tmp
        lo = lo + 1
        hi = hi - 1
    return pos


def write_bencode_int(buf: list[int], pos: int, v: int) -> int:
    buf[pos] = 105  # 'i'
    pos = pos + 1
    if v < 0:
        buf[pos] = 45  # '-'
        pos = pos + 1
        pos = write_uint_ascii(buf, pos, -v)
    else:
        pos = write_uint_ascii(buf, pos, v)
    buf[pos] = 101  # 'e'
    return pos + 1


def parse_bencode(buf: list[int], pos: int, limit: int, out: list[int]) -> int:
    if pos >= limit:
        out[0] = 0
        return limit
    ch: int = buf[pos]
    if ch == 105:  # 'i'
        pos = pos + 1
        neg: int = 0
        if pos < limit and buf[pos] == 45:
            neg = 1
            pos = pos + 1
        val: int = 0
        while pos < limit and buf[pos] != 101:
            val = val * 10 + (buf[pos] - 48)
            pos = pos + 1
        if neg == 1:
            val = -val
        out[0] = val
        return pos + 1
    if ch == 108:  # 'l'
        pos = pos + 1
        acc: int = 0
        while pos < limit and buf[pos] != 101:
            pos = parse_bencode(buf, pos, limit, out)
            acc = (acc * 7 + out[0] + 512) & 0xFFFF
        out[0] = acc
        return pos + 1
    # Byte string: <len>:<bytes>
    slen: int = 0
    while pos < limit and buf[pos] != 58:
        slen = slen * 10 + (buf[pos] - 48)
        pos = pos + 1
    pos = pos + 1
    h: int = 0
    i: int = 0
    while i < slen and pos < limit:
        h = (h * 31 + buf[pos]) & 0xFFFF
        pos = pos + 1
        i = i + 1
    out[0] = h
    return pos


def benchmark() -> int:
    buf: list[int] = [0] * 256
    out: list[int] = [0] * 2
    seed: int = 61231
    checksum: int = 0

    frame: int = 0
    while frame < 80:
        pos: int = 0
        buf[pos] = 108  # 'l'
        pos = pos + 1
        g: int = 0
        while g < 4:
            buf[pos] = 108  # nested 'l'
            pos = pos + 1
            # 3-byte key string "k0a"
            buf[pos] = 51  # '3'
            buf[pos + 1] = 58  # ':'
            buf[pos + 2] = 107
            buf[pos + 3] = 48 + g
            buf[pos + 4] = 97 + (frame & 15)
            pos = pos + 5
            k: int = 0
            while k < 3:
                seed = (seed * 1597 + 13849) & 0x7FFF
                v: int = (seed & 1023) - 256
                pos = write_bencode_int(buf, pos, v)
                k = k + 1
            buf[pos] = 101  # 'e'
            pos = pos + 1
            g = g + 1
        buf[pos] = 101  # 'e'
        pos = pos + 1

        end_pos: int = parse_bencode(buf, 0, pos, out)
        checksum = (checksum * 31 + out[0] + (1 if end_pos == pos else 0)) % 16777213
        frame = frame + 1

    return checksum
