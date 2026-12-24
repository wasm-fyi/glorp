// Out-of-order event aggregation into fixed tumbling windows with min, max, and sum rollups.

const Window = struct {
    min_v: i32,
    max_v: i32,
    sum_v: i32,
    count: u32,
};

export fn benchmark() u32 {
    const n_events: usize = 512;
    const n_windows: usize = 32;
    const win_size: u32 = 64;

    var windows: [n_windows]Window = undefined;
    var finalized: [n_windows]Window = undefined;

    for (0..n_windows) |w| {
        windows[w] = .{ .min_v = 2147483647, .max_v = -2147483647, .sum_v = 0, .count = 0 };
    }

    // Stream out-of-order events with bounded lateness jitter
    var rng: u32 = 0x5A3C_9E1F;
    for (0..n_events) |i| {
        rng = rng *% 1664525 +% 1013904223;
        const base_ts: u32 = @intCast(i * 4);
        const jitter: u32 = (rng >> 24) & 63;
        const ts: u32 = if (base_ts > jitter) base_ts - jitter else base_ts;
        const wid: usize = (ts / win_size) % n_windows;

        const val: i32 = @as(i32, @intCast((rng >> 10) & 2047)) -% 512;
        var w = &windows[wid];
        if (val < w.min_v) w.min_v = val;
        if (val > w.max_v) w.max_v = val;
        w.sum_v +%= val;
        w.count +%= 1;
    }

    @memcpy(&finalized, &windows);

    var digest: u32 = 0x811C_9DC5;
    for (0..n_windows) |w| {
        const fw = finalized[w];
        if (fw.count > 0) {
            const span = fw.max_v -% fw.min_v;
            digest ^= @as(u32, @bitCast(fw.sum_v +% span)) +% (fw.count << 12);
            digest *%= 0x0100_0193;
        }
    }
    return digest;
}
