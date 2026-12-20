const std = @import("std");
const cbf_mod = @import("cbf.zig");

const CountingBloom4Bit = cbf_mod.CountingBloom4Bit;

var scratch_buf: [128 * 1024]u8 = undefined;

inline fn fnv64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9E37_79B9_7F4A_7C15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xBF58_476D_1CE4_E5B9;
    z = (z ^ (z >> 27)) *% 0x94D0_49BB_1331_11EB;
    return z ^ (z >> 31);
}

fn runCore() !u64 {
    var fba = std.heap.FixedBufferAllocator.init(&scratch_buf);
    const alloc = fba.allocator();

    // 32,768 4-bit counters (16 KB) + 4 KB overflow bitset, k = 5 hash functions
    var filter = try CountingBloom4Bit.init(alloc, 32768, 5);

    const TOTAL_KEYS: usize = 4500;
    const keys = try alloc.alloc(u64, TOTAL_KEYS);
    var rng: u64 = 0xB100_04B1_2026_0001;
    for (0..TOTAL_KEYS) |i| {
        keys[i] = splitmix64(&rng);
    }

    // 1. Insert all 4,500 keys + multi-insertions on hot subset to trigger 4-bit saturation
    for (keys) |k| {
        filter.insert(k);
    }
    for (0..18) |_| {
        for (keys[0..250]) |k| {
            filter.insert(k);
        }
    }

    // 2. Verify zero false negatives immediately after insertion
    for (keys) |k| {
        if (!filter.contains(k)) return error.FalseNegativeAfterInsert;
    }

    // 3. Delete 2,000 keys (indices 1000..3000)
    var deleted_ok: u64 = 0;
    for (keys[1000..3000]) |k| {
        if (filter.remove(k)) deleted_ok += 1;
    }

    // 4. Verify all surviving keys (0..1000 and 3000..4500) remain present (0 false negatives)
    for (keys[0..1000]) |k| {
        if (!filter.contains(k)) return error.FalseNegativeAfterDelete;
    }
    for (keys[3000..TOTAL_KEYS]) |k| {
        if (!filter.contains(k)) return error.FalseNegativeAfterDelete;
    }

    // 5. Probe deleted keys & 10,000 disjoint negative keys to audit false-positive rate
    var deleted_fp: u64 = 0;
    for (keys[1000..3000]) |k| {
        if (filter.contains(k)) deleted_fp += 1;
    }

    var neg_fp: u64 = 0;
    const NEG_PROBES: u64 = 10_000;
    for (0..NEG_PROBES) |_| {
        const probe = splitmix64(&rng) ^ 0xA5A5_5A5A_0000_0001;
        if (filter.contains(probe)) neg_fp += 1;
    }
    const fp_bps: u64 = (neg_fp * 10_000) / NEG_PROBES;

    // 6. Audit 4-bit counter histogram and overflow bitset
    const rep = filter.audit();

    var h: u64 = 14695981039346656037;
    h = fnv64(h, filter.insert_count);
    h = fnv64(h, deleted_ok);
    h = fnv64(h, filter.saturation_events);
    h = fnv64(h, deleted_fp);
    h = fnv64(h, neg_fp);
    h = fnv64(h, fp_bps);
    h = fnv64(h, @as(u64, rep.overflow_bits));
    h = fnv64(h, @as(u64, rep.nonzero_buckets));
    for (rep.histogram) |cnt| {
        h = fnv64(h, @as(u64, cnt));
    }
    return h;
}

export fn benchmark() u64 {
    return runCore() catch 0xDEAD_BEEF_0000_0001;
}
