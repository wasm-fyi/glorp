SUB: list[int] = [0] * 128
DIAG: list[int] = [0] * 128
SUP: list[int] = [0] * 128
RHS: list[int] = [0] * 128
C_PRIME: list[int] = [0] * 128
D_PRIME: list[int] = [0] * 128
SOL: list[int] = [0] * 128

def benchmark() -> int:
    n: int = 128
    scale: int = 256
    sub: list[int] = SUB
    diag: list[int] = DIAG
    sup: list[int] = SUP
    rhs: list[int] = RHS
    seed: int = 4099
    i: int = 0
    while i < n:
        seed = (seed * 25173 + 13849) & 0xFFFF
        sub[i] = -64 - (seed & 31)
        sup[i] = -64 - ((seed >> 5) & 31)
        diag[i] = 4 * scale + ((seed >> 10) & 63)
        rhs[i] = (((i * 13) & 127) - 64) * scale
        i += 1
    c_prime: list[int] = C_PRIME
    d_prime: list[int] = D_PRIME
    c_prime[0] = (sup[0] * scale) // diag[0]
    d_prime[0] = (rhs[0] * scale) // diag[0]
    i = 1
    while i < n:
        denom: int = diag[i] - (sub[i] * c_prime[i - 1]) // scale
        if denom == 0:
            denom = scale
        if i < n - 1:
            c_prime[i] = (sup[i] * scale) // denom
        num: int = rhs[i] - (sub[i] * d_prime[i - 1]) // scale
        d_prime[i] = (num * scale) // denom
        i += 1
    sol: list[int] = SOL
    sol[n - 1] = d_prime[n - 1]
    i = n - 2
    while i >= 0:
        sol[i] = d_prime[i] - (c_prime[i] * sol[i + 1]) // scale
        i -= 1
    checksum: int = 0
    i = 0
    while i < n:
        v: int = sol[i]
        if v < 0:
            v = -v
        checksum = (checksum * 29 + v) % 16777213
        i += 1
    return checksum
