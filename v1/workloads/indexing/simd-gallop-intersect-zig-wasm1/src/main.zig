const std = @import("std");
const ix = @import("intersect.zig");

var arena_buf: [262144]u8 align(16) = undefined;

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

inline fn fnv1a64(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn buildSortedUniqueList(alloc: std.mem.Allocator, rng: *u64, count: usize, universe: u32, bias_mod: u32) ![]u32 {
    const raw = try alloc.alloc(u32, count);
    for (0..count) |i| {
        const r = @as(u32, @truncate(splitmix64(rng)));
        if (bias_mod > 0 and (i & 3) == 0) {
            raw[i] = (r % (universe / bias_mod)) * bias_mod;
        } else {
            raw[i] = r % universe;
        }
    }
    std.sort.pdq(u32, raw, {}, std.sort.asc(u32));
    // Deduplicate in-place to strictly increasing posting IDs
    var w: usize = 0;
    for (raw) |v| {
        if (w == 0 or raw[w - 1] != v) {
            raw[w] = v;
            w += 1;
        }
    }
    return raw[0..w];
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    var rng: u64 = 0x243f6a8885a308d3;
    var digest: u64 = 14695981039346656037;

    const lists_spec = [_]struct { len: usize, univ: u32, bias: u32 }{
        .{ .len = 2048, .univ = 16000, .bias = 0 },   // dense 0
        .{ .len = 2048, .univ = 16000, .bias = 0 },   // dense 1
        .{ .len = 1536, .univ = 12000, .bias = 3 },   // dense biased 2
        .{ .len = 1536, .univ = 12000, .bias = 3 },   // dense biased 3
        .{ .len = 4096, .univ = 65536, .bias = 0 },   // large 4
        .{ .len = 48, .univ = 65536, .bias = 0 },     // skewed tiny 5
        .{ .len = 4096, .univ = 100000, .bias = 5 },  // large biased 6
        .{ .len = 24, .univ = 100000, .bias = 5 },    // skewed tiny 7
    };

    var lists: [lists_spec.len][]u32 = undefined;
    for (lists_spec, 0..) |sp, idx| {
        lists[idx] = buildSortedUniqueList(alloc, &rng, sp.len, sp.univ, sp.bias) catch return 0xDEAD0001;
    }

    const out_ref = alloc.alloc(u32, 4096) catch return 0xDEAD0002;
    const out_simd = alloc.alloc(u32, 4096) catch return 0xDEAD0003;
    const out_gallop = alloc.alloc(u32, 4096) catch return 0xDEAD0004;
    const out_adapt = alloc.alloc(u32, 4096) catch return 0xDEAD0005;

    // Pairwise verification across all list combinations
    for (0..lists.len) |i| {
        for (i..lists.len) |j| {
            const n_ref = ix.intersectScalar(lists[i], lists[j], out_ref);
            const n_simd = ix.intersectSimd4x4(lists[i], lists[j], out_simd);
            const n_gal = ix.intersectGallopSimd(lists[i], lists[j], out_gallop);
            const n_adp = ix.intersectAdaptive(lists[i], lists[j], out_adapt);

            if (n_simd != n_ref or !std.mem.eql(u32, out_simd[0..n_simd], out_ref[0..n_ref])) {
                return 0xDEAD1000 | (@as(u64, i) << 4) | @as(u64, j);
            }
            if (n_gal != n_ref or !std.mem.eql(u32, out_gallop[0..n_gal], out_ref[0..n_ref])) {
                return 0xDEAD2000 | (@as(u64, i) << 4) | @as(u64, j);
            }
            if (n_adp != n_ref or !std.mem.eql(u32, out_adapt[0..n_adp], out_ref[0..n_ref])) {
                return 0xDEAD3000 | (@as(u64, i) << 4) | @as(u64, j);
            }

            const bytes = std.mem.sliceAsBytes(out_adapt[0..n_adp]);
            const h = std.hash.Wyhash.hash(@as(u64, i * 31 + j), bytes);
            digest = fnv1a64(digest, n_adp);
            digest = fnv1a64(digest, h);
        }
    }

    // Multi-way conjunctive query: ((L0 ∩ L1) ∩ L2) ∩ L3
    const tmp01 = alloc.alloc(u32, 2048) catch return 0xDEAD0006;
    const tmp012 = alloc.alloc(u32, 2048) catch return 0xDEAD0007;
    const n01 = ix.intersectAdaptive(lists[0], lists[1], tmp01);
    const n012 = ix.intersectAdaptive(tmp01[0..n01], lists[2], tmp012);
    const n0123 = ix.intersectAdaptive(tmp012[0..n012], lists[3], out_adapt);

    const h_multi = std.hash.Wyhash.hash(0xCAFEBABE, std.mem.sliceAsBytes(out_adapt[0..n0123]));
    digest = fnv1a64(digest, n0123);
    digest = fnv1a64(digest, h_multi);

    return digest;
}
