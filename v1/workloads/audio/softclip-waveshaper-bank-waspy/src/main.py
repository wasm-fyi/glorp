def softclip_asym(x: int, bias: int) -> int:
    # Q10 fixed-point asymmetric cubic soft clipper: y = x - x^3 / 3
    v: int = x + bias
    if v > 1024:
        v = 1024
    elif v < -1024:
        v = -1024
    sq: int = (v * v) >> 10
    cube: int = (sq * v) >> 10
    return v - (cube // 3)


def benchmark() -> int:
    bands: int = 4
    prev_x: list[int] = [0] * bands
    prev_y: list[int] = [0] * bands
    lp_state: list[int] = [0] * bands
    gains: list[int] = [320, 440, 560, 700]
    biases: list[int] = [48, -32, 64, -48]
    buf: list[int] = [0] * 128
    checksum: int = 0
    block: int = 0
    while block < 32:
        i: int = 0
        while i < 128:
            t: int = block * 128 + i
            s: int = ((t * 29) & 1023) - 512 + (((t * 73) & 511) - 256)
            buf[i] = s
            i = i + 1
        i = 0
        while i < 128:
            sig: int = buf[i]
            out_mix: int = 0
            b: int = 0
            while b < bands:
                # One-pole split per band
                lp: int = lp_state[b] + ((sig - lp_state[b]) >> (b + 1))
                lp_state[b] = lp
                driven: int = (lp * gains[b]) >> 8
                shaped: int = softclip_asym(driven, biases[b])
                # DC-blocking high-pass filter: y[n] = x[n] - x[n-1] + 0.992 * y[n-1]
                hp: int = shaped - prev_x[b] + ((prev_y[b] * 254) >> 8)
                prev_x[b] = shaped
                prev_y[b] = hp
                out_mix = out_mix + hp
                b = b + 1
            checksum = (checksum * 19 + (out_mix + 32768)) % 16777213
            i = i + 1
        block = block + 1
    return checksum & 0x7FFFFFFF
