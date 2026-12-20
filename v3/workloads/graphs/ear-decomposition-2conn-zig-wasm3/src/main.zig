const std = @import("std");
const ear = @import("ear.zig");

var heap_buf: [1024 * 1024]u8 align(16) = undefined;

inline fn fnv1a64(h: u64, v: u64) u64 {
    var x = h;
    var w = v;
    for (0..8) |_| {
        x = (x ^ (w & 0xFF)) *% 1099511628211;
        w >>= 8;
    }
    return x;
}

inline fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9E3779B97F4A7C15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) *% 0x94D049BB133111EB;
    return z ^ (z >> 31);
}

/// Generates a guaranteed 2-vertex-connected graph by starting with a base cycle C_n
/// and adding braided chords + random open-ear bypass paths.
fn gen2ConnectedGraph(alloc: std.mem.Allocator, n: usize, extra_ears: usize, seed: u64) !ear.Graph {
    var rng = seed;
    const max_raw = n * 6 + extra_ears * 4 + 16;
    const raw = try alloc.alloc(ear.Edge, max_raw);
    var cnt: usize = 0;

    // Base Hamiltonian cycle 0 - 1 - ... - (n-1) - 0
    for (0..n) |i| {
        raw[cnt] = .{ .u = @intCast(i), .v = @intCast((i + 1) % n) };
        cnt += 1;
    }
    // Braided skip-2 and skip-5 chords for rich ear hierarchy
    for (0..n) |i| {
        if ((i & 1) == 0) {
            raw[cnt] = .{ .u = @intCast(i), .v = @intCast((i + 2) % n) };
            cnt += 1;
        }
        if ((i % 5) == 0) {
            raw[cnt] = .{ .u = @intCast(i), .v = @intCast((i + 7) % n) };
            cnt += 1;
        }
    }
    // Deterministic random chords
    for (0..extra_ears) |_| {
        const u: u32 = @intCast(splitmix64(&rng) % n);
        const v: u32 = @intCast(splitmix64(&rng) % n);
        if (u != v and cnt < max_raw) {
            raw[cnt] = .{ .u = u, .v = v };
            cnt += 1;
        }
    }
    return ear.buildGraph(alloc, n, raw[0..cnt]);
}

fn hashDecomposition(h_in: u64, dec: *const ear.EarDecomposition) u64 {
    var h = fnv1a64(h_in, dec.ears.len);
    h = fnv1a64(h, dec.s_node);
    h = fnv1a64(h, dec.t_node);

    // Vectorized SIMD128 checksum reduction across st_num in chunks of 4
    var i: usize = 0;
    while (i + 4 <= dec.st_num.len) : (i += 4) {
        const v: @Vector(4, u32) = dec.st_num[i..][0..4].*;
        const mixed = v *% @as(@Vector(4, u32), @splat(2654435761)) ^ @as(@Vector(4, u32), @splat(@intCast(i + 1)));
        const lane_sum = @reduce(.Xor, mixed);
        h = fnv1a64(h, lane_sum);
    }
    while (i < dec.st_num.len) : (i += 1) {
        h = fnv1a64(h, dec.st_num[i]);
    }

    for (dec.ears) |e| {
        const packed_val = (@as(u64, e.id) << 40) |
            (@as(u64, e.start_v) << 24) |
            (@as(u64, e.end_v) << 8) |
            @as(u64, e.edge_count);
        h = fnv1a64(h, packed_val);
    }
    return h;
}

fn runCase(alloc: std.mem.Allocator, n: usize, extra: usize, seed: u64, h: u64, tag: u64) !u64 {
    const g = try gen2ConnectedGraph(alloc, n, extra, seed);
    const dec_opt = try ear.computeOpenEarDecomposition(alloc, &g);
    const dec = dec_opt orelse return 0xDEAD_0000 | tag;
    // Must produce exactly m - n + 1 ears (cyclomatic number + 1? Wait: number of non-tree edges = m - n + 1!)
    if (dec.ears.len != g.m - g.n + 1) {
        return 0xDEAD_1000 | tag;
    }
    return hashDecomposition(h, &dec);
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&heap_buf);
    const alloc = fba.allocator();

    var h: u64 = 14695981039346656037;
    h = runCase(alloc, 24, 16, 0x1122_3344_5566_7788, h, 1) catch return 0xDEAD_9001;
    if ((h >> 16) == 0xDEAD) return h;

    h = runCase(alloc, 64, 48, 0xCAFE_BABE_DEAD_BEEF, h, 2) catch return 0xDEAD_9002;
    if ((h >> 16) == 0xDEAD) return h;

    h = runCase(alloc, 128, 96, 0x9988_7766_5544_3322, h, 3) catch return 0xDEAD_9003;
    if ((h >> 16) == 0xDEAD) return h;

    h = runCase(alloc, 256, 192, 0x0F1E_2D3C_4B5A_6978, h, 4) catch return 0xDEAD_9004;
    return h;
}
