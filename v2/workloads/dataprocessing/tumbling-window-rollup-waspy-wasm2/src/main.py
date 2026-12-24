def benchmark() -> int:
    # 32 fixed tumbling windows of width 100ms, aggregating out-of-order events
    nwin: int = 32
    w_min: list[int] = [0] * nwin
    w_max: list[int] = [0] * nwin
    w_sum: list[int] = [0] * nwin
    w_cnt: list[int] = [0] * nwin
    checksum: int = 0
    batch: int = 0
    while batch < 48:
        i: int = 0
        while i < nwin:
            w_min[i] = 1000000
            w_max[i] = -1000000
            w_sum[i] = 0
            w_cnt[i] = 0
            i = i + 1
        seed: int = 3517 + batch * 8209
        ev: int = 0
        while ev < 512:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            # Base monotonic timestamp + out-of-order jitter in [-180, +180]
            jitter: int = ((seed >> 8) % 361) - 180
            ts: int = ev * 6 + jitter
            if ts < 0:
                ts = 0
            wid: int = (ts // 100) & 31
            val: int = ((seed >> 8) & 1023) - 256
            if val < w_min[wid]:
                w_min[wid] = val
            if val > w_max[wid]:
                w_max[wid] = val
            w_sum[wid] = w_sum[wid] + val
            w_cnt[wid] = w_cnt[wid] + 1
            ev = ev + 1
        i = 0
        while i < nwin:
            if w_cnt[i] > 0:
                span: int = w_max[i] - w_min[i]
                checksum = (checksum * 23 + span + w_cnt[i] * 7 + (w_sum[i] & 0xFFFF)) % 16777213
            i = i + 1
        batch = batch + 1
    return checksum & 0x7FFFFFFF
