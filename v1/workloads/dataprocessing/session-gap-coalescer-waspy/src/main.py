STARTS: list[int] = [0] * 96
ENDS: list[int] = [0] * 96
OUT_S: list[int] = [0] * 96
OUT_E: list[int] = [0] * 96


def benchmark() -> int:
    # Merge sorted user activity intervals separated by < timeout into contiguous sessions
    n: int = 96
    starts: list[int] = STARTS
    ends: list[int] = ENDS
    out_s: list[int] = OUT_S
    out_e: list[int] = OUT_E
    timeout: int = 30
    checksum: int = 0
    user: int = 0
    while user < 96:
        seed: int = 7103 + user * 3191
        t: int = 100
        i: int = 0
        while i < n:
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            gap: int = (seed >> 8) & 63
            dur: int = 5 + ((seed >> 11) & 31)
            t = t + gap
            starts[i] = t
            ends[i] = t + dur
            i = i + 1
        # Coalesce overlapping or within-timeout intervals
        m: int = 0
        cur_s: int = starts[0]
        cur_e: int = ends[0]
        i = 1
        while i < n:
            if starts[i] <= cur_e + timeout:
                if ends[i] > cur_e:
                    cur_e = ends[i]
            else:
                out_s[m] = cur_s
                out_e[m] = cur_e
                m = m + 1
                cur_s = starts[i]
                cur_e = ends[i]
            i = i + 1
        out_s[m] = cur_s
        out_e[m] = cur_e
        m = m + 1
        tot_dur: int = 0
        i = 0
        while i < m:
            tot_dur = tot_dur + (out_e[i] - out_s[i])
            i = i + 1
        checksum = (checksum * 31 + m * 101 + tot_dur + (out_s[m - 1] & 0xFF)) % 16777213
        user = user + 1
    return checksum & 0x7FFFFFFF
