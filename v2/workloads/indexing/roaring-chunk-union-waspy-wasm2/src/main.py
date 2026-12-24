def popcount32(x: int) -> int:
    c: int = 0
    v: int = x
    while v != 0:
        v = v & (v - 1)
        c += 1
    return c

def sparse_union_count(a: list[int], na: int, b: list[int], nb: int) -> int:
    ia: int = 0
    ib: int = 0
    cnt: int = 0
    acc: int = 0
    while ia < na and ib < nb:
        va: int = a[ia]
        vb: int = b[ib]
        if va < vb:
            acc = (acc + va) & 0x7FFFFFFF
            ia += 1
        elif vb < va:
            acc = (acc + vb) & 0x7FFFFFFF
            ib += 1
        else:
            acc = (acc + va) & 0x7FFFFFFF
            ia += 1
            ib += 1
        cnt += 1
    while ia < na:
        acc = (acc + a[ia]) & 0x7FFFFFFF
        ia += 1
        cnt += 1
    while ib < nb:
        acc = (acc + b[ib]) & 0x7FFFFFFF
        ib += 1
        cnt += 1
    return (cnt * 131 + acc) % 16777213

def benchmark() -> int:
    na: int = 128
    nb: int = 128
    sa: list[int] = [0] * na
    sb: list[int] = [0] * nb
    va: int = 0
    vb: int = 0
    seed: int = 5555
    i: int = 0
    while i < na:
        seed = (seed * 25173 + 13849) & 0xFFFF
        va += 1 + (seed & 31)
        sa[i] = va & 0xFFFF
        seed = (seed * 25173 + 13849) & 0xFFFF
        vb += 1 + (seed & 31)
        sb[i] = vb & 0xFFFF
        i += 1
    sparse_res: int = sparse_union_count(sa, na, sb, nb)
    # Dense 1024-bit bitmap chunks (32 words of 32 bits)
    words: int = 32
    da: list[int] = [0] * words
    db: list[int] = [0] * words
    i = 0
    while i < na:
        bit_a: int = sa[i] & 1023
        da[bit_a >> 5] = da[bit_a >> 5] | (1 << (bit_a & 31))
        bit_b: int = sb[i] & 1023
        db[bit_b >> 5] = db[bit_b >> 5] | (1 << (bit_b & 31))
        i += 1
    union_bits: int = 0
    inter_bits: int = 0
    w: int = 0
    while w < words:
        union_bits += popcount32(da[w] | db[w])
        inter_bits += popcount32(da[w] & db[w])
        w += 1
    return (sparse_res + union_bits * 257 + inter_bits * 521) % 16777213
