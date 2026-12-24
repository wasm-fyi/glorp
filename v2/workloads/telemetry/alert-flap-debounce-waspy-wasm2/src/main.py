def benchmark() -> int:
    n_ch: int = 64
    active: list[int] = [0] * n_ch
    breach_streak: list[int] = [0] * n_ch
    ok_streak: list[int] = [0] * n_ch
    cooldown: list[int] = [0] * n_ch
    fire_count: list[int] = [0] * n_ch

    high_thresh: int = 750
    low_thresh: int = 600
    seed: int = 31991
    suppressed: int = 0

    tick: int = 0
    while tick < 160:
        ch: int = 0
        while ch < n_ch:
            seed = (seed * 1483 + 23117) & 0x7FFF
            wave: int = ((tick + ch * 3) & 31) * 20
            reading: int = 350 + wave + (seed & 255)

            if cooldown[ch] > 0:
                cooldown[ch] = cooldown[ch] - 1

            if active[ch] == 0:
                if reading >= high_thresh:
                    breach_streak[ch] = breach_streak[ch] + 1
                    if breach_streak[ch] >= 3:
                        if cooldown[ch] == 0:
                            active[ch] = 1
                            fire_count[ch] = fire_count[ch] + 1
                            ok_streak[ch] = 0
                        else:
                            suppressed = suppressed + 1
                else:
                    breach_streak[ch] = 0
            else:
                if reading <= low_thresh:
                    ok_streak[ch] = ok_streak[ch] + 1
                    if ok_streak[ch] >= 4:
                        active[ch] = 0
                        breach_streak[ch] = 0
                        cooldown[ch] = 6
                else:
                    ok_streak[ch] = 0
            ch = ch + 1
        tick = tick + 1

    checksum: int = suppressed * 19
    ch = 0
    while ch < n_ch:
        checksum = (checksum * 29 + fire_count[ch] * 7 + active[ch]) % 16777213
        ch = ch + 1
    return checksum
