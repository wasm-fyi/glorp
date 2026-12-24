F0: list[int] = [0] * 64
F1: list[int] = [0] * 64
F2: list[int] = [0] * 64
N0: list[int] = [0] * 64
N1: list[int] = [0] * 64
N2: list[int] = [0] * 64


def benchmark() -> int:
    # D1Q3 Lattice Boltzmann on 64 periodic sites (fixed-point scale = 1024)
    # Weights: w0 = 2/3, w1 = 1/6, w2 = 1/6
    n: int = 64
    f0: list[int] = F0
    f1: list[int] = F1
    f2: list[int] = F2
    n0: list[int] = N0
    n1: list[int] = N1
    n2: list[int] = N2

    # Initialize density pulse at center
    i: int = 0
    while i < n:
        rho: int = 1024
        if i >= 26 and i <= 38:
            rho = 1024 + (7 - (i - 32 if i >= 32 else 32 - i)) * 48
        f0[i] = (rho * 2) // 3
        f1[i] = rho // 6
        f2[i] = rho - f0[i] - f1[i]
        i = i + 1

    # BGK relaxation with omega = 0.75 (3/4)
    step: int = 0
    while step < 50:
        i = 0
        while i < n:
            a0: int = f0[i]
            a1: int = f1[i]
            a2: int = f2[i]
            rho2: int = a0 + a1 + a2
            if rho2 < 1:
                rho2 = 1
            mom: int = a1 - a2
            # u_scaled = (mom * 1024) // rho2
            u: int = (mom * 1024) // rho2
            u2: int = (u * u) >> 10  # u^2 in scale 1024

            # Equilibrium distributions (D1Q3: cs^2 = 1/3)
            # feq0 = (2/3) * rho * (1 - 1.5*u^2)
            # feq1 = (1/6) * rho * (1 + 3*u + 3*u^2)
            # feq2 = (1/6) * rho * (1 - 3*u + 3*u^2)
            feq0: int = (rho2 * (2048 - 3 * u2)) // 3072
            feq1: int = (rho2 * (1024 + 3 * u + 3 * u2)) // 6144
            feq2: int = rho2 - feq0 - feq1

            c0: int = a0 + (((feq0 - a0) * 3) >> 2)
            c1: int = a1 + (((feq1 - a1) * 3) >> 2)
            c2: int = a2 + (((feq2 - a2) * 3) >> 2)

            # Periodic streaming
            n0[i] = c0
            n1[(i + 1) & 63] = c1
            n2[(i + 63) & 63] = c2
            i = i + 1

        i = 0
        while i < n:
            f0[i] = n0[i]
            f1[i] = n1[i]
            f2[i] = n2[i]
            i = i + 1
        step = step + 1

    checksum: int = 0
    i = 0
    while i < n:
        r_tot: int = f0[i] + f1[i] + f2[i]
        u_abs: int = f1[i] - f2[i]
        if u_abs < 0:
            u_abs = -u_abs
        checksum = (checksum * 29 + r_tot + u_abs) % 16777213
        i = i + 1
    return checksum
