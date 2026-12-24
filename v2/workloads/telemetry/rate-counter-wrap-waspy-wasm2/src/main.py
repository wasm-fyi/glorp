def unwrap_delta16(prev_val: int, curr_val: int) -> int:
    if curr_val >= prev_val:
        return curr_val - prev_val
    return (65536 - prev_val) + curr_val


def benchmark() -> int:
    n_if: int = 32
    raw_cnt: list[int] = [0] * n_if
    prev_cnt: list[int] = [0] * n_if
    total_acc: list[int] = [0] * n_if
    peak_rate: list[int] = [0] * n_if

    i: int = 0
    while i < n_if:
        raw_cnt[i] = (i * 1973) & 65535
        prev_cnt[i] = raw_cnt[i]
        total_acc[i] = 0
        peak_rate[i] = 0
        i = i + 1

    seed: int = 47293
    wraps: int = 0
    checksum: int = 0
    interval: int = 0
    while interval < 128:
        dt: int = 4 + (interval & 3)
        ch: int = 0
        while ch < n_if:
            seed = (seed * 1559 + 16381) & 0x7FFF
            inc: int = 800 + (seed & 4095)
            nxt_val: int = (raw_cnt[ch] + inc) & 65535
            if nxt_val < raw_cnt[ch]:
                wraps = wraps + 1
            raw_cnt[ch] = nxt_val

            delta: int = unwrap_delta16(prev_cnt[ch], raw_cnt[ch])
            prev_cnt[ch] = raw_cnt[ch]
            rate: int = delta // dt
            total_acc[ch] = (total_acc[ch] + delta) % 16777213
            if rate > peak_rate[ch]:
                peak_rate[ch] = rate
            ch = ch + 1
        interval = interval + 1

    ch = 0
    while ch < n_if:
        checksum = (checksum * 31 + total_acc[ch] + peak_rate[ch]) % 16777213
        ch = ch + 1
    return (checksum + wraps * 13) % 16777213
