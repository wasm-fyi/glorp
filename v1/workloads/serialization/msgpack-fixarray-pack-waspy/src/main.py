def mp_write_int(buf: list[int], pos: int, v: int) -> int:
    if v >= 0 and v <= 127:
        buf[pos] = v
        return pos + 1
    if v >= -32 and v < 0:
        buf[pos] = v & 255
        return pos + 1
    if v >= 0 and v <= 255:
        buf[pos] = 0xCC
        buf[pos + 1] = v
        return pos + 2
    buf[pos] = 0xCD
    buf[pos + 1] = (v >> 8) & 255
    buf[pos + 2] = v & 255
    return pos + 3


def mp_read_int(buf: list[int], pos: int, out: list[int]) -> int:
    b: int = buf[pos]
    if b <= 127:
        out[0] = b
        return pos + 1
    if b >= 224:
        out[0] = b - 256
        return pos + 1
    if b == 0xCC:
        out[0] = buf[pos + 1]
        return pos + 2
    out[0] = (buf[pos + 1] << 8) | buf[pos + 2]
    return pos + 3


def benchmark() -> int:
    buf: list[int] = [0] * 256
    out: list[int] = [0] * 2
    seed: int = 33713
    checksum: int = 0

    frame: int = 0
    while frame < 96:
        pos: int = 0
        # Outer fixarray of 4 fixmaps
        buf[pos] = 0x90 | 4
        pos = pos + 1
        rec: int = 0
        while rec < 4:
            # Fixmap with 3 entries
            buf[pos] = 0x80 | 3
            pos = pos + 1
            k: int = 0
            while k < 3:
                pos = mp_write_int(buf, pos, k + rec * 4)
                if k == 2:
                    # Nested fixarray of 3 values
                    buf[pos] = 0x90 | 3
                    pos = pos + 1
                    j: int = 0
                    while j < 3:
                        seed = (seed * 1427 + 19333) & 0x7FFF
                        val: int = (seed & 1023) if (j & 1) == 0 else -((seed & 31) + 1)
                        pos = mp_write_int(buf, pos, val)
                        j = j + 1
                else:
                    seed = (seed * 1427 + 19333) & 0x7FFF
                    pos = mp_write_int(buf, pos, seed & 4095)
                k = k + 1
            rec = rec + 1

        # Scan back
        rpos: int = 0
        outer_len: int = buf[rpos] & 15
        rpos = rpos + 1
        r: int = 0
        while r < outer_len:
            mlen: int = buf[rpos] & 15
            rpos = rpos + 1
            m: int = 0
            while m < mlen:
                rpos = mp_read_int(buf, rpos, out)
                key_v: int = out[0]
                if (buf[rpos] & 0xF0) == 0x90:
                    alen: int = buf[rpos] & 15
                    rpos = rpos + 1
                    a: int = 0
                    while a < alen:
                        rpos = mp_read_int(buf, rpos, out)
                        v2: int = out[0] + 64
                        checksum = (checksum * 29 + key_v + v2) % 16777213
                        a = a + 1
                else:
                    rpos = mp_read_int(buf, rpos, out)
                    checksum = (checksum * 31 + key_v + out[0] + 64) % 16777213
                m = m + 1
            r = r + 1
        if rpos == pos:
            checksum = (checksum + pos) % 16777213
        frame = frame + 1

    return checksum
