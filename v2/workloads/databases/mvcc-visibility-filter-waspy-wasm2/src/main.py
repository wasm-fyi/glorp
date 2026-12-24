HEAD: list[int] = [0] * 32
XMIN: list[int] = [0] * 128
XMAX: list[int] = [0] * 128
TVAL: list[int] = [0] * 128
PREV_V: list[int] = [0] * 128
COMMIT_TS: list[int] = [0] * 64


def benchmark() -> int:
    # MVCC versioned tuple chains: 32 logical rows, 128 version nodes
    # Each version has: xmin (creator txn), xmax (deleter txn, 0=live), val, prev_ver
    nrows: int = 32
    nvers: int = 128
    head: list[int] = HEAD
    xmin: list[int] = XMIN
    xmax: list[int] = XMAX
    tval: list[int] = TVAL
    prev_v: list[int] = PREV_V
    # Transaction commit timestamps (0 = uncommitted/aborted)
    commit_ts: list[int] = COMMIT_TS
    checksum: int = 0
    epoch: int = 0
    while epoch < 48:
        seed: int = 9001 + epoch * 4093
        tx: int = 0
        while tx < 64:
            seed = ((seed & 0xFFFFF) * 1105 + 12345) & 0xFFFFF
            if tx == 0 or ((seed >> 4) & 7) == 0:
                commit_ts[tx] = 0
            else:
                commit_ts[tx] = tx * 10 + ((seed >> 6) & 7)
            tx = tx + 1
        r: int = 0
        while r < nrows:
            head[r] = -1
            r = r + 1
        v: int = 0
        while v < nvers:
            r = v & 31
            seed = ((seed & 0xFFFFF) * 1665 + 10139) & 0xFFFFF
            creator: int = 1 + ((v >> 1) & 62)
            old_h: int = head[r]
            if old_h != -1:
                xmax[old_h] = creator
            xmin[v] = creator
            xmax[v] = 0
            tval[v] = (seed >> 8) & 1023
            prev_v[v] = old_h
            head[r] = v
            v = v + 1
        # Evaluate 24 snapshots at different commit-timestamp watermarks
        s: int = 0
        while s < 24:
            watermark: int = 60 + s * 25
            vis_sum: int = 0
            vis_cnt: int = 0
            r = 0
            while r < nrows:
                cur: int = head[r]
                while cur != -1:
                    cts_in: int = commit_ts[xmin[cur]]
                    if cts_in > 0 and cts_in <= watermark:
                        dx: int = xmax[cur]
                        deleted: int = 0
                        if dx > 0:
                            cts_out: int = commit_ts[dx]
                            if cts_out > 0 and cts_out <= watermark:
                                deleted = 1
                        if deleted == 0:
                            vis_sum = vis_sum + tval[cur]
                            vis_cnt = vis_cnt + 1
                            break
                    cur = prev_v[cur]
                r = r + 1
            checksum = (checksum * 31 + vis_sum * 7 + vis_cnt) % 16777213
            s = s + 1
        epoch = epoch + 1
    return checksum & 0x7FFFFFFF
