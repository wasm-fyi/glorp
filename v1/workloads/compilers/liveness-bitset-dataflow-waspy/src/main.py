def benchmark() -> int:
    # 32 basic blocks, up to 2 successors per block, 24-bit register bitsets
    n: int = 32
    succ0: list[int] = [0] * n
    succ1: list[int] = [0] * n
    use_set: list[int] = [0] * n
    def_set: list[int] = [0] * n
    live_in: list[int] = [0] * n
    live_out: list[int] = [0] * n
    checksum: int = 0
    cfg_id: int = 0
    while cfg_id < 40:
        seed: int = 104729 + cfg_id * 7919
        i: int = 0
        while i < n:
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            use_set[i] = (seed >> 3) & 0xFFFFFF
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            def_set[i] = (seed >> 4) & 0x3FFFFF
            live_in[i] = 0
            live_out[i] = 0
            if i < n - 1:
                succ0[i] = i + 1
                seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
                tgt: int = (seed >> 8) % n
                if tgt == i:
                    tgt = i + 1
                succ1[i] = tgt
            else:
                succ0[i] = -1
                succ1[i] = -1
            i = i + 1
        changed: int = 1
        iters: int = 0
        while changed == 1 and iters < 32:
            changed = 0
            i = n - 1
            while i >= 0:
                out_b: int = 0
                s0: int = succ0[i]
                s1: int = succ1[i]
                if s0 >= 0:
                    out_b = out_b | live_in[s0]
                if s1 >= 0:
                    out_b = out_b | live_in[s1]
                in_b: int = use_set[i] | (out_b & (0xFFFFFF ^ def_set[i]))
                if out_b != live_out[i] or in_b != live_in[i]:
                    live_out[i] = out_b
                    live_in[i] = in_b
                    changed = 1
                i = i - 1
            iters = iters + 1
        i = 0
        while i < n:
            checksum = (checksum * 17 + (live_in[i] ^ live_out[i]) + iters) % 16777213
            i = i + 1
        cfg_id = cfg_id + 1
    return checksum & 0x7FFFFFFF
