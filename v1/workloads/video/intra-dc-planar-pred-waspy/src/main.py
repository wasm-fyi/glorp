def abs_i(x: int) -> int:
    return x if x >= 0 else -x


def benchmark() -> int:
    blk: list[int] = [0] * 64
    top: list[int] = [0] * 9
    left: list[int] = [0] * 9

    seed: int = 23459
    checksum: int = 0
    mb: int = 0
    while mb < 128:
        i: int = 0
        while i < 9:
            seed = (seed * 1439 + 17863) & 0x7FFF
            top[i] = 40 + (seed & 127)
            seed = (seed * 1439 + 17863) & 0x7FFF
            left[i] = 40 + (seed & 127)
            i = i + 1

        # Generate synthetic 8x8 block with directional gradient + noise
        mode_hint: int = mb & 3
        y: int = 0
        while y < 8:
            x: int = 0
            while x < 8:
                seed = (seed * 1439 + 17863) & 0x7FFF
                noise: int = (seed & 15) - 8
                if mode_hint == 0:
                    val: int = ((top[x] + left[y]) >> 1) + noise
                elif mode_hint == 1:
                    val = left[y] + noise
                elif mode_hint == 2:
                    val = top[x] + noise
                else:
                    val = ((top[x] * (7 - y) + left[y] * (7 - x)) >> 4) + 60 + noise
                blk[y * 8 + x] = val & 255
                x = x + 1
            y = y + 1

        # DC prediction
        dc_sum: int = 8
        i = 0
        while i < 8:
            dc_sum = dc_sum + top[i] + left[i]
            i = i + 1
        dc: int = dc_sum >> 4

        sad_dc: int = 0
        sad_h: int = 0
        sad_v: int = 0
        sad_p: int = 0
        y = 0
        while y < 8:
            x = 0
            while x < 8:
                cur: int = blk[y * 8 + x]
                sad_dc = sad_dc + abs_i(cur - dc)
                sad_h = sad_h + abs_i(cur - left[y])
                sad_v = sad_v + abs_i(cur - top[x])
                ph: int = (7 - x) * left[y] + (x + 1) * top[8]
                pv: int = (7 - y) * top[x] + (y + 1) * left[8]
                planar: int = (ph + pv + 8) >> 4
                sad_p = sad_p + abs_i(cur - planar)
                x = x + 1
            y = y + 1

        best_sad: int = sad_dc
        best_mode: int = 0
        if sad_h < best_sad:
            best_sad = sad_h
            best_mode = 1
        if sad_v < best_sad:
            best_sad = sad_v
            best_mode = 2
        if sad_p < best_sad:
            best_sad = sad_p
            best_mode = 3

        checksum = (checksum * 31 + best_sad * 4 + best_mode) % 16777213
        mb = mb + 1

    return checksum
