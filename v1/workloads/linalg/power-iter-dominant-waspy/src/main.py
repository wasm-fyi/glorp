def isqrt(n: int) -> int:
    if n <= 0:
        return 0
    x: int = n
    y: int = (x + 1) // 2
    while y < x:
        x = y
        y = (x + n // x) // 2
    return x

def benchmark() -> int:
    n: int = 12
    scale: int = 512
    mat: list[int] = [0] * (n * n)
    seed: int = 9991
    r: int = 0
    while r < n:
        c: int = r
        while c < n:
            seed = (seed * 25173 + 13849) & 0xFFFF
            v: int = (seed & 31) + 4
            if r == c:
                v += 64 + r * 5
            mat[r * n + c] = v
            mat[c * n + r] = v
            c += 1
        r += 1
    vec: list[int] = [scale // n] * n
    nxt: list[int] = [0] * n
    iters: int = 0
    while iters < 24:
        norm_sq: int = 0
        r = 0
        while r < n:
            acc: int = 0
            c = 0
            while c < n:
                acc += (mat[r * n + c] * vec[c]) // 64
                c += 1
            nxt[r] = acc
            norm_sq += (acc * acc) // scale
            r += 1
        norm: int = isqrt(norm_sq * scale)
        if norm == 0:
            norm = 1
        r = 0
        while r < n:
            vec[r] = (nxt[r] * scale) // norm
            r += 1
        iters += 1
    # Rayleigh quotient v^T A v / v^T v
    num: int = 0
    den: int = 0
    r = 0
    while r < n:
        av: int = 0
        c = 0
        while c < n:
            av += (mat[r * n + c] * vec[c]) // 64
            c += 1
        num += (vec[r] * av) // scale
        den += (vec[r] * vec[r]) // scale
        r += 1
    if den <= 0:
        den = 1
    eig: int = (num * scale) // den
    acc_v: int = 0
    r = 0
    while r < n:
        acc_v = (acc_v * 17 + vec[r] + 1024) % 16777213
        r += 1
    return (eig + acc_v) % 16777213
