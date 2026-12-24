def synth_pixel(r: int, c: int) -> int:
    # Deterministic synthetic 64x64 8-bit image with edges and texture
    v: int = ((r * 5 + c * 3) ^ ((r & 7) * 29)) & 255
    if r >= 16 and r < 48 and c >= 16 and c < 48:
        v = (v + 96) & 255
    return v


RING: list[int] = [0] * 320
ROW_IN: list[int] = [0] * 64
COL_SUM: list[int] = [0] * 64


def benchmark() -> int:
    # Streaming separable 5x5 sliding-window box blur on a full 64x64 8-bit image
    # Uses a 5-row circular buffer of horizontal-blurred rows (320 ints) + 2 row arrays (128 ints)
    w: int = 64
    h: int = 64
    ring: list[int] = RING
    row_in: list[int] = ROW_IN
    col_sum: list[int] = COL_SUM
    z: int = 0
    while z < w:
        col_sum[z] = 0
        z = z + 1

    checksum: int = 0
    r: int = 0
    while r < h:
        # Generate row r
        c: int = 0
        while c < w:
            row_in[c] = synth_pixel(r, c)
            c = c + 1

        # Horizontal O(1) sliding-window sum (radius 2, width 5) with clamped borders
        slot: int = (r % 5) * w
        hsum: int = row_in[0] * 3 + row_in[1] + row_in[2]
        c = 0
        while c < w:
            h_avg: int = hsum // 5
            old_v: int = ring[slot + c]
            ring[slot + c] = h_avg

            # Update vertical sliding-window column sum
            if r < 5:
                col_sum[c] = col_sum[c] + h_avg
            else:
                col_sum[c] = col_sum[c] - old_v + h_avg

            # Slide horizontal window by 1 pixel
            out_idx: int = c - 2
            if out_idx < 0:
                out_idx = 0
            in_idx: int = c + 3
            if in_idx >= w:
                in_idx = w - 1
            hsum = hsum - row_in[out_idx] + row_in[in_idx]
            c = c + 1

        # Emit blurred output row once vertical window has 5 rows
        if r >= 4:
            c = 0
            while c < w:
                out_px: int = col_sum[c] // 5
                checksum = (checksum * 17 + out_px) % 16777213
                c = c + 1
        r = r + 1

    return checksum
