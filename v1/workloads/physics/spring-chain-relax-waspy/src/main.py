def isqrt(n: int) -> int:
    if n <= 0:
        return 0
    x: int = n
    y: int = (x + 1) // 2
    while y < x:
        x = y
        y = (x + n // x) // 2
    return x

def benchmark() -> int:
    n: int = 32
    rest: int = 64
    px: list[int] = [0] * n
    py: list[int] = [0] * n
    ox: list[int] = [0] * n
    oy: list[int] = [0] * n
    i: int = 0
    while i < n:
        px[i] = i * rest
        py[i] = 0
        ox[i] = px[i]
        oy[i] = 0
        i += 1
    pin_right_x: int = (n - 1) * rest - 120
    step: int = 0
    while step < 24:
        # Verlet integration with gravity for interior nodes
        i = 1
        while i < n - 1:
            vx: int = px[i] - ox[i]
            vy: int = py[i] - oy[i]
            ox[i] = px[i]
            oy[i] = py[i]
            px[i] = px[i] + (vx * 15) // 16
            py[i] = py[i] + (vy * 15) // 16 + 6
            i += 1
        # Iterative distance constraint projection
        it: int = 0
        while it < 12:
            px[0] = 0
            py[0] = 0
            px[n - 1] = pin_right_x
            py[n - 1] = 0
            i = 0
            while i < n - 1:
                dx: int = px[i + 1] - px[i]
                dy: int = py[i + 1] - py[i]
                dist: int = isqrt(dx * dx + dy * dy)
                if dist > 0:
                    diff: int = dist - rest
                    cx: int = (dx * diff) // (2 * dist)
                    cy: int = (dy * diff) // (2 * dist)
                    if i > 0:
                        px[i] = px[i] + cx
                        py[i] = py[i] + cy
                    if i + 1 < n - 1:
                        px[i + 1] = px[i + 1] - cx
                        py[i + 1] = py[i + 1] - cy
                i += 1
            it += 1
        step += 1
    checksum: int = 0
    i = 0
    while i < n:
        checksum = (checksum * 23 + px[i] + py[i] + 4096) % 16777213
        i += 1
    return checksum
