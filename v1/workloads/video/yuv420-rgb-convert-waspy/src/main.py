def clamp255(v: int) -> int:
    if v < 0:
        return 0
    if v > 255:
        return 255
    return v


def benchmark() -> int:
    # 8x8 luma (Y) + 4x4 chroma (U, V) 4:2:0 planar block -> packed RGB8
    y_plane: list[int] = [0] * 64
    u_plane: list[int] = [0] * 16
    v_plane: list[int] = [0] * 16
    rgb_out: list[int] = [0] * 64

    seed: int = 40933
    checksum: int = 0
    blk: int = 0
    while blk < 128:
        i: int = 0
        while i < 64:
            seed = (seed * 1361 + 21013) & 0x7FFF
            y_plane[i] = 16 + (seed % 220)
            i = i + 1
        i = 0
        while i < 16:
            seed = (seed * 1361 + 21013) & 0x7FFF
            u_plane[i] = 16 + (seed % 224)
            seed = (seed * 1361 + 21013) & 0x7FFF
            v_plane[i] = 16 + (seed % 224)
            i = i + 1

        y: int = 0
        while y < 8:
            cy: int = y >> 1
            x: int = 0
            while x < 8:
                cx: int = x >> 1
                yv: int = y_plane[y * 8 + x] - 16
                uv: int = u_plane[cy * 4 + cx] - 128
                vv: int = v_plane[cy * 4 + cx] - 128
                c298: int = 298 * yv + 128
                r: int = clamp255((c298 + 409 * vv) >> 8)
                g: int = clamp255((c298 - 100 * uv - 208 * vv) >> 8)
                b: int = clamp255((c298 + 516 * uv) >> 8)
                rgb_out[y * 8 + x] = (r << 16) | (g << 8) | b
                x = x + 1
            y = y + 1

        i = 0
        while i < 64:
            px: int = rgb_out[i]
            checksum = (checksum * 31 + (px & 0xFFFF) + (px >> 16)) % 16777213
            i = i + 1
        blk = blk + 1

    return checksum
