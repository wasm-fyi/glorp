def hpack_encode(buf: list[int], pos: int, val: int, prefix_bits: int, high_bits: int) -> int:
    max_pref: int = (1 << prefix_bits) - 1
    if val < max_pref:
        buf[pos] = high_bits | val
        return pos + 1
    buf[pos] = high_bits | max_pref
    pos += 1
    rem: int = val - max_pref
    while rem >= 128:
        buf[pos] = (rem & 0x7F) | 0x80
        rem = rem >> 7
        pos += 1
    buf[pos] = rem
    return pos + 1

def hpack_decode_val(buf: list[int], pos: int, prefix_bits: int) -> int:
    max_pref: int = (1 << prefix_bits) - 1
    val: int = buf[pos] & max_pref
    if val < max_pref:
        return val
    m: int = 0
    idx: int = pos + 1
    while True:
        b: int = buf[idx]
        val += (b & 0x7F) << m
        m += 7
        idx += 1
        if (b & 0x80) == 0:
            break
    return val

def hpack_decode_len(buf: list[int], pos: int, prefix_bits: int) -> int:
    max_pref: int = (1 << prefix_bits) - 1
    val: int = buf[pos] & max_pref
    if val < max_pref:
        return 1
    n: int = 1
    while True:
        b: int = buf[pos + n]
        n += 1
        if (b & 0x80) == 0:
            break
    return n

def benchmark() -> int:
    static_w: list[int] = [0] * 62
    i: int = 1
    while i <= 61:
        static_w[i] = (i * 37 + 19) & 255
        i += 1
    buf: list[int] = [0] * 256
    prefs: list[int] = [4, 5, 6, 7]
    seed: int = 7541
    checksum: int = 0
    rep: int = 0
    while rep < 12:
        pos: int = 0
        count: int = 0
        while count < 60:
            seed = (seed * 25173 + 13849) & 0xFFFF
            pb: int = prefs[count & 3]
            val: int = seed & 4095
            if (count & 3) == 0:
                val = 1 + (seed % 61)
            pos = hpack_encode(buf, pos, val, pb, 0x80)
            count += 1
        cur: int = 0
        count = 0
        while cur < pos:
            pb = prefs[count & 3]
            dec: int = hpack_decode_val(buf, cur, pb)
            step: int = hpack_decode_len(buf, cur, pb)
            w: int = 0
            if dec >= 1 and dec <= 61:
                w = static_w[dec]
            checksum = (checksum * 29 + dec + w + step) % 16777213
            cur += step
            count += 1
        rep += 1
    return checksum
