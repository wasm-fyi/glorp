def benchmark() -> int:
    # 6 frustum planes: ax + by + cz + d >= 0 (inside)
    pa: list[int] = [256, -256, 0, 0, 0, 0]
    pb: list[int] = [0, 0, 256, -256, 0, 0]
    pc: list[int] = [128, 128, 128, 128, 256, -256]
    pd: list[int] = [0, 0, 0, 0, -2560, 25600]
    batch_sz: int = 32
    bminx: list[int] = [0] * batch_sz
    bminy: list[int] = [0] * batch_sz
    bminz: list[int] = [0] * batch_sz
    bmaxx: list[int] = [0] * batch_sz
    bmaxy: list[int] = [0] * batch_sz
    bmaxz: list[int] = [0] * batch_sz
    seed: int = 7077
    visible: int = 0
    partial: int = 0
    digest: int = 0
    b_idx: int = 0
    while b_idx < 8:
        i: int = 0
        while i < batch_sz:
            obj_id: int = b_idx * batch_sz + i
            seed = (seed * 25173 + 13849) & 0xFFFF
            cx: int = ((seed & 511) - 256) * 2
            seed = (seed * 25173 + 13849) & 0xFFFF
            cy: int = ((seed & 511) - 256) * 2
            seed = (seed * 25173 + 13849) & 0xFFFF
            cz: int = (seed & 1023) - 100
            ext: int = 16 + (obj_id & 31)
            bminx[i] = cx - ext
            bmaxx[i] = cx + ext
            bminy[i] = cy - ext
            bmaxy[i] = cy + ext
            bminz[i] = cz - ext
            bmaxz[i] = cz + ext
            i += 1
        i = 0
        while i < batch_sz:
            outside: int = 0
            intersect: int = 0
            p: int = 0
            while p < 6:
                a: int = pa[p]
                b: int = pb[p]
                c: int = pc[p]
                d: int = pd[p]
                px: int = bmaxx[i]
                nx: int = bminx[i]
                if a < 0:
                    px = bminx[i]
                    nx = bmaxx[i]
                py: int = bmaxy[i]
                ny: int = bminy[i]
                if b < 0:
                    py = bminy[i]
                    ny = bmaxy[i]
                pz: int = bmaxz[i]
                nz: int = bminz[i]
                if c < 0:
                    pz = bminz[i]
                    nz = bmaxz[i]
                if a * px + b * py + c * pz + d < 0:
                    outside = 1
                    break
                if a * nx + b * ny + c * nz + d < 0:
                    intersect = 1
                p += 1
            if outside == 0:
                visible += 1
                if intersect == 1:
                    partial += 1
                digest = (digest * 19 + b_idx * batch_sz + i + intersect * 7) % 16777213
            i += 1
        b_idx += 1
    return (digest + visible * 131 + partial * 37) % 16777213
