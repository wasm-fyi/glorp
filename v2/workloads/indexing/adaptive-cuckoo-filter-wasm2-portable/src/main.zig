const std = @import("std");
const acf = @import("acf.zig");

var arena_buf: [512 * 1024]u8 align(32) = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9E37_79B9_7F4A_7C15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xBF58_476D_1CE4_E5B9;
    z = (z ^ (z >> 27)) *% 0x94D0_49BB_1331_11EB;
    return z ^ (z >> 31);
}

fn fnv1aU64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const filter = alloc.create(acf.AdaptiveCuckooFilter) catch return 0;
    filter.init();

    const N_INS: usize = 11200;
    const inserted = alloc.alloc(u64, N_INS) catch return 0;

    var rng: u64 = 0x2026_1218_ACF1_9988;
    var ins_ok: u64 = 0;
    for (0..N_INS) |i| {
        const k = splitmix64(&rng) | 1;
        inserted[i] = k;
        if (filter.insert(k)) ins_ok += 1;
    }

    // Verify zero false negatives on all inserted keys
    var tp_hits: u64 = 0;
    for (inserted) |k| {
        if (filter.queryAndAdapt(k) == .true_positive) tp_hits += 1;
    }

    // Skewed Zipfian negative query workload across 6 rounds:
    // Hot negative keys recur frequently, letting ACF swap out colliding seeds!
    const N_NEG_POOL: usize = 2048;
    const neg_pool = alloc.alloc(u64, N_NEG_POOL) catch return 0;
    for (0..N_NEG_POOL) |i| {
        neg_pool[i] = (splitmix64(&rng) | 1) ^ 0xA5A5_5A5A_1234_5678;
    }

    var h: u64 = 14695981039346656037;
    h = fnv1aU64(h, ins_ok);
    h = fnv1aU64(h, tp_hits);
    h = fnv1aU64(h, filter.kicks);

    for (0..6) |round| {
        var fp_count: u64 = 0;
        var neg_count: u64 = 0;
        for (0..12000) |q| {
            // Zipf-like skew: 75% queries hit top 256 hot keys
            const r = splitmix64(&rng);
            const idx: usize = if ((r & 3) != 0)
                @intCast((r >> 8) & 255)
            else
                @intCast((r >> 8) % N_NEG_POOL);
            _ = round;
            const res = filter.queryAndAdapt(neg_pool[idx]);
            switch (res) {
                .negative => neg_count += 1,
                .false_positive_adapted => fp_count += 1,
                .true_positive => {},
            }
            _ = q;
        }
        h = fnv1aU64(h, fp_count);
        h = fnv1aU64(h, neg_count);
    }

    // Delete 1,600 keys, insert 1,200 fresh keys, and run final query sweep
    var del_ok: u64 = 0;
    for (0..1600) |i| {
        if (filter.remove(inserted[i * 5])) del_ok += 1;
    }
    var reins_ok: u64 = 0;
    for (0..1200) |_| {
        const nk = splitmix64(&rng) | 1;
        if (filter.insert(nk)) reins_ok += 1;
    }
    var post_fp: u64 = 0;
    for (0..6000) |q| {
        const idx: usize = (q * 13) % N_NEG_POOL;
        if (filter.queryAndAdapt(neg_pool[idx]) == .false_positive_adapted) {
            post_fp += 1;
        }
    }

    h = fnv1aU64(h, del_ok);
    h = fnv1aU64(h, reins_ok);
    h = fnv1aU64(h, post_fp);
    h = fnv1aU64(h, filter.swaps);
    h = fnv1aU64(h, filter.count);
    h = fnv1aU64(h, std.hash.XxHash64.hash(0xACF2026, std.mem.asBytes(&filter.fps)));
    return h;
}
