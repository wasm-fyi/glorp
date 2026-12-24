def cbor_write_head(buf: list[int], pos: int, major: int, val: int) -> int:
    m: int = (major & 7) << 5
    if val < 24:
        buf[pos] = m | val
        return pos + 1
    if val < 256:
        buf[pos] = m | 24
        buf[pos + 1] = val & 255
        return pos + 2
    buf[pos] = m | 25
    buf[pos + 1] = (val >> 8) & 255
    buf[pos + 2] = val & 255
    return pos + 3


def cbor_read_val(buf: list[int], pos: int, out_pair: list[int]) -> int:
    b0: int = buf[pos]
    ai: int = b0 & 31
    out_pair[0] = (b0 >> 5) & 7
    if ai < 24:
        out_pair[1] = ai
        return pos + 1
    if ai == 24:
        out_pair[1] = buf[pos + 1]
        return pos + 2
    out_pair[1] = (buf[pos + 1] << 8) | buf[pos + 2]
    return pos + 3


def benchmark() -> int:
    buf: list[int] = [0] * 256
    pair: list[int] = [0] * 2
    seed: int = 55109
    checksum: int = 0

    frame: int = 0
    while frame < 80:
        pos: int = 0
        # Map with 6 key->array entries
        pos = cbor_write_head(buf, pos, 5, 6)
        k: int = 0
        while k < 6:
            pos = cbor_write_head(buf, pos, 0, k * 13 + frame)
            arr_len: int = 4 + (k & 3)
            pos = cbor_write_head(buf, pos, 4, arr_len)
            j: int = 0
            while j < arr_len:
                seed = (seed * 1793 + 9871) & 0x7FFF
                pos = cbor_write_head(buf, pos, 0, seed)
                j = j + 1
            k = k + 1

        # Decode and verify
        rpos: int = cbor_read_val(buf, 0, pair)
        map_len: int = pair[1]
        e: int = 0
        while e < map_len:
            rpos = cbor_read_val(buf, rpos, pair)
            key_val: int = pair[1]
            rpos = cbor_read_val(buf, rpos, pair)
            alen: int = pair[1]
            acc: int = key_val
            j2: int = 0
            while j2 < alen:
                rpos = cbor_read_val(buf, rpos, pair)
                acc = (acc * 7 + pair[1]) & 0xFFFF
                j2 = j2 + 1
            checksum = (checksum * 31 + acc) % 16777213
            e = e + 1
        if rpos == pos:
            checksum = (checksum + pos) % 16777213
        frame = frame + 1

    return checksum
