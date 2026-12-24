def zigzag_encode(n: int) -> int:
    if n >= 0:
        return n << 1
    return ((-n) << 1) - 1


def zigzag_decode(u: int) -> int:
    if (u & 1) == 0:
        return u >> 1
    return -((u + 1) >> 1)


def write_varint(buf: list[int], pos: int, v: int) -> int:
    x: int = v
    while x >= 128:
        buf[pos] = (x & 127) | 128
        pos = pos + 1
        x = x >> 7
    buf[pos] = x & 127
    return pos + 1


def read_varint(buf: list[int], pos: int, out: list[int]) -> int:
    val: int = 0
    shift: int = 0
    while True:
        b: int = buf[pos]
        pos = pos + 1
        val = val | ((b & 127) << shift)
        if (b & 128) == 0:
            break
        shift = shift + 7
    out[0] = val
    return pos


def benchmark() -> int:
    buf: list[int] = [0] * 256
    sub: list[int] = [0] * 64
    out: list[int] = [0] * 2
    seed: int = 24681
    checksum: int = 0

    msg: int = 0
    while msg < 120:
        # Encode submessage: 3 zigzag sint32 fields
        spos: int = 0
        f: int = 1
        while f <= 3:
            seed = (seed * 1453 + 17389) & 0x7FFF
            sval: int = (seed & 8191) - 4096
            spos = write_varint(sub, spos, (f << 3) | 0)
            spos = write_varint(sub, spos, zigzag_encode(sval))
            f = f + 1

        # Encode outer message: field 1 varint, field 2 length-delimited submessage, field 3 sint
        pos: int = 0
        pos = write_varint(buf, pos, (1 << 3) | 0)
        pos = write_varint(buf, pos, msg * 19 + 7)
        pos = write_varint(buf, pos, (2 << 3) | 2)
        pos = write_varint(buf, pos, spos)
        i: int = 0
        while i < spos:
            buf[pos] = sub[i]
            pos = pos + 1
            i = i + 1
        pos = write_varint(buf, pos, (3 << 3) | 0)
        pos = write_varint(buf, pos, zigzag_encode(-msg * 13 + 500))

        # Parse outer + inner messages
        rpos: int = 0
        while rpos < pos:
            rpos = read_varint(buf, rpos, out)
            tag: int = out[0]
            wire: int = tag & 7
            field: int = tag >> 3
            if wire == 0:
                rpos = read_varint(buf, rpos, out)
                v: int = out[0]
                if field == 3:
                    v = zigzag_decode(v) + 8192
                checksum = (checksum * 31 + (v & 0xFFFF)) % 16777213
            elif wire == 2:
                rpos = read_varint(buf, rpos, out)
                slen: int = out[0]
                end: int = rpos + slen
                while rpos < end:
                    rpos = read_varint(buf, rpos, out)
                    rpos = read_varint(buf, rpos, out)
                    dv: int = zigzag_decode(out[0]) + 8192
                    checksum = (checksum * 17 + (dv & 0xFFFF)) % 16777213
        msg = msg + 1

    return checksum
