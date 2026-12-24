def benchmark() -> int:
    max_blks: int = 64
    starts: list[int] = [0] * max_blks
    ends: list[int] = [0] * max_blks
    new_s: list[int] = [0] * max_blks
    new_e: list[int] = [0] * max_blks
    n_blks: int = 0
    rcv_nxt: int = 1000
    seed: int = 4433
    total_merges: int = 0
    step: int = 0
    while step < 120:
        seed = (seed * 25173 + 13849) & 0xFFFF
        seg_start: int = rcv_nxt + ((seed & 63) * 10)
        seg_end: int = seg_start + 10 + ((seed >> 6) & 3) * 10
        if seg_start <= rcv_nxt:
            if seg_end > rcv_nxt:
                rcv_nxt = seg_end
        else:
            ns: int = seg_start
            ne: int = seg_end
            out_idx: int = 0
            inserted: int = 0
            i: int = 0
            while i < n_blks:
                bs: int = starts[i]
                be: int = ends[i]
                if be < ns:
                    new_s[out_idx] = bs
                    new_e[out_idx] = be
                    out_idx += 1
                elif bs > ne:
                    if inserted == 0:
                        new_s[out_idx] = ns
                        new_e[out_idx] = ne
                        out_idx += 1
                        inserted = 1
                    new_s[out_idx] = bs
                    new_e[out_idx] = be
                    out_idx += 1
                else:
                    if bs < ns:
                        ns = bs
                    if be > ne:
                        ne = be
                    total_merges += 1
                i += 1
            if inserted == 0 and out_idx < max_blks:
                new_s[out_idx] = ns
                new_e[out_idx] = ne
                out_idx += 1
            n_blks = out_idx
            i = 0
            while i < n_blks:
                starts[i] = new_s[i]
                ends[i] = new_e[i]
                i += 1
        while n_blks > 0 and starts[0] <= rcv_nxt:
            if ends[0] > rcv_nxt:
                rcv_nxt = ends[0]
            j: int = 1
            while j < n_blks:
                starts[j - 1] = starts[j]
                ends[j - 1] = ends[j]
                j += 1
            n_blks -= 1
        step += 1
    sacked: int = 0
    i = 0
    while i < n_blks:
        sacked += ends[i] - starts[i]
        i += 1
    return (rcv_nxt * 7 + sacked * 13 + total_merges * 31 + n_blks) % 16777213
