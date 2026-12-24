def hdr_bucket_index(val: int) -> int:
    # 16 logarithmic magnitude groups x 8 linear sub-buckets = 128 buckets
    if val < 8:
        return val
    v: int = val
    msb: int = 0
    while v >= 16:
        v = v >> 1
        msb = msb + 1
    group: int = msb + 1
    if group > 15:
        return 127
    sub: int = (val >> msb) & 7
    return (group << 3) | sub


def bucket_value(idx: int) -> int:
    if idx < 8:
        return idx
    group: int = idx >> 3
    sub: int = idx & 7
    return (8 + sub) << (group - 1)


def percentile_val(buckets: list[int], total: int, pct: int) -> int:
    target: int = (total * pct) // 100
    acc: int = 0
    i: int = 0
    while i < 128:
        acc = acc + buckets[i]
        if acc >= target:
            return bucket_value(i)
        i = i + 1
    return bucket_value(127)


def benchmark() -> int:
    buckets: list[int] = [0] * 128
    seed: int = 19381
    checksum: int = 0

    window: int = 0
    while window < 16:
        i: int = 0
        while i < 128:
            buckets[i] = 0
            i = i + 1

        n_samples: int = 512
        s: int = 0
        while s < n_samples:
            seed = (seed * 1723 + 13109) & 0x7FFF
            r: int = seed & 1023
            if r < 700:
                lat: int = 10 + (seed & 63)
            elif r < 950:
                lat = 80 + (seed & 255)
            else:
                lat = 500 + (seed & 4095)
            idx: int = hdr_bucket_index(lat)
            buckets[idx] = buckets[idx] + 1
            s = s + 1

        p50: int = percentile_val(buckets, n_samples, 50)
        p95: int = percentile_val(buckets, n_samples, 95)
        p99: int = percentile_val(buckets, n_samples, 99)
        checksum = (checksum * 31 + p50 + p95 * 3 + p99 * 7) % 16777213
        window = window + 1

    return checksum
