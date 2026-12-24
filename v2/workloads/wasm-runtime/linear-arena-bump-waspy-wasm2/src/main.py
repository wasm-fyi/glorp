def align_up(offset: int, align: int) -> int:
    mask: int = align - 1
    return (offset + mask) & (~mask)


def benchmark() -> int:
    arena_cap: int = 256
    arena: list[int] = [0] * arena_cap
    ptrs: list[int] = [0] * 32
    lens: list[int] = [0] * 32

    seed: int = 53117
    checksum: int = 0
    resets: int = 0
    total_allocs: int = 0

    cycle: int = 0
    while cycle < 160:
        # Bulk reset arena
        bump: int = 0
        n_live: int = 0
        resets = resets + 1

        req: int = 0
        while req < 32:
            seed = (seed * 1693 + 14293) & 0x7FFF
            align: int = 1 << (seed & 3)  # 1, 2, 4, or 8 word alignment
            sz: int = 1 + ((seed >> 3) & 15)
            aligned: int = align_up(bump, align)
            if aligned + sz > arena_cap:
                break
            ptrs[n_live] = aligned
            lens[n_live] = sz
            bump = aligned + sz
            # Write pattern into allocated slice
            k: int = 0
            while k < sz:
                arena[aligned + k] = (cycle + req * 7 + k * 3) & 0xFFFF
                k = k + 1
            n_live = n_live + 1
            total_allocs = total_allocs + 1
            req = req + 1

        # Verify slices and accumulate checksum
        i: int = 0
        while i < n_live:
            p: int = ptrs[i]
            ln: int = lens[i]
            s_acc: int = 0
            k = 0
            while k < ln:
                s_acc = (s_acc + arena[p + k]) & 0xFFFF
                k = k + 1
            checksum = (checksum * 29 + s_acc + p) % 16777213
            i = i + 1
        cycle = cycle + 1

    return (checksum + total_allocs * 11 + resets * 3) % 16777213
