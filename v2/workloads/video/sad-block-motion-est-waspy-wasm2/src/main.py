REF: list[int] = [0] * 484
CUR: list[int] = [0] * 64


def benchmark() -> int:
    # 22x22 reference search window (supports +/-7 motion vectors around an 8x8 block)
    w: int = 22
    ref: list[int] = REF
    cur: list[int] = CUR

    seed: int = 58211
    checksum: int = 0
    mb: int = 0
    while mb < 12:
        # Synthesize textured reference window
        y: int = 0
        while y < w:
            x: int = 0
            while x < w:
                seed = (seed * 1493 + 11177) & 0x7FFF
                ref[y * w + x] = (x * 7 + y * 5 + (seed & 31)) & 255
                x = x + 1
            y = y + 1

        # Synthesize current 8x8 block shifted by a known motion vector + noise
        true_dx: int = (mb % 11) - 5
        true_dy: int = ((mb * 3) % 11) - 5
        by: int = 0
        while by < 8:
            bx: int = 0
            while bx < 8:
                seed = (seed * 1493 + 11177) & 0x7FFF
                base: int = ref[(7 + true_dy + by) * w + (7 + true_dx + bx)]
                cur[by * 8 + bx] = (base + (seed & 7) - 3) & 255
                bx = bx + 1
            by = by + 1

        best_sad: int = 1000000
        best_dx: int = 0
        best_dy: int = 0
        dy: int = -7
        while dy <= 7:
            dx: int = -7
            while dx <= 7:
                sad: int = 0
                ry: int = 0
                while ry < 8:
                    ref_row: int = (7 + dy + ry) * w + (7 + dx)
                    cur_row: int = ry * 8
                    rx: int = 0
                    while rx < 8:
                        diff: int = ref[ref_row + rx] - cur[cur_row + rx]
                        if diff < 0:
                            diff = -diff
                        sad = sad + diff
                        rx = rx + 1
                    ry = ry + 1
                if sad < best_sad:
                    best_sad = sad
                    best_dx = dx
                    best_dy = dy
                dx = dx + 1
            dy = dy + 1

        checksum = (checksum * 37 + best_sad + (best_dx + 7) * 16 + (best_dy + 7)) % 16777213
        mb = mb + 1

    return checksum
