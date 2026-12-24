def hash1(k: int) -> int:
    x: int = (((k ^ (k >> 7)) & 0xFFFF) * 40503) & 0x7FFFFFFF
    return (x >> 11) & 2047


def hash2(k: int) -> int:
    x: int = ((((k & 0xFFFF) * 31337) ^ (k >> 5)) & 0x7FFFFFFF)
    return (x >> 9) & 2047


def benchmark() -> int:
    # 2048-bit Bloom filter (64 x 32-bit words, using 30 bits per word -> 1920 bits, mod 1920)
    nwords: int = 64
    bits: list[int] = [0] * nwords
    nbits: int = 1920
    checksum: int = 0
    window: int = 0
    while window < 48:
        i: int = 0
        while i < nwords:
            bits[i] = 0
            i = i + 1
        seed: int = 8009 + window * 3313
        surviving: int = 0
        payload_acc: int = 0
        ev: int = 0
        while ev < 384:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            # Key space 256 causes frequent duplicates
            key: int = (seed >> 8) & 255
            payload: int = 1 + ((seed >> 8) & 255)
            h1: int = hash1(key) % nbits
            h2: int = hash2(key) % nbits
            h3: int = (h1 + h2) % nbits
            w1: int = h1 // 30
            m1: int = 1 << (h1 % 30)
            w2: int = h2 // 30
            m2: int = 1 << (h2 % 30)
            w3: int = h3 // 30
            m3: int = 1 << (h3 % 30)
            seen: int = 1
            if (bits[w1] & m1) == 0 or (bits[w2] & m2) == 0 or (bits[w3] & m3) == 0:
                seen = 0
            if seen == 0:
                bits[w1] = bits[w1] | m1
                bits[w2] = bits[w2] | m2
                bits[w3] = bits[w3] | m3
                surviving = surviving + 1
                payload_acc = (payload_acc + payload * (key + 1)) % 16777213
            ev = ev + 1
        checksum = (checksum * 31 + surviving * 17 + payload_acc) % 16777213
        window = window + 1
    return checksum & 0x7FFFFFFF
