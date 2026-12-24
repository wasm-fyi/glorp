def isqrt(n: int) -> int:
    if n <= 0:
        return 0
    x: int = n
    y: int = (x + 1) >> 1
    while y < x:
        x = y
        y = (x + n // x) >> 1
    return x


def sin_approx(ang: int) -> int:
    a: int = ang % 1024
    if a < 0:
        a = a + 1024
    sign: int = 1
    if a >= 512:
        a = a - 512
        sign = -1
    if a > 256:
        a = 512 - a
    val: int = (a * (512 - a)) >> 6
    return sign * val


def cos_approx(ang: int) -> int:
    return sin_approx(ang + 256)


def benchmark() -> int:
    n_wp: int = 64
    wx: list[int] = [0] * n_wp
    wy: list[int] = [0] * n_wp
    seed: int = 13579
    px: int = 0
    py: int = 0
    i: int = 0
    while i < n_wp:
        seed = (seed * 1103 + 25173) & 0x7FFF
        px = px + 40 + (seed & 31)
        py = py + ((seed >> 5) & 63) - 32
        wx[i] = px
        wy[i] = py
        i = i + 1

    rx: int = 0
    ry: int = 0
    heading: int = 0
    lookahead: int = 120
    wheelbase: int = 48
    wp_idx: int = 0
    checksum: int = 0
    step: int = 0
    while step < 240:
        while wp_idx < n_wp - 1:
            dx0: int = wx[wp_idx] - rx
            dy0: int = wy[wp_idx] - ry
            if dx0 * dx0 + dy0 * dy0 < lookahead * lookahead:
                wp_idx = wp_idx + 1
            else:
                break
        dx: int = wx[wp_idx] - rx
        dy: int = wy[wp_idx] - ry
        cs: int = cos_approx(heading)
        sn: int = sin_approx(heading)
        local_x: int = (cs * dx + sn * dy) >> 10
        local_y: int = (-sn * dx + cs * dy) >> 10
        ld_sq: int = local_x * local_x + local_y * local_y
        if ld_sq < 64:
            ld_sq = 64
        curv: int = (2048 * local_y) // ld_sq
        if curv > 256:
            curv = 256
        if curv < -256:
            curv = -256
        v_cmd: int = 16
        omega: int = (v_cmd * curv * wheelbase) >> 12
        heading = (heading + omega) & 1023
        rx = rx + ((v_cmd * cos_approx(heading)) >> 10)
        ry = ry + ((v_cmd * sin_approx(heading)) >> 10)
        term: int = (curv + 512) + (rx & 255) + (ry & 255)
        checksum = (checksum * 31 + term) % 16777213
        step = step + 1
    return checksum
