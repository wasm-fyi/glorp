const std = @import("std");
const hdr = @import("hdr.zig");

var arena_buf: [2 * 1024 * 1024]u8 = undefined;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    // 1 us lowest discernible -> 60 s highest trackable, 3 significant digits
    var raw_hist = hdr.HdrHistogram.init(alloc, 1_000, 60_000_000_000, 3) catch unreachable;
    var co_hist = hdr.HdrHistogram.init(alloc, 1_000, 60_000_000_000, 3) catch unreachable;

    var prng = std.Random.DefaultPrng.init(0x2026_1218_ED6E_0007);
    const rand = prng.random();

    // Synthesize 4096 edge request latencies:
    //  - 82% fast edge cache hits (25 us .. 350 us)
    //  - 15% origin fetch / TLS proxy (2 ms .. 45 ms)
    //  - 3% tail GC/congestion stalls (120 ms .. 1.8 s) with 10 ms expected interval CO backfill
    const expected_interval_ns: u64 = 10_000_000;
    for (0..4096) |i| {
        const roll = rand.uintLessThan(u32, 1000);
        const latency_ns: u64 = if (roll < 820)
            25_000 + @as(u64, rand.uintLessThan(u32, 325_000))
        else if (roll < 970)
            2_000_000 + @as(u64, rand.uintLessThan(u32, 43_000_000))
        else
            120_000_000 + @as(u64, rand.uintLessThan(u32, 1_680_000_000)) + (@as(u64, @intCast(i & 7)) * 1_000_000);

        raw_hist.recordValue(latency_ns);
        co_hist.recordValueWithExpectedInterval(latency_ns, expected_interval_ns);
    }

    const percentiles = [_]f64{ 0.0, 50.0, 90.0, 95.0, 99.0, 99.9, 99.99, 100.0 };
    var h: u64 = 0xcbf29ce484222325;
    h = fnvMix(h, raw_hist.total_count);
    h = fnvMix(h, co_hist.total_count);
    h = fnvMix(h, raw_hist.min_non_zero);
    h = fnvMix(h, raw_hist.max_value);

    var prev_raw: u64 = 0;
    var prev_co: u64 = 0;
    for (percentiles) |p| {
        const vr = raw_hist.valueAtPercentile(p);
        const vc = co_hist.valueAtPercentile(p);
        if (vr < prev_raw or vc < prev_co) unreachable;
        prev_raw = vr;
        prev_co = vc;
        h = fnvMix(h, vr);
        h = fnvMix(h, vc);
    }

    // Coordinated-omission backfill must increase total_count and shift p99 upward or equal
    if (co_hist.total_count <= raw_hist.total_count) unreachable;

    const st_raw = raw_hist.computeStats();
    const st_co = co_hist.computeStats();
    h = fnvMix(h, st_raw.recorded_buckets);
    h = fnvMix(h, st_raw.weighted_sum);
    h = fnvMix(h, st_co.recorded_buckets);
    h = fnvMix(h, st_co.weighted_sum);
    h = fnvMix(h, @intFromFloat(st_raw.mean));
    h = fnvMix(h, @intFromFloat(st_co.stddev));

    return h;
}
