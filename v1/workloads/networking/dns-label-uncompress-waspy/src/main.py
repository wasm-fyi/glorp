def decode_name_hash(pkt: list[int], pkt_len: int, offset: int) -> int:
    pos: int = offset
    jumps: int = 0
    h: int = 17
    labels: int = 0
    while pos < pkt_len and jumps < 8:
        length: int = pkt[pos]
        if length == 0:
            break
        if (length & 0xC0) == 0xC0:
            if pos + 1 >= pkt_len:
                return 0
            ptr: int = ((length & 0x3F) << 8) | pkt[pos + 1]
            if ptr >= pkt_len:
                return 0
            pos = ptr
            jumps += 1
        else:
            pos += 1
            if pos + length > pkt_len:
                return 0
            k: int = 0
            while k < length:
                h = (h * 31 + pkt[pos + k]) % 16777213
                k += 1
            pos += length
            labels += 1
    return (h + labels * 101 + jumps * 17) % 16777213

def benchmark() -> int:
    pkt: list[int] = [0] * 256
    # Root domain at offset 12: "example.com" (7,'e','x','a','m','p','l','e',3,'c','o','m',0)
    base_name: list[int] = [7, 101, 120, 97, 109, 112, 108, 101, 3, 99, 111, 109, 0]
    i: int = 0
    while i < 13:
        pkt[12 + i] = base_name[i]
        i += 1
    # Subdomain at offset 32: "api" + pointer to offset 12
    pkt[32] = 3
    pkt[33] = 97
    pkt[34] = 112
    pkt[35] = 105
    pkt[36] = 0xC0
    pkt[37] = 12
    # Build 20 compressed subdomain entries pointing to offset 32 or 12
    offsets: list[int] = [0] * 22
    offsets[0] = 12
    offsets[1] = 32
    cursor: int = 40
    seed: int = 5353
    q: int = 0
    while q < 20:
        offsets[q + 2] = cursor
        seed = (seed * 25173 + 13849) & 0xFFFF
        llen: int = 3 + (seed & 3)
        pkt[cursor] = llen
        k: int = 0
        while k < llen:
            pkt[cursor + 1 + k] = 97 + ((seed + k * 7) % 26)
            k += 1
        pkt[cursor + 1 + llen] = 0xC0
        if (q & 1) == 0:
            pkt[cursor + 2 + llen] = 32
        else:
            pkt[cursor + 2 + llen] = 12
        cursor += llen + 3
        q += 1
    acc: int = 0
    rep: int = 0
    while rep < 16:
        idx: int = 0
        while idx < 22:
            acc = (acc * 19 + decode_name_hash(pkt, cursor, offsets[idx])) % 16777213
            idx += 1
        rep += 1
    return acc
