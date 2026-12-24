def benchmark() -> int:
    # Multi-channel EWMA mean & variance tracker with residual z-score anomaly spikes
    nch: int = 16
    mean: list[int] = [0] * nch
    var: list[int] = [0] * nch
    spikes: list[int] = [0] * nch
    checksum: int = 0
    epoch: int = 0
    while epoch < 24:
        c: int = 0
        while c < nch:
            mean[c] = 1024 + c * 64
            var[c] = 4096
            spikes[c] = 0
            c = c + 1
        seed: int = 2713 + epoch * 6547
        t: int = 0
        while t < 160:
            c = 0
            while c < nch:
                seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
                noise: int = ((seed >> 8) & 127) - 64
                x: int = 1024 + c * 64 + noise
                # Inject synthetic anomaly spike
                if ((t * 17 + c * 7 + epoch) % 53) == 0:
                    x = x + 380
                diff: int = x - mean[c]
                adiff: int = diff
                if adiff < 0:
                    adiff = -adiff
                # Spike if diff^2 > 6 * var (equivalent to |z| > ~2.45)
                if diff * diff > var[c] * 6:
                    spikes[c] = spikes[c] + 1
                    checksum = (checksum * 17 + c * 31 + adiff) % 16777213
                # EWMA updates with alpha = 1/8
                mean[c] = mean[c] + (diff >> 3)
                d2: int = diff * diff
                var[c] = var[c] + ((d2 - var[c]) >> 3)
                if var[c] < 256:
                    var[c] = 256
                c = c + 1
            t = t + 1
        c = 0
        while c < nch:
            checksum = (checksum * 23 + spikes[c] * 13 + (mean[c] & 0xFFF)) % 16777213
            c = c + 1
        epoch = epoch + 1
    return checksum & 0x7FFFFFFF
