def can_pair(a: int, b: int) -> int:
    # 0=A, 1=U, 2=G, 3=C; Watson-Crick (A-U, G-C) and wobble (G-U)
    if (a == 0 and b == 1) or (a == 1 and b == 0):
        return 1
    if (a == 2 and b == 3) or (a == 3 and b == 2):
        return 1
    if (a == 2 and b == 1) or (a == 1 and b == 2):
        return 1
    return 0


SEQ: list[int] = [0] * 20
DP: list[int] = [0] * 400


def benchmark() -> int:
    n: int = 20
    seq: list[int] = SEQ
    dp: list[int] = DP
    checksum: int = 0
    hairpin: int = 0
    while hairpin < 20:
        seed: int = 7919 + hairpin * 4099
        i: int = 0
        while i < n:
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            seq[i] = (seed >> 4) & 3
            i = i + 1
        idx: int = 0
        while idx < n * n:
            dp[idx] = 0
            idx = idx + 1
        span: int = 4
        while span < n:
            i = 0
            while i < n - span:
                j: int = i + span
                best: int = dp[(i + 1) * n + j]
                cand: int = dp[i * n + (j - 1)]
                if cand > best:
                    best = cand
                if can_pair(seq[i], seq[j]) == 1:
                    paired: int = dp[(i + 1) * n + (j - 1)] + 1
                    if paired > best:
                        best = paired
                k: int = i + 1
                while k < j:
                    bif: int = dp[i * n + k] + dp[(k + 1) * n + j]
                    if bif > best:
                        best = bif
                    k = k + 1
                dp[i * n + j] = best
                i = i + 1
            span = span + 1
        checksum = (checksum * 41 + dp[n - 1] * 13 + dp[1 * n + (n - 2)]) % 16777213
        hairpin = hairpin + 1
    return checksum & 0x7FFFFFFF
