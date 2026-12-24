def benchmark() -> int:
    n: int = 16
    scale: int = 1024
    pos: list[int] = [0] * n
    vel: list[int] = [0] * n
    acc: list[int] = [0] * n
    i: int = 0
    while i < n:
        pos[i] = ((i * 97) & 511) - 256
        vel[i] = ((i * 53) & 255) - 128
        i += 1
    # Velocity-Verlet symplectic integration of coupled damped harmonic oscillators
    k_self: int = 180
    k_coup: int = 90
    damp: int = 12
    dt: int = 64  # 64/1024 = 0.0625
    # Initial acceleration
    i = 0
    while i < n:
        f: int = -(k_self * pos[i]) // scale - (damp * vel[i]) // scale
        if i > 0:
            f += (k_coup * (pos[i - 1] - pos[i])) // scale
        if i + 1 < n:
            f += (k_coup * (pos[i + 1] - pos[i])) // scale
        acc[i] = f
        i += 1
    step: int = 0
    while step < 64:
        # Half-step velocity and full-step position
        i = 0
        while i < n:
            vel[i] = vel[i] + (acc[i] * dt) // (2 * scale)
            pos[i] = pos[i] + (vel[i] * dt) // scale
            i += 1
        # Recompute forces and complete velocity step
        i = 0
        while i < n:
            f = -(k_self * pos[i]) // scale - (damp * vel[i]) // scale
            if i > 0:
                f += (k_coup * (pos[i - 1] - pos[i])) // scale
            if i + 1 < n:
                f += (k_coup * (pos[i + 1] - pos[i])) // scale
            acc[i] = f
            vel[i] = vel[i] + (f * dt) // (2 * scale)
            i += 1
        step += 1
    digest: int = 0
    i = 0
    while i < n:
        digest = (digest * 31 + pos[i] + vel[i] + 4096) % 16777213
        i += 1
    return digest
