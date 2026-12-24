def mod_pow(base: int, exp: int, mod: int) -> int:
    res: int = 1
    b: int = base % mod
    e: int = exp
    while e > 0:
        if (e & 1) == 1:
            res = (res * b) % mod
        b = (b * b) % mod
        e = e >> 1
    return res


def is_strong_probable_prime(n: int, a: int, d: int, s: int) -> int:
    x: int = mod_pow(a, d, n)
    if x == 1 or x == n - 1:
        return 1
    r: int = 1
    while r < s:
        x = (x * x) % n
        if x == n - 1:
            return 1
        r = r + 1
    return 0


def benchmark() -> int:
    witnesses: list[int] = [2, 3, 5, 7, 11]
    hist: list[int] = [0] * 32
    prime_cnt: int = 0
    checksum: int = 0

    n: int = 1001
    while n < 15001:
        d: int = n - 1
        s: int = 0
        while (d & 1) == 0:
            d = d >> 1
            s = s + 1

        ok: int = 1
        wi: int = 0
        while wi < 5:
            a: int = witnesses[wi]
            if a < n:
                if is_strong_probable_prime(n, a, d, s) == 0:
                    ok = 0
                    break
            wi = wi + 1

        if ok == 1:
            prime_cnt = prime_cnt + 1
            bucket: int = (n >> 9) & 31
            hist[bucket] = hist[bucket] + 1
            checksum = (checksum * 29 + n) % 16777213
        n = n + 2

    i: int = 0
    while i < 32:
        checksum = (checksum * 17 + hist[i]) % 16777213
        i = i + 1
    return (checksum + prime_cnt) % 16777213
