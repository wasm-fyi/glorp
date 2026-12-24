KEYS: list[int] = [0] * 96
VALS: list[int] = [0] * 96
NXT: list[int] = [0] * 384
UPD: list[int] = [0] * 4


def benchmark() -> int:
    # Array-backed 4-level skip list (max 96 nodes, node 0 = sentinel head)
    max_nodes: int = 96
    max_lvl: int = 4
    keys: list[int] = KEYS
    vals: list[int] = VALS
    nxt: list[int] = NXT
    upd: list[int] = UPD
    checksum: int = 0
    trial: int = 0
    while trial < 48:
        i: int = 0
        while i < max_nodes * max_lvl:
            nxt[i] = -1
            i = i + 1
        keys[0] = -1
        vals[0] = 0
        node_cnt: int = 1
        seed: int = 3307 + trial * 6131
        ins: int = 0
        while ins < 80:
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            k: int = (seed >> 3) & 4095
            v: int = 1 + ((seed >> 11) & 127)
            cur: int = 0
            lvl: int = max_lvl - 1
            while lvl >= 0:
                nx: int = nxt[cur * max_lvl + lvl]
                while nx != -1 and keys[nx] < k:
                    cur = nx
                    nx = nxt[cur * max_lvl + lvl]
                upd[lvl] = cur
                lvl = lvl - 1
            cand: int = nxt[cur * max_lvl]
            if cand != -1 and keys[cand] == k:
                vals[cand] = vals[cand] + v
            else:
                # Deterministic level promotion
                nlvl: int = 1
                h: int = (seed >> 8) & 15
                while nlvl < max_lvl and (h & 1) == 1:
                    nlvl = nlvl + 1
                    h = h >> 1
                nid: int = node_cnt
                node_cnt = node_cnt + 1
                keys[nid] = k
                vals[nid] = v
                lvl = 0
                while lvl < nlvl:
                    p: int = upd[lvl]
                    nxt[nid * max_lvl + lvl] = nxt[p * max_lvl + lvl]
                    nxt[p * max_lvl + lvl] = nid
                    lvl = lvl + 1
            ins = ins + 1
        # Evaluate 16 bounded range scans [lo, hi]
        q: int = 0
        while q < 16:
            lo: int = (q * 241 + trial * 17) & 2047
            hi: int = lo + 512
            cur = 0
            lvl = max_lvl - 1
            while lvl >= 0:
                nx = nxt[cur * max_lvl + lvl]
                while nx != -1 and keys[nx] < lo:
                    cur = nx
                    nx = nxt[cur * max_lvl + lvl]
                lvl = lvl - 1
            cur = nxt[cur * max_lvl]
            rsum: int = 0
            while cur != -1 and keys[cur] <= hi:
                rsum = (rsum + vals[cur]) & 0x7FFFFFFF
                cur = nxt[cur * max_lvl]
            checksum = (checksum * 29 + rsum + q) % 16777213
            q = q + 1
        trial = trial + 1
    return checksum & 0x7FFFFFFF
