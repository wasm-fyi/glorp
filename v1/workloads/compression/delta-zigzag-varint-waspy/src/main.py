def zigzag_enc(v: int) -> int:
    if v >= 0:
        return (v << 1) & 0x7FFFFFFF
    return (((-v) << 1) - 1) & 0x7FFFFFFF


def zigzag_dec(u: int) -> int:
    half: int = u >> 1
    if (u & 1) == 0:
        return half
    return -(half + 1)


SERIES: list[int] = [0] * 128
PACKED: list[int] = [0] * 384


def benchmark() -> int:
    n: int = 128
    series: list[int] = SERIES
    packed: list[int] = PACKED
    checksum: int = 0
    batch: int = 0
    while batch < 80:
        seed: int = 3301 + batch * 6173
        val: int = 10000 + batch * 17
        i: int = 0
        while i < n:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            step: int = ((seed >> 4) & 127) - 32
            if (i & 15) == 0:
                step = step * 19
            val = val + step
            series[i] = val
            i = i + 1
        # Delta + ZigZag + LEB128 varint pack
        out_len: int = 0
        prev: int = 0
        i = 0
        while i < n:
            delta: int = series[i] - prev
            prev = series[i]
            zz: int = zigzag_enc(delta)
            while zz >= 128:
                packed[out_len] = (zz & 127) | 128
                out_len = out_len + 1
                zz = zz >> 7
            packed[out_len] = zz & 127
            out_len = out_len + 1
            i = i + 1
        # Decode back and verify round-trip sum
        pos: int = 0
        rec: int = 0
        mismatch: int = 0
        i = 0
        while i < n:
            u: int = 0
            shift: int = 0
            while pos < out_len:
                b: int = packed[pos]
                pos = pos + 1
                u = u | ((b & 127) << shift)
                if (b & 128) == 0:
                    break
                shift = shift + 7
            rec = rec + zigzag_dec(u)
            if rec != series[i]:
                mismatch = mismatch + 1
            i = i + 1
        checksum = (checksum * 31 + out_len * 13 + (rec & 0xFFFF) + mismatch * 997) % 16777213
        batch = batch + 1
    return checksum & 0x7FFFFFFF
