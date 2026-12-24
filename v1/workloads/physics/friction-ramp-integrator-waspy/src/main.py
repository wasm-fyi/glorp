def benchmark() -> int:
    # 4 ramp segments with fixed-point (scale=1024) sin and cos of slope angle
    seg_sin: list[int] = [178, 350, 512, 260]
    seg_cos: list[int] = [1008, 962, 886, 990]
    n_blocks: int = 16
    pos: list[int] = [0] * n_blocks
    vel: list[int] = [0] * n_blocks
    mu_s: list[int] = [0] * n_blocks
    mu_k: list[int] = [0] * n_blocks
    seed: int = 1414
    i: int = 0
    while i < n_blocks:
        seed = (seed * 25173 + 13849) & 0xFFFF
        pos[i] = (i * 120) & 1023
        vel[i] = ((seed & 63) - 20) * 4
        mu_s[i] = 280 + (i & 7) * 35
        mu_k[i] = 200 + (i & 7) * 28
        i += 1
    g: int = 980
    dt: int = 64  # 64/1024
    stuck_events: int = 0
    step: int = 0
    while step < 64:
        i = 0
        while i < n_blocks:
            seg: int = (pos[i] >> 9) & 3
            s_val: int = seg_sin[seg]
            c_val: int = seg_cos[seg]
            f_grav: int = (g * s_val) // 1024
            f_norm: int = (g * c_val) // 1024
            f_stat_max: int = (mu_s[i] * f_norm) // 1024
            f_kin: int = (mu_k[i] * f_norm) // 1024
            v: int = vel[i]
            if v == 0:
                if f_grav <= f_stat_max:
                    stuck_events += 1
                else:
                    acc: int = f_grav - f_kin
                    vel[i] = (acc * dt) // 1024
            else:
                acc = f_grav - f_kin
                if v < 0:
                    acc = f_grav + f_kin
                nv: int = v + (acc * dt) // 1024
                if (v > 0 and nv < 0) or (v < 0 and nv > 0):
                    nv = 0
                vel[i] = nv
            pos[i] = pos[i] + (vel[i] * dt) // 1024
            if pos[i] < 0:
                pos[i] = 0
                vel[i] = 0
            i += 1
        step += 1
    checksum: int = stuck_events * 97
    i = 0
    while i < n_blocks:
        checksum = (checksum * 29 + pos[i] + vel[i] + 4096) % 16777213
        i += 1
    return checksum
