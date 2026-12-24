def synth_sample(t: int, period: int) -> int:
    phase: int = t % period
    half: int = period >> 1
    base: int = 0
    if phase < half:
        base = (phase * 512) // half - 256
    else:
        base = ((period - phase) * 512) // (period - half) - 256
    harm: int = ((t * 3) % period) * 64 // period - 32
    noise: int = (((t & 0xFFFF) * 25173 + 13849) >> 10) & 31
    return base + harm + noise - 16


def benchmark() -> int:
    frame_len: int = 128
    frame: list[int] = [0] * frame_len
    checksum: int = 0
    frame_idx: int = 0
    while frame_idx < 28:
        period: int = 14 + (frame_idx % 21)
        offset: int = frame_idx * 48
        i: int = 0
        while i < frame_len:
            frame[i] = synth_sample(offset + i, period)
            i = i + 1
        best_lag: int = 10
        best_score: int = -1000000000
        lag: int = 10
        while lag <= 44:
            corr: int = 0
            j: int = 0
            limit: int = frame_len - lag
            while j < limit:
                corr = corr + frame[j] * frame[j + lag]
                j = j + 1
            if corr > best_score:
                best_score = corr
                best_lag = lag
            lag = lag + 1
        checksum = (checksum * 37 + best_lag * 1009 + (best_score & 0xFFFF)) % 16777213
        frame_idx = frame_idx + 1
    return checksum & 0x7FFFFFFF
