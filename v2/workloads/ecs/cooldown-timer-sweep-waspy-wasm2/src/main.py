STATE: list[int] = [0] * 96
TIMER: list[int] = [0] * 96
BASE_CD: list[int] = [0] * 96
CHARGES: list[int] = [0] * 96


def benchmark() -> int:
    # 96 ability cooldown components: states 0=READY, 1=CASTING, 2=COOLDOWN, 3=BUFFED
    n: int = 96
    state: list[int] = STATE
    timer: list[int] = TIMER
    base_cd: list[int] = BASE_CD
    charges: list[int] = CHARGES
    checksum: int = 0
    seed: int = 5381
    i: int = 0
    while i < n:
        seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
        state[i] = (seed >> 8) & 3
        base_cd[i] = 4 + ((seed >> 10) & 15)
        timer[i] = (seed >> 6) & 7
        charges[i] = 1 + ((seed >> 6) & 3)
        i = i + 1
    tick: int = 0
    while tick < 240:
        transitions: int = 0
        ready_cnt: int = 0
        dt: int = 1 + (tick & 1)
        i = 0
        while i < n:
            st: int = state[i]
            if st == 0:
                ready_cnt = ready_cnt + 1
                if ((tick + i * 7) % 11) == 0 and charges[i] > 0:
                    state[i] = 1
                    timer[i] = 3
                    charges[i] = charges[i] - 1
                    transitions = transitions + 1
            else:
                t: int = timer[i] - dt
                if t <= 0:
                    transitions = transitions + 1
                    if st == 1:
                        state[i] = 3
                        timer[i] = 5
                    elif st == 3:
                        state[i] = 2
                        timer[i] = base_cd[i]
                    else:
                        state[i] = 0
                        timer[i] = 0
                        if charges[i] < 3:
                            charges[i] = charges[i] + 1
                else:
                    timer[i] = t
            i = i + 1
        checksum = (checksum * 19 + transitions * 13 + ready_cnt) % 16777213
        tick = tick + 1
    return checksum & 0x7FFFFFFF
