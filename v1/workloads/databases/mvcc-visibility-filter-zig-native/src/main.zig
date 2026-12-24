// MVCC snapshot transaction visibility evaluation across versioned tuple chains with commit watermarks.

const Version = struct {
    xmin: u32,
    xmax: u32, // 0 = still live
    payload: i32,
    next: i16, // -1 = end of version chain
};

fn isCommittedBefore(txid: u32, snap_xmax: u32, aborted_mask: u32, active_mask: u32) bool {
    if (txid == 0) return false;
    if (txid >= snap_xmax) return false;
    const bit: u32 = @as(u32, 1) << @as(u5, @truncate(txid & 31));
    if ((aborted_mask & bit) != 0) return false;
    if ((active_mask & bit) != 0) return false;
    return true;
}

export fn benchmark() u32 {
    const n_rows: usize = 64;
    const n_vers: usize = 256;

    var heads: [n_rows]i16 = undefined;
    var pool: [n_vers]Version = undefined;
    var pool_snap: [n_vers]Version = undefined;

    // Build 64 rows, each with a 4-version MVCC chain
    var rng: u32 = 0x8877_6655;
    for (0..n_rows) |r| {
        const base = r * 4;
        heads[r] = @intCast(base + 3);
        var ts: u32 = 10 + @as(u32, @intCast(r & 7)) * 3;
        for (0..4) |v| {
            rng = rng *% 1664525 +% 1013904223;
            const step = ((rng >> 24) & 7) + 2;
            const next_ts = ts +% step;
            pool[base + v] = .{
                .xmin = ts,
                .xmax = if (v == 3) 0 else next_ts,
                .payload = @as(i32, @bitCast(rng >> 12)),
                .next = if (v == 0) -1 else @intCast(base + v - 1),
            };
            ts = next_ts;
        }
    }

    @memcpy(&pool_snap, &pool);

    const aborted_mask: u32 = 0x0010_2040;
    var digest: u32 = 0x811C_9DC5;

    // Evaluate 16 reader snapshots across all 64 tuple chains
    for (0..16) |s| {
        const snap_xmax: u32 = 16 + @as(u32, @intCast(s)) * 4;
        const active_mask: u32 = (@as(u32, 0x05) << @as(u5, @intCast(s & 15)));
        var visible_sum: i32 = 0;
        var visible_cnt: u32 = 0;

        for (0..n_rows) |r| {
            var cur = heads[r];
            while (cur >= 0) {
                const ver = pool_snap[@intCast(cur)];
                const created = isCommittedBefore(ver.xmin, snap_xmax, aborted_mask, active_mask);
                const deleted = isCommittedBefore(ver.xmax, snap_xmax, aborted_mask, active_mask);
                if (created and !deleted) {
                    visible_sum +%= ver.payload;
                    visible_cnt +%= 1;
                    break;
                }
                cur = ver.next;
            }
        }

        digest ^= @as(u32, @bitCast(visible_sum)) +% (visible_cnt << 20);
        digest *%= 0x0100_0193;
    }

    return digest;
}
