def quantize_4level(val: int) -> int:
    if val < 43:
        return 0
    if val < 128:
        return 85
    if val < 213:
        return 170
    return 255

def benchmark() -> int:
    w: int = 64
    h: int = 64
    # Two-row rolling error buffer for streaming 64x64 Floyd-Steinberg diffusion
    curr_err: list[int] = [0] * w
    next_err: list[int] = [0] * w
    checksum: int = 0
    y: int = 0
    while y < h:
        x: int = 0
        while x < w:
            gx: int = (x * 255) // (w - 1)
            gy: int = (y * 255) // (h - 1)
            base: int = ((gx * 3 + gy * 2) // 5) << 4
            val_fp: int = base + curr_err[x]
            old_val: int = (val_fp + 8) >> 4
            if old_val < 0:
                old_val = 0
            elif old_val > 255:
                old_val = 255
            new_val: int = quantize_4level(old_val)
            err: int = val_fp - (new_val << 4)
            if x + 1 < w:
                curr_err[x + 1] = curr_err[x + 1] + ((err * 7) // 16)
            if y + 1 < h:
                if x > 0:
                    next_err[x - 1] = next_err[x - 1] + ((err * 3) // 16)
                next_err[x] = next_err[x] + ((err * 5) // 16)
                if x + 1 < w:
                    next_err[x + 1] = next_err[x + 1] + (err // 16)
            checksum = (checksum * 17 + new_val + x + y) % 16777213
            x += 1
        x = 0
        while x < w:
            curr_err[x] = next_err[x]
            next_err[x] = 0
            x += 1
        y += 1
    return checksum
