def benchmark() -> int:
    # Base sieve for odd primes up to 255
    small_flags: list[int] = [0] * 128
    primes: list[int] = [0] * 64
    n_primes: int = 0
    i: int = 1
    while i < 128:
        if small_flags[i] == 0:
            p: int = 2 * i + 1
            primes[n_primes] = p
            n_primes = n_primes + 1
            m: int = (p * p) >> 1
            while m < 128:
                small_flags[m] = 1
                m = m + p
        i = i + 1

    # Segmented odd-only sieve up to 65536 using 128 words * 30 bits = 3840 odds/segment
    seg_words: int = 128
    seg_bits: int = seg_words * 30
    seg: list[int] = [0] * seg_words
    limit_odd: int = 32768
    prime_count: int = 1
    prev_prime: int = 2
    gap_hash: int = 0

    seg_lo: int = 1
    while seg_lo < limit_odd:
        seg_hi: int = seg_lo + seg_bits
        if seg_hi > limit_odd:
            seg_hi = limit_odd
        w: int = 0
        while w < seg_words:
            seg[w] = 0
            w = w + 1

        pi: int = 0
        while pi < n_primes:
            p2: int = primes[pi]
            start_idx: int = (p2 * p2) >> 1
            if start_idx < seg_lo:
                rem: int = (seg_lo - start_idx) % p2
                if rem == 0:
                    start_idx = seg_lo
                else:
                    start_idx = seg_lo + (p2 - rem)
            idx: int = start_idx
            while idx < seg_hi:
                off: int = idx - seg_lo
                seg[off // 30] = seg[off // 30] | (1 << (off % 30))
                idx = idx + p2
            pi = pi + 1

        idx = seg_lo
        while idx < seg_hi:
            off2: int = idx - seg_lo
            if (seg[off2 // 30] & (1 << (off2 % 30))) == 0:
                val: int = 2 * idx + 1
                gap: int = val - prev_prime
                prev_prime = val
                prime_count = prime_count + 1
                gap_hash = (gap_hash * 31 + gap) % 16777213
            idx = idx + 1
        seg_lo = seg_hi

    return (gap_hash + prime_count * 97) % 16777213
