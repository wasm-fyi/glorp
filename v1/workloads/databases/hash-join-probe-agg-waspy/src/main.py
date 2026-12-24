HT_KEY: list[int] = [0] * 128
HT_GRP: list[int] = [0] * 128
HT_WT: list[int] = [0] * 128
GRP_SUM: list[int] = [0] * 16


def benchmark() -> int:
    # Open-addressed hash table (size 128) on dimension relation, probe fact stream for grouped sums
    cap: int = 128
    mask: int = 127
    ht_key: list[int] = HT_KEY
    ht_grp: list[int] = HT_GRP
    ht_wt: list[int] = HT_WT
    grp_sum: list[int] = GRP_SUM
    checksum: int = 0
    run: int = 0
    while run < 48:
        i: int = 0
        while i < cap:
            ht_key[i] = -1
            i = i + 1
        i = 0
        while i < 16:
            grp_sum[i] = 0
            i = i + 1
        # Build phase: insert 72 dimension tuples
        seed: int = 5113 + run * 7919
        d: int = 0
        while d < 72:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            key: int = (seed >> 6) & 4095
            grp: int = d & 15
            wt: int = 1 + ((seed >> 10) & 31)
            slot: int = (((key & 0xFFFF) * 40503) >> 9) & mask
            while ht_key[slot] != -1 and ht_key[slot] != key:
                slot = (slot + 1) & mask
            ht_key[slot] = key
            ht_grp[slot] = grp
            ht_wt[slot] = wt
            d = d + 1
        # Probe phase: stream 400 fact rows
        hits: int = 0
        f: int = 0
        while f < 400:
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            fkey: int = (seed >> 6) & 4095
            qty: int = 1 + ((seed >> 6) & 15)
            slot = (((fkey & 0xFFFF) * 40503) >> 9) & mask
            while ht_key[slot] != -1:
                if ht_key[slot] == fkey:
                    g: int = ht_grp[slot]
                    grp_sum[g] = (grp_sum[g] + qty * ht_wt[slot]) & 0x7FFFFFFF
                    hits = hits + 1
                    break
                slot = (slot + 1) & mask
            f = f + 1
        i = 0
        while i < 16:
            checksum = (checksum * 19 + grp_sum[i] + hits) % 16777213
            i = i + 1
        run = run + 1
    return checksum & 0x7FFFFFFF
