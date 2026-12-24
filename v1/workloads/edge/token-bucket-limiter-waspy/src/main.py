def benchmark() -> int:
    # Per-tenant token-bucket rate limiter (32 tenants) with burst refills & weighted requests
    nt: int = 32
    tokens: list[int] = [0] * nt
    cap: list[int] = [0] * nt
    rate: list[int] = [0] * nt
    last_ts: list[int] = [0] * nt
    admitted: list[int] = [0] * nt
    rejected: list[int] = [0] * nt
    checksum: int = 0
    window: int = 0
    while window < 24:
        i: int = 0
        while i < nt:
            cap[i] = 40 + (i & 7) * 15
            rate[i] = 3 + (i & 3) * 2
            tokens[i] = cap[i]
            last_ts[i] = 0
            admitted[i] = 0
            rejected[i] = 0
            i = i + 1
        seed: int = 3187 + window * 7919
        now: int = 0
        req: int = 0
        while req < 512:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            now = now + ((seed >> 6) & 3)
            tid: int = (seed >> 8) & 31
            cost: int = 4 + ((seed >> 10) & 31)
            elapsed: int = now - last_ts[tid]
            if elapsed > 0:
                refill: int = tokens[tid] + elapsed * rate[tid]
                if refill > cap[tid]:
                    refill = cap[tid]
                tokens[tid] = refill
                last_ts[tid] = now
            if tokens[tid] >= cost:
                tokens[tid] = tokens[tid] - cost
                admitted[tid] = admitted[tid] + 1
            else:
                rejected[tid] = rejected[tid] + 1
            req = req + 1
        i = 0
        while i < nt:
            checksum = (checksum * 29 + admitted[i] * 17 + rejected[i] * 5 + tokens[i]) % 16777213
            i = i + 1
        window = window + 1
    return checksum & 0x7FFFFFFF
