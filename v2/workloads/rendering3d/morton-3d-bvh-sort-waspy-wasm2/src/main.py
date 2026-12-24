def expand_bits_10(v: int) -> int:
    res: int = 0
    b: int = 0
    while b < 10:
        if ((v >> b) & 1) != 0:
            res = res | (1 << (b * 3))
        b += 1
    return res

def morton3d(x: int, y: int, z: int) -> int:
    return (expand_bits_10(x) << 2) | (expand_bits_10(y) << 1) | expand_bits_10(z)

def clz30(v: int) -> int:
    if v == 0:
        return 30
    cnt: int = 0
    bit: int = 1 << 29
    while bit > 0:
        if (v & bit) != 0:
            break
        cnt += 1
        bit = bit >> 1
    return cnt

def benchmark() -> int:
    n: int = 128
    codes: list[int] = [0] * n
    ids: list[int] = [0] * n
    seed: int = 3030
    i: int = 0
    while i < n:
        seed = (seed * 25173 + 13849) & 0xFFFF
        x: int = seed & 1023
        seed = (seed * 25173 + 13849) & 0xFFFF
        y: int = seed & 1023
        seed = (seed * 25173 + 13849) & 0xFFFF
        z: int = seed & 1023
        codes[i] = morton3d(x, y, z)
        ids[i] = i
        i += 1
    # Shell sort (codes, ids) for BVH construction
    gap: int = n // 2
    while gap > 0:
        i = gap
        while i < n:
            kc: int = codes[i]
            ki: int = ids[i]
            j: int = i
            while j >= gap:
                if codes[j - gap] > kc:
                    codes[j] = codes[j - gap]
                    ids[j] = ids[j - gap]
                    j -= gap
                else:
                    break
            codes[j] = kc
            ids[j] = ki
            i += 1
        gap = gap // 2
    # Compute adjacent common-prefix lengths (BVH internal split metric)
    prefix_sum: int = 0
    digest: int = 0
    i = 0
    while i < n - 1:
        diff: int = codes[i] ^ codes[i + 1]
        prefix_sum += clz30(diff)
        digest = (digest * 17 + ids[i] + (codes[i] & 1023)) % 16777213
        i += 1
    return (digest + prefix_sum * 31) % 16777213
