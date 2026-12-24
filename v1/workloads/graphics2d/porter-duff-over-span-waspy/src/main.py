def benchmark() -> int:
    # 64-pixel RGBA8 scanline buffer (premultiplied channels)
    w: int = 64
    dst_r: list[int] = [0] * 64
    dst_g: list[int] = [0] * 64
    dst_b: list[int] = [0] * 64
    dst_a: list[int] = [0] * 64

    rng: int = 112233
    checksum: int = 0

    # Composite 16 scanlines, each with 24 overlapping premultiplied spans
    row: int = 0
    while row < 16:
        x: int = 0
        while x < w:
            dst_r[x] = 16
            dst_g[x] = 24
            dst_b[x] = 32
            dst_a[x] = 255
            x = x + 1

        sp: int = 0
        while sp < 24:
            rng = (rng * 1597 + 51749) & 1048575
            x0: int = (rng >> 6) & 63
            span_len: int = 4 + ((rng >> 12) & 31)
            x1: int = x0 + span_len
            if x1 > w:
                x1 = w
            sa: int = 32 + ((rng >> 2) & 191)  # 32..223
            # Premultiplied source RGB <= sa
            sr: int = (((rng >> 4) & 255) * sa + 127) // 255
            sg: int = (((rng >> 8) & 255) * sa + 127) // 255
            sb: int = (((rng >> 12) & 255) * sa + 127) // 255
            inv_a: int = 255 - sa

            x = x0
            while x < x1:
                nr: int = sr + ((dst_r[x] * inv_a + 127) // 255)
                ng: int = sg + ((dst_g[x] * inv_a + 127) // 255)
                nb: int = sb + ((dst_b[x] * inv_a + 127) // 255)
                na: int = sa + ((dst_a[x] * inv_a + 127) // 255)
                dst_r[x] = 255 if nr > 255 else nr
                dst_g[x] = 255 if ng > 255 else ng
                dst_b[x] = 255 if nb > 255 else nb
                dst_a[x] = 255 if na > 255 else na
                x = x + 1
            sp = sp + 1

        x = 0
        while x < w:
            px_hash: int = dst_r[x] + (dst_g[x] << 2) + (dst_b[x] << 4) + dst_a[x]
            checksum = (checksum * 19 + px_hash) % 16777213
            x = x + 1
        row = row + 1

    return checksum
