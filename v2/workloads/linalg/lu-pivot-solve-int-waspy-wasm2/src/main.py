def benchmark() -> int:
    n: int = 10
    scale: int = 256
    mat: list[int] = [0] * (n * n)
    rhs: list[int] = [0] * n
    perm: list[int] = [0] * n
    seed: int = 1357
    r: int = 0
    while r < n:
        perm[r] = r
        row_abs: int = 0
        c: int = 0
        while c < n:
            seed = (seed * 25173 + 13849) & 0xFFFF
            if r != c:
                val: int = ((seed & 63) - 32) * 4
                mat[r * n + c] = val
                row_abs += val if val >= 0 else -val
            c += 1
        mat[r * n + r] = row_abs + 4 * scale
        rhs[r] = ((r + 1) * 19 - 50) * scale
        r += 1
    # Partial pivoting LU factorization in fixed-point
    k: int = 0
    while k < n:
        piv: int = k
        max_v: int = mat[k * n + k]
        if max_v < 0:
            max_v = -max_v
        i: int = k + 1
        while i < n:
            av: int = mat[i * n + k]
            if av < 0:
                av = -av
            if av > max_v:
                max_v = av
                piv = i
            i += 1
        if piv != k:
            tp: int = perm[k]
            perm[k] = perm[piv]
            perm[piv] = tp
            j: int = 0
            while j < n:
                tmp: int = mat[k * n + j]
                mat[k * n + j] = mat[piv * n + j]
                mat[piv * n + j] = tmp
                j += 1
        diag: int = mat[k * n + k]
        if diag == 0:
            diag = scale
        i = k + 1
        while i < n:
            factor: int = (mat[i * n + k] * scale) // diag
            mat[i * n + k] = factor
            j = k + 1
            while j < n:
                mat[i * n + j] = mat[i * n + j] - (factor * mat[k * n + j]) // scale
                j += 1
            i += 1
        k += 1
    # Forward substitution Ly = Pb
    y: list[int] = [0] * n
    i = 0
    while i < n:
        s: int = rhs[perm[i]]
        j = 0
        while j < i:
            s -= (mat[i * n + j] * y[j]) // scale
            j += 1
        y[i] = s
        i += 1
    # Backward substitution Ux = y
    x: list[int] = [0] * n
    i = n - 1
    while i >= 0:
        s = y[i]
        j = i + 1
        while j < n:
            s -= (mat[i * n + j] * x[j]) // scale
            j += 1
        d: int = mat[i * n + i]
        if d == 0:
            d = scale
        x[i] = (s * scale) // d
        i -= 1
    acc: int = 0
    i = 0
    while i < n:
        v: int = x[i]
        if v < 0:
            v = -v
        acc = (acc * 37 + v + perm[i]) % 16777213
        i += 1
    return acc
