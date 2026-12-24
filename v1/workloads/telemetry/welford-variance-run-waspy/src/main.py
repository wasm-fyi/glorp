def benchmark() -> int:
    # Online fixed-point Welford mean & variance across 32 sensor batches
    # Values scaled by 16 (Q4) to keep intermediate squares safely inside i32
    batch_means: list[int] = [0] * 32
    batch_vars: list[int] = [0] * 32

    seed: int = 27457
    b: int = 0
    while b < 32:
        mean_q4: int = 0
        m2_q4: int = 0
        offset: int = 2000 + b * 17
        n: int = 1
        while n <= 128:
            seed = (seed * 1409 + 18313) & 0x7FFF
            sample: int = offset + ((seed & 63) - 32)
            x_q4: int = sample << 4
            delta: int = x_q4 - mean_q4
            mean_q4 = mean_q4 + (delta // n)
            delta2: int = x_q4 - mean_q4
            # Scale down before multiplying to prevent 32-bit overflow
            m2_q4 = m2_q4 + ((delta * delta2) >> 8)
            n = n + 1
        batch_means[b] = mean_q4 >> 4
        batch_vars[b] = m2_q4 // 127
        b = b + 1

    checksum: int = 0
    i: int = 0
    while i < 32:
        checksum = (checksum * 37 + batch_means[i] + batch_vars[i]) % 16777213
        i = i + 1
    return checksum
