POS_SPARSE: list[int] = [0] * 96
VEL_SPARSE: list[int] = [0] * 96
POS_ENT: list[int] = [0] * 64
PX: list[int] = [0] * 64
PY: list[int] = [0] * 64
VX: list[int] = [0] * 64
VY: list[int] = [0] * 64


def benchmark() -> int:
    # Sparse-set ECS join over Position (px, py) and Velocity (vx, vy)
    max_ent: int = 96
    pos_sparse: list[int] = POS_SPARSE
    vel_sparse: list[int] = VEL_SPARSE
    pos_ent: list[int] = POS_ENT
    px: list[int] = PX
    py: list[int] = PY
    vx: list[int] = VX
    vy: list[int] = VY
    checksum: int = 0
    world: int = 0
    while world < 32:
        i: int = 0
        while i < max_ent:
            pos_sparse[i] = -1
            vel_sparse[i] = -1
            i = i + 1
        seed: int = 4127 + world * 9011
        pos_cnt: int = 0
        vel_cnt: int = 0
        e: int = 0
        while e < max_ent:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            if ((seed >> 8) & 3) != 0 and pos_cnt < 64:
                pos_sparse[e] = pos_cnt
                pos_ent[pos_cnt] = e
                px[pos_cnt] = ((seed >> 8) & 255) - 128
                py[pos_cnt] = ((seed >> 6) & 255) - 128
                pos_cnt = pos_cnt + 1
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            if ((seed >> 8) & 3) != 0 and vel_cnt < 64:
                vel_sparse[e] = vel_cnt
                vx[vel_cnt] = ((seed >> 4) & 15) - 7
                vy[vel_cnt] = ((seed >> 11) & 15) - 7
                vel_cnt = vel_cnt + 1
            e = e + 1
        # Multi-tick integration joining dense position list against velocity sparse set
        tick: int = 0
        while tick < 64:
            i = 0
            while i < pos_cnt:
                ent: int = pos_ent[i]
                vi: int = vel_sparse[ent]
                if vi != -1:
                    nx: int = px[i] + vx[vi]
                    ny: int = py[i] + vy[vi]
                    if nx > 512 or nx < -512:
                        vx[vi] = -vx[vi]
                        nx = px[i] + vx[vi]
                    if ny > 512 or ny < -512:
                        vy[vi] = -vy[vi]
                        ny = py[i] + vy[vi]
                    px[i] = nx
                    py[i] = ny
                i = i + 1
            tick = tick + 1
        i = 0
        while i < pos_cnt:
            checksum = (checksum * 19 + (px[i] + 1024) + (py[i] + 1024) * 3) % 16777213
            i = i + 1
        world = world + 1
    return checksum & 0x7FFFFFFF
