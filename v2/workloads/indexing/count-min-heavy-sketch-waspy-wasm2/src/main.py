def cm_hash(key: int, seed_a: int, seed_b: int, width: int) -> int:
    v: int = ((key & 0x7FFF) * seed_a + seed_b) & 0x7FFFFFFF
    v = (v ^ (v >> 9)) & 0x7FFFFFFF
    return v % width

TABLE: list[int] = [0] * 512
SA: list[int] = [131, 257, 521, 1031]
SB: list[int] = [17, 53, 97, 193]


def benchmark() -> int:
    rows: int = 4
    width: int = 128
    table: list[int] = TABLE
    sa: list[int] = SA
    sb: list[int] = SB
    z: int = 0
    while z < 512:
        table[z] = 0
        z += 1
    seed: int = 31415
    i: int = 0
    while i < 1500:
        seed = (seed * 25173 + 13849) & 0xFFFF
        # Zipf-like skewed key distribution
        r: int = seed & 1023
        key: int = 0
        if r < 400:
            key = r & 7
        elif r < 800:
            key = 8 + (r & 31)
        else:
            key = 40 + (r & 127)
        row: int = 0
        while row < rows:
            col: int = cm_hash(key, sa[row], sb[row], width)
            idx: int = row * width + col
            table[idx] = table[idx] + 1
            row += 1
        i += 1
    checksum: int = 0
    q: int = 0
    while q < 168:
        best: int = 1000000
        row = 0
        while row < rows:
            col: int = cm_hash(q, sa[row], sb[row], width)
            c: int = table[row * width + col]
            if c < best:
                best = c
            row += 1
        checksum = (checksum * 19 + best + q) % 16777213
        q += 1
    return checksum
