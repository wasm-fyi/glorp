def benchmark() -> int:
    # Reuse a 256-byte frame buffer across 24 masked WebSocket frames
    buf: list[int] = [0] * 256
    seed: int = 9001
    digest: int = 0
    parsed: int = 0
    f: int = 0
    while f < 24:
        seed = (seed * 25173 + 13849) & 0xFFFF
        plen: int = 32 + (seed & 127)
        if f == 5 or f == 11 or f == 19:
            plen = 132 + (seed & 31)
        pos: int = 0
        opcode: int = 1 + (f & 1)
        buf[pos] = 0x80 | opcode
        pos += 1
        if plen < 126:
            buf[pos] = 0x80 | plen
            pos += 1
        else:
            buf[pos] = 0x80 | 126
            buf[pos + 1] = (plen >> 8) & 0xFF
            buf[pos + 2] = plen & 0xFF
            pos += 3
        k0: int = (seed >> 8) & 0xFF
        k1: int = seed & 0xFF
        k2: int = (k0 ^ 0x5A) & 0xFF
        k3: int = (k1 ^ 0xA5) & 0xFF
        buf[pos] = k0
        buf[pos + 1] = k1
        buf[pos + 2] = k2
        buf[pos + 3] = k3
        pos += 4
        i: int = 0
        while i < plen:
            raw: int = (f * 13 + i * 7) & 0xFF
            km: int = k0
            m: int = i & 3
            if m == 1:
                km = k1
            elif m == 2:
                km = k2
            elif m == 3:
                km = k3
            buf[pos + i] = raw ^ km
            i += 1
        # Parse header and unmask payload in-place
        cur: int = 2
        op: int = buf[0] & 0x0F
        masked: int = (buf[1] >> 7) & 1
        length: int = buf[1] & 0x7F
        if length == 126:
            length = (buf[cur] << 8) | buf[cur + 1]
            cur += 2
        mk0: int = 0
        mk1: int = 0
        mk2: int = 0
        mk3: int = 0
        if masked == 1:
            mk0 = buf[cur]
            mk1 = buf[cur + 1]
            mk2 = buf[cur + 2]
            mk3 = buf[cur + 3]
            cur += 4
        i = 0
        while i < length:
            km = mk0
            m = i & 3
            if m == 1:
                km = mk1
            elif m == 2:
                km = mk2
            elif m == 3:
                km = mk3
            plain: int = buf[cur + i] ^ km
            buf[cur + i] = plain
            digest = (digest * 17 + plain + op) % 16777213
            i += 1
        parsed += 1
        f += 1
    return (digest + parsed * 97) % 16777213
