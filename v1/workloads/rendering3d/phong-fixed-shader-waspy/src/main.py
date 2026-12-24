def isqrt(n: int) -> int:
    if n <= 0:
        return 0
    x: int = n
    y: int = (x + 1) // 2
    while y < x:
        x = y
        y = (x + n // x) // 2
    return x

NX_ARR: list[int] = [0] * 256
NY_ARR: list[int] = [0] * 256
NZ_ARR: list[int] = [0] * 256
LX: list[int] = [148, -120]
LY: list[int] = [148, 160]
LZ: list[int] = [148, 160]
HX: list[int] = [0] * 2
HY: list[int] = [0] * 2
HZ: list[int] = [0] * 2

def benchmark() -> int:
    # 256 synthetic fragments shaded with Lambertian diffuse + Blinn-Phong specular
    # Fixed-point unit vectors scaled by 256
    n_frags: int = 256
    nx_arr: list[int] = NX_ARR
    ny_arr: list[int] = NY_ARR
    nz_arr: list[int] = NZ_ARR
    seed: int = 5055
    i: int = 0
    while i < n_frags:
        seed = (seed * 25173 + 13849) & 0xFFFF
        x: int = (seed & 255) - 128
        seed = (seed * 25173 + 13849) & 0xFFFF
        y: int = (seed & 255) - 128
        z: int = 128 + ((seed >> 8) & 127)
        length: int = isqrt(x * x + y * y + z * z)
        if length == 0:
            length = 1
        nx_arr[i] = (x * 256) // length
        ny_arr[i] = (y * 256) // length
        nz_arr[i] = (z * 256) // length
        i += 1
    # View vector V=(0,0,256), Light 1 L1=(148,148,148), Light 2 L2=(-120,160,160)
    lx: list[int] = LX
    ly: list[int] = LY
    lz: list[int] = LZ
    # Precompute half-vectors H = normalize(L + V)
    hx: list[int] = HX
    hy: list[int] = HY
    hz: list[int] = HZ
    l: int = 0
    while l < 2:
        sx: int = lx[l]
        sy: int = ly[l]
        sz: int = lz[l] + 256
        hl: int = isqrt(sx * sx + sy * sy + sz * sz)
        hx[l] = (sx * 256) // hl
        hy[l] = (sy * 256) // hl
        hz[l] = (sz * 256) // hl
        l += 1
    digest: int = 0
    i = 0
    while i < n_frags:
        nx: int = nx_arr[i]
        ny: int = ny_arr[i]
        nz: int = nz_arr[i]
        total_light: int = 32  # ambient
        l = 0
        while l < 2:
            diff: int = (nx * lx[l] + ny * ly[l] + nz * lz[l]) >> 8
            if diff > 0:
                total_light += (diff * 180) >> 8
                ndoth: int = (nx * hx[l] + ny * hy[l] + nz * hz[l]) >> 8
                if ndoth > 0:
                    # Blinn-Phong shininess = 8 via repeated squaring
                    s2: int = (ndoth * ndoth) >> 8
                    s4: int = (s2 * s2) >> 8
                    s8: int = (s4 * s4) >> 8
                    total_light += (s8 * 140) >> 8
            l += 1
        if total_light > 255:
            total_light = 255
        digest = (digest * 29 + total_light) % 16777213
        i += 1
    return digest
