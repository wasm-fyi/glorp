def benchmark() -> int:
    num_upstreams: int = 16
    win_size: int = 16
    # State: 0 = CLOSED, 1 = OPEN, 2 = HALF_OPEN
    cb_state: list[int] = [0] * 16
    cooldown: list[int] = [0] * 16
    half_ok: list[int] = [0] * 16
    err_sum: list[int] = [0] * 16
    win_pos: list[int] = [0] * 16
    ring: list[int] = [0] * 256

    rng: int = 987653
    transitions: int = 0
    rejected: int = 0
    admitted: int = 0
    tick: int = 0
    while tick < 1600:
        rng = (rng * 1597 + 51749) & 1048575
        u: int = (rng >> 12) & 15
        # Burst errors on specific tick ranges to trigger open/half-open cycles
        burst: int = ((tick >> 5) + u) & 7
        is_err: int = 0
        if burst == 0:
            if ((rng >> 4) & 7) < 5:
                is_err = 1
        else:
            if ((rng >> 4) & 15) == 0:
                is_err = 1

        st: int = cb_state[u]
        if st == 1:
            if cooldown[u] > 0:
                cooldown[u] = cooldown[u] - 1
                rejected = rejected + 1
            else:
                cb_state[u] = 2
                half_ok[u] = 0
                transitions = transitions + 1
                st = 2

        if st != 1:
            admitted = admitted + 1
            base: int = u * win_size
            pos: int = win_pos[u]
            old: int = ring[base + pos]
            ring[base + pos] = is_err
            err_sum[u] = err_sum[u] - old + is_err
            win_pos[u] = (pos + 1) & 15

            if st == 0:
                if err_sum[u] >= 6:
                    cb_state[u] = 1
                    cooldown[u] = 12
                    transitions = transitions + 1
            else:
                if is_err == 1:
                    cb_state[u] = 1
                    cooldown[u] = 18
                    half_ok[u] = 0
                    transitions = transitions + 1
                else:
                    half_ok[u] = half_ok[u] + 1
                    if half_ok[u] >= 3:
                        cb_state[u] = 0
                        err_sum[u] = 0
                        k: int = 0
                        while k < win_size:
                            ring[base + k] = 0
                            k = k + 1
                        transitions = transitions + 1
        tick = tick + 1

    checksum: int = (transitions * 1009 + rejected * 37 + admitted * 13) % 16777213
    u2: int = 0
    while u2 < num_upstreams:
        checksum = (checksum * 17 + cb_state[u2] * 7 + err_sum[u2] + cooldown[u2]) % 16777213
        u2 = u2 + 1
    return checksum
