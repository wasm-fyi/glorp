def mix_hash(x: int) -> int:
    h: int = (x ^ (x >> 13)) & 0x7FFFFFFF
    h = ((h & 0xFFFF) * 26543 + ((h >> 16) * 40503)) & 0x7FFFFFFF
    h = (h ^ (h >> 11)) & 0x7FFFFFFF
    return h

def clz_24(v: int) -> int:
    if v == 0:
        return 25
    cnt: int = 1
    bit: int = 1 << 23
    while bit > 0 and (v & bit) == 0:
        cnt += 1
        bit = bit >> 1
    return cnt

def benchmark() -> int:
    m: int = 64
    regs: list[int] = [0] * m
    n_items: int = 2048
    seed: int = 9182
    i: int = 0
    while i < n_items:
        seed = (seed * 25173 + 13849) & 0xFFFF
        key: int = (i & 511) + ((seed & 63) << 9)
        h: int = mix_hash(key)
        bucket: int = h & 63
        rem: int = (h >> 6) & 0xFFFFFF
        rho: int = clz_24(rem)
        if rho > regs[bucket]:
            regs[bucket] = rho
        i += 1
    inv_sum: int = 0
    zeros: int = 0
    reg_hash: int = 0
    b: int = 0
    while b < m:
        r: int = regs[b]
        if r == 0:
            zeros += 1
        shift: int = 20 - r
        if shift < 0:
            shift = 0
        inv_sum += 1 << shift
        reg_hash = (reg_hash * 31 + r) % 16777213
        b += 1
    if inv_sum <= 0:
        inv_sum = 1
    # alpha_64 ~= 0.709; est = alpha * m * m / sum(2^-r)
    num: int = (709 * m * m) // 1000
    est: int = (num << 14) // (inv_sum >> 6 if inv_sum >= 64 else 1)
    return (est + zeros * 131 + reg_hash) % 16777213
