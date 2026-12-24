def benchmark() -> int:
    # Constant-velocity 1D integer Kalman filter (scale = 1024, dt = 1)
    n_steps: int = 128
    meas: list[int] = [0] * n_steps
    seed: int = 1960
    true_p: int = 0
    true_v: int = 48
    i: int = 0
    while i < n_steps:
        if i == 40:
            true_v = 80
        elif i == 85:
            true_v = 24
        true_p += true_v
        seed = (seed * 25173 + 13849) & 0xFFFF
        noise: int = ((seed & 63) - 32) * 3
        meas[i] = true_p + noise
        i += 1
    # State [x_pos, x_vel] and 2x2 covariance P (scaled by 1024)
    x_pos: int = 0
    x_vel: int = 0
    p00: int = 2048
    p01: int = 0
    p11: int = 1024
    q00: int = 32
    q11: int = 16
    r_var: int = 512
    digest: int = 0
    i = 0
    while i < n_steps:
        # Predict: x = F x, P = F P F^T + Q with F = [[1, 1], [0, 1]]
        x_pos = x_pos + x_vel
        np00: int = p00 + 2 * p01 + p11 + q00
        np01: int = p01 + p11
        np11: int = p11 + q11
        # Update: H = [1, 0], S = np00 + R
        innov: int = meas[i] - x_pos
        s_den: int = np00 + r_var
        if s_den <= 0:
            s_den = 1
        k0: int = (np00 * 1024) // s_den
        k1: int = (np01 * 1024) // s_den
        x_pos = x_pos + (k0 * innov) // 1024
        x_vel = x_vel + (k1 * innov) // 1024
        p00 = ((1024 - k0) * np00) // 1024
        p01 = ((1024 - k0) * np01) // 1024
        p11 = np11 - (k1 * np01) // 1024
        if p00 < 16:
            p00 = 16
        if p11 < 8:
            p11 = 8
        digest = (digest * 23 + x_pos + x_vel * 7 + 16384) % 16777213
        i += 1
    return digest
