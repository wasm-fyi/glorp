// Logarithmic HDR-style sub-bucket latency histogram with p50/p95/p99 extraction.

const SUB_BITS: u5 = 4; // 16 sub-buckets per power-of-two magnitude
const SUB_COUNT: usize = 16;
const MAX_BUCKETS: usize = 256;

fn bucketIndex(val: u32) usize {
    if (val < SUB_COUNT) return val;
    var v = val;
    var msb: u32 = 0;
    while (v >= SUB_COUNT) {
        v >>= 1;
        msb += 1;
    }
    const idx = msb * SUB_COUNT + (v & (SUB_COUNT - 1));
    return if (idx < MAX_BUCKETS) idx else MAX_BUCKETS - 1;
}

fn bucketValue(idx: usize) u32 {
    if (idx < SUB_COUNT) return @intCast(idx);
    const msb: u5 = @intCast(idx / SUB_COUNT);
    const sub: u32 = @intCast(idx % SUB_COUNT);
    return (SUB_COUNT +% sub) << (msb - 1);
}

fn percentile(counts: *const [MAX_BUCKETS]u32, total: u32, pct_x100: u32) u32 {
    const target = (total *% pct_x100) / 10000;
    var cum: u32 = 0;
    for (0..MAX_BUCKETS) |i| {
        cum +%= counts[i];
        if (cum >= target) return bucketValue(i);
    }
    return bucketValue(MAX_BUCKETS - 1);
}

export fn benchmark() u32 {
    var counts: [MAX_BUCKETS]u32 = undefined;
    var snap: [MAX_BUCKETS]u32 = undefined;

    var seed: u32 = 0x4844_5231;
    var hash: u32 = 0x811C_9DC5;

    for (0..8) |batch| {
        for (0..MAX_BUCKETS) |i| counts[i] = 0;
        const n_samples: u32 = 1024;
        for (0..n_samples) |_| {
            seed = seed *% 1664525 +% 1013904223;
            const r = (seed >> 16) & 1023;
            // Synthetic bimodal + long-tail latency distribution (microseconds)
            const lat: u32 = if (r < 750)
                12 +% (r & 63)
            else if (r < 960)
                120 +% ((r -% 750) *% 3)
            else
                900 +% ((r -% 960) *% 45) +% @as(u32, @intCast(batch * 17));
            counts[bucketIndex(lat)] +%= 1;
        }

        @memcpy(snap[0..MAX_BUCKETS], counts[0..MAX_BUCKETS]);
        const p50 = percentile(&snap, n_samples, 5000);
        const p95 = percentile(&snap, n_samples, 9500);
        const p99 = percentile(&snap, n_samples, 9900);
        hash = (hash *% 16777619) ^ p50 ^ (p95 << 8) ^ (p99 << 16);
    }
    return hash;
}
