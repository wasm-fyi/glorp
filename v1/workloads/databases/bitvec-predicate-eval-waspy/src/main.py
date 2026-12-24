def popcount30(x: int) -> int:
    c: int = 0
    v: int = x & 0x3FFFFFFF
    while v != 0:
        v = v & (v - 1)
        c = c + 1
    return c


def benchmark() -> int:
    # Columnar batch of 120 rows packed into 4 x 30-bit selection bitvectors
    nrows: int = 120
    col_a: list[int] = [0] * nrows
    col_b: list[int] = [0] * nrows
    col_c: list[int] = [0] * nrows
    sel: list[int] = [0] * 4
    checksum: int = 0
    batch: int = 0
    while batch < 80:
        seed: int = 4421 + batch * 7331
        i: int = 0
        while i < nrows:
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            col_a[i] = (seed >> 8) & 255
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            col_b[i] = (seed >> 8) & 255
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            col_c[i] = (seed >> 8) & 255
            i = i + 1
        # Evaluate conjunctive range predicates into packed bitvectors
        w: int = 0
        total_matches: int = 0
        matched_sum: int = 0
        while w < 4:
            bits: int = 0
            base: int = w * 30
            j: int = 0
            while j < 30:
                idx: int = base + j
                a: int = col_a[idx]
                b: int = col_b[idx]
                c: int = col_c[idx]
                if a >= 40 and a <= 210 and b >= 30 and b <= 190 and (c & 3) != 0:
                    bits = bits | (1 << j)
                j = j + 1
            sel[w] = bits
            total_matches = total_matches + popcount30(bits)
            # Materialize selected rows via bitscan
            m: int = bits
            j = 0
            while m != 0:
                if (m & 1) == 1:
                    matched_sum = matched_sum + col_a[base + j] + col_b[base + j]
                m = m >> 1
                j = j + 1
            w = w + 1
        checksum = (checksum * 31 + total_matches * 101 + matched_sum + (sel[0] & 0xFFFF)) % 16777213
        batch = batch + 1
    return checksum & 0x7FFFFFFF
