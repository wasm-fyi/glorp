// Session-gap interval coalescer merging user activity intervals separated by less than a timeout.

const Interval = struct {
    user: u16,
    start: u32,
    end: u32,
    events: u16,
};

export fn benchmark() u32 {
    const n_in: usize = 320;
    const timeout: u32 = 30;

    var raw: [n_in]Interval = undefined;
    var work: [n_in]Interval = undefined;
    var merged: [n_in]Interval = undefined;

    // Generate sorted intervals per user (8 users, 40 intervals each)
    var rng: u32 = 0x1928_3746;
    var idx: usize = 0;
    for (0..8) |u| {
        var t: u32 = @intCast(u * 100);
        for (0..40) |_| {
            rng = rng *% 1664525 +% 1013904223;
            const gap: u32 = (rng >> 24) & 63; // 0..63, roughly half <= timeout
            const dur: u32 = ((rng >> 18) & 15) + 5;
            t +%= gap;
            raw[idx] = .{
                .user = @intCast(u),
                .start = t,
                .end = t +% dur,
                .events = 1,
            };
            t +%= dur;
            idx += 1;
        }
    }

    @memcpy(&work, &raw);

    // Coalesce contiguous intervals separated by <= timeout per user
    var out_cnt: usize = 0;
    for (0..n_in) |i| {
        const cur = work[i];
        if (out_cnt > 0 and merged[out_cnt - 1].user == cur.user and cur.start <= merged[out_cnt - 1].end +% timeout) {
            if (cur.end > merged[out_cnt - 1].end) {
                merged[out_cnt - 1].end = cur.end;
            }
            merged[out_cnt - 1].events +%= cur.events;
        } else {
            merged[out_cnt] = cur;
            out_cnt += 1;
        }
    }

    var digest: u32 = @as(u32, @intCast(out_cnt)) *% 0x9E37_79B9;
    for (0..out_cnt) |i| {
        const s = merged[i];
        const dur = s.end -% s.start;
        digest ^= (@as(u32, s.user) << 24) ^ (dur << 8) ^ @as(u32, s.events);
        digest *%= 0x0100_0193;
    }
    return digest;
}
