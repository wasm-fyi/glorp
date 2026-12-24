def box_sum(ii: list[int], stride: int, r0: int, c0: int, r1: int, c1: int) -> int:
    a: int = ii[r0 * stride + c0]
    b: int = ii[r0 * stride + c1]
    c: int = ii[r1 * stride + c0]
    d: int = ii[r1 * stride + c1]
    return d - b - c + a

II_BUF: list[int] = [0] * 441


def benchmark() -> int:
    h: int = 20
    w: int = 20
    stride: int = w + 1
    ii: list[int] = II_BUF
    seed: int = 4242
    total: int = 0
    frame: int = 0
    while frame < 4:
        r: int = 0
        while r < h:
            row_acc: int = 0
            c: int = 0
            while c < w:
                seed = (seed * 25173 + 13849) & 0xFFFF
                pix: int = ((r * 5 + c * 3 + frame * 7) & 127) + (seed >> 4)
                row_acc += pix
                ii[(r + 1) * stride + (c + 1)] = ii[r * stride + (c + 1)] + row_acc
                c += 1
            r += 1
        scale: int = 4
        while scale <= 12:
            half: int = scale // 2
            y: int = 0
            while y + scale <= h:
                x: int = 0
                while x + scale <= w:
                    left: int = box_sum(ii, stride, y, x, y + scale, x + half)
                    right: int = box_sum(ii, stride, y, x + half, y + scale, x + scale)
                    top: int = box_sum(ii, stride, y, x, y + half, x + scale)
                    bot: int = box_sum(ii, stride, y + half, x, y + scale, x + scale)
                    dh: int = left - right
                    if dh < 0:
                        dh = -dh
                    dv: int = top - bot
                    if dv < 0:
                        dv = -dv
                    total = (total + dh + dv) % 16777213
                    x += 2
                y += 2
            scale += 4
        frame += 1
    return total
