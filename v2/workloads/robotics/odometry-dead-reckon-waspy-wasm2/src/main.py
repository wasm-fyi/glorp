def build_sin_lut() -> list[int]:
    lut: list[int] = [0] * 64
    i: int = 0
    while i < 64:
        q: int = i
        sign: int = 1
        if q >= 32:
            q = q - 32
            sign = -1
        if q > 16:
            q = 32 - q
        # Parabolic fixed-point sin scaled to 1024
        val: int = (q * (32 - q)) * 4
        lut[i] = sign * val
        i = i + 1
    return lut


def benchmark() -> int:
    sin_lut: list[int] = build_sin_lut()
    x_pos: int = 0
    y_pos: int = 0
    theta: int = 0
    wheel_base: int = 64
    seed: int = 42421
    checksum: int = 0

    tick: int = 0
    while tick < 1200:
        seed = (seed * 1797 + 12345) & 0x7FFF
        dl: int = (seed & 15) + 4
        seed = (seed * 1797 + 12345) & 0x7FFF
        dr: int = (seed & 15) + 4
        if (tick & 31) < 8:
            dr = dr + 5
        elif (tick & 31) > 23:
            dl = dl + 5

        ds: int = (dl + dr) >> 1
        dtheta: int = ((dr - dl) * 8) // wheel_base
        mid_theta: int = (theta + (dtheta >> 1)) & 63
        sn: int = sin_lut[mid_theta]
        cs: int = sin_lut[(mid_theta + 16) & 63]

        x_pos = x_pos + ((ds * cs) >> 6)
        y_pos = y_pos + ((ds * sn) >> 6)
        theta = (theta + dtheta) & 63

        if (tick & 7) == 0:
            ax: int = x_pos if x_pos >= 0 else -x_pos
            ay: int = y_pos if y_pos >= 0 else -y_pos
            checksum = (checksum * 33 + (ax & 4095) + (ay & 4095) + theta) % 16777213
        tick = tick + 1

    return checksum
