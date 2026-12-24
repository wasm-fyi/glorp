EMIT0: list[int] = [-12, -16, -16, -12]
EMIT1: list[int] = [-20, -9, -9, -20]
OBS: list[int] = [0] * 160
BACK: list[int] = [0] * 320
PATH: list[int] = [0] * 160


def benchmark() -> int:
    # 2-state HMM: state 0 = background, state 1 = CpG island
    # Log-scaled integer emission scores for A,C,G,T
    emit0: list[int] = EMIT0
    emit1: list[int] = EMIT1
    n: int = 160
    obs: list[int] = OBS
    back: list[int] = BACK
    path: list[int] = PATH
    checksum: int = 0
    seq_idx: int = 0
    while seq_idx < 32:
        seed: int = 5051 + seq_idx * 8191
        i: int = 0
        while i < n:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            r: int = (seed >> 8) & 15
            # Inject synthetic CpG-rich islands in middle stretches
            if (i >= 32 and i < 64) or (i >= 104 and i < 132):
                if r < 11:
                    obs[i] = 1 + (r & 1)
                else:
                    obs[i] = (r & 1) * 3
            else:
                obs[i] = r & 3
            i = i + 1
        dp0: int = emit0[obs[0]] - 3
        dp1: int = emit1[obs[0]] - 12
        back[0] = 0
        back[1] = 1
        i = 1
        while i < n:
            b: int = obs[i]
            # Transitions: 0->0 (-2), 1->0 (-14), 0->1 (-18), 1->1 (-3)
            s00: int = dp0 - 2
            s10: int = dp1 - 14
            ndp0: int = s00
            bt0: int = 0
            if s10 > ndp0:
                ndp0 = s10
                bt0 = 1
            ndp0 = ndp0 + emit0[b]
            s01: int = dp0 - 18
            s11: int = dp1 - 3
            ndp1: int = s01
            bt1: int = 0
            if s11 > ndp1:
                ndp1 = s11
                bt1 = 1
            ndp1 = ndp1 + emit1[b]
            dp0 = ndp0
            dp1 = ndp1
            back[i * 2] = bt0
            back[i * 2 + 1] = bt1
            i = i + 1
        st: int = 0
        if dp1 > dp0:
            st = 1
        i = n - 1
        island_cnt: int = 0
        while i >= 0:
            path[i] = st
            island_cnt = island_cnt + st
            st = back[i * 2 + st]
            i = i - 1
        checksum = (checksum * 31 + island_cnt * 19 + path[48] + path[112] + (dp0 & 0xFF)) % 16777213
        seq_idx = seq_idx + 1
    return checksum & 0x7FFFFFFF
