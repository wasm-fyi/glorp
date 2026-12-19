const std = @import("std");
const segtree = @import("segtree.zig");
const bounds = @import("bounds.zig");
const bnb = @import("bnb.zig");

var g_heap_buf: [1024 * 1024]u8 = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn descCmp(_: void, a: u32, b: u32) bool {
    return a > b;
}

fn validatePacking(alloc: std.mem.Allocator, items: []const u32, cap: u32, num_bins: usize, assign: []const usize) !bool {
    if (items.len != assign.len) return false;
    const loads = try alloc.alloc(u32, num_bins);
    @memset(loads, 0);
    for (items, assign) |w, b| {
        if (b >= num_bins) return false;
        loads[b] += w;
        if (loads[b] > cap) return false;
    }
    return true;
}

fn buildTripletInstance(alloc: std.mem.Allocator, k_bins: usize, cap: u32, rng: *u64) ![]u32 {
    const items = try alloc.alloc(u32, k_bins * 3);
    for (0..k_bins) |b| {
        // Large piece in [0.38*C, 0.49*C], two smaller pieces summing to C - large
        const a = cap * 38 / 100 + @as(u32, @intCast(splitmix64(rng) % (cap * 11 / 100 + 1)));
        const rem = cap - a;
        const b_lo = rem / 3;
        const b_val = b_lo + @as(u32, @intCast(splitmix64(rng) % (rem / 3 + 1)));
        const c_val = rem - b_val;
        items[3 * b + 0] = a;
        items[3 * b + 1] = b_val;
        items[3 * b + 2] = c_val;
    }
    return items;
}

fn buildRandomInstance(alloc: std.mem.Allocator, n: usize, lo: u32, hi: u32, rng: *u64) ![]u32 {
    const items = try alloc.alloc(u32, n);
    const span = hi - lo + 1;
    for (0..n) |i| {
        items[i] = lo + @as(u32, @intCast(splitmix64(rng) % span));
    }
    return items;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_heap_buf);
    const alloc = fba.allocator();

    var rng: u64 = 0xB199_AC40_1D00_0001;
    var hasher = std.hash.XxHash64.init(0x51A9_C0DE_0000_0001);

    // 1. Exact Triplet & Hard Medium instances with BnB closing FFD/BFD gaps
    const triplet_sizes = [_]usize{ 8, 12, 16, 20 };
    for (triplet_sizes) |k_bins| {
        const cap: u32 = 1000;
        const items = buildTripletInstance(alloc, k_bins, cap, &rng) catch return 0xDEAD0001;
        std.sort.pdq(u32, items, {}, descCmp);

        const l1 = bounds.lowerBoundL1(items, cap);
        const l2 = bounds.lowerBoundL2(items, cap);
        const ffd = segtree.runFfd(alloc, items, cap) catch return 0xDEAD0002;
        const bfd = segtree.runBfd(alloc, items, cap) catch return 0xDEAD0003;

        if (!(validatePacking(alloc, items, cap, ffd.num_bins, ffd.assign) catch false)) return 0xDEAD0004;
        if (!(validatePacking(alloc, items, cap, bfd.num_bins, bfd.assign) catch false)) return 0xDEAD0005;

        const init_bins = @min(ffd.num_bins, bfd.num_bins);
        const init_assign = if (bfd.num_bins <= ffd.num_bins) bfd.assign else ffd.assign;
        const exact = bnb.solveBranchAndBound(alloc, items, cap, init_bins, init_assign, 150_000) catch return 0xDEAD0006;

        if (!(validatePacking(alloc, items, cap, exact.optimal_bins, exact.assign) catch false)) return 0xDEAD0007;
        if (exact.optimal_bins < l1 or exact.optimal_bins < l2) return 0xDEAD0008;

        hasher.update(std.mem.asBytes(&[_]u64{
            l1,
            l2,
            ffd.num_bins,
            bfd.num_bins,
            exact.optimal_bins,
            if (exact.proven_optimal) 1 else 0,
            exact.nodes_explored,
        }));
    }

    // 2. Uniform & Falkenauer-like medium instances with BnB
    const rand_configs = [_]struct { n: usize, cap: u32, lo: u32, hi: u32 }{
        .{ .n = 48, .cap = 150, .lo = 20, .hi = 100 },
        .{ .n = 64, .cap = 250, .lo = 35, .hi = 165 },
        .{ .n = 80, .cap = 1000, .lo = 150, .hi = 750 },
        .{ .n = 96, .cap = 1000, .lo = 120, .hi = 680 },
    };
    for (rand_configs) |cfg| {
        const items = buildRandomInstance(alloc, cfg.n, cfg.lo, cfg.hi, &rng) catch return 0xDEAD0010;
        std.sort.pdq(u32, items, {}, descCmp);

        const l1 = bounds.lowerBoundL1(items, cfg.cap);
        const l2 = bounds.lowerBoundL2(items, cfg.cap);
        const ffd = segtree.runFfd(alloc, items, cfg.cap) catch return 0xDEAD0011;
        const bfd = segtree.runBfd(alloc, items, cfg.cap) catch return 0xDEAD0012;

        if (!(validatePacking(alloc, items, cfg.cap, ffd.num_bins, ffd.assign) catch false)) return 0xDEAD0013;
        if (!(validatePacking(alloc, items, cfg.cap, bfd.num_bins, bfd.assign) catch false)) return 0xDEAD0014;

        const init_bins = @min(ffd.num_bins, bfd.num_bins);
        const init_assign = if (bfd.num_bins <= ffd.num_bins) bfd.assign else ffd.assign;
        const exact = bnb.solveBranchAndBound(alloc, items, cfg.cap, init_bins, init_assign, 80_000) catch return 0xDEAD0015;

        if (!(validatePacking(alloc, items, cfg.cap, exact.optimal_bins, exact.assign) catch false)) return 0xDEAD0016;

        hasher.update(std.mem.asBytes(&[_]u64{
            l1,
            l2,
            ffd.num_bins,
            bfd.num_bins,
            exact.optimal_bins,
            exact.nodes_explored,
        }));
    }

    // 3. Large-scale O(n log B) FFD & O(n log C) BFD segment-tree stress tests
    const large_configs = [_]struct { n: usize, cap: u32, lo: u32, hi: u32 }{
        .{ .n = 512, .cap = 4096, .lo = 400, .hi = 2800 },
        .{ .n = 1024, .cap = 8192, .lo = 700, .hi = 5600 },
    };
    for (large_configs) |cfg| {
        const items = buildRandomInstance(alloc, cfg.n, cfg.lo, cfg.hi, &rng) catch return 0xDEAD0020;
        std.sort.pdq(u32, items, {}, descCmp);

        const l2 = bounds.lowerBoundL2(items, cfg.cap);
        const ffd = segtree.runFfd(alloc, items, cfg.cap) catch return 0xDEAD0021;
        const bfd = segtree.runBfd(alloc, items, cfg.cap) catch return 0xDEAD0022;

        if (!(validatePacking(alloc, items, cfg.cap, ffd.num_bins, ffd.assign) catch false)) return 0xDEAD0023;
        if (!(validatePacking(alloc, items, cfg.cap, bfd.num_bins, bfd.assign) catch false)) return 0xDEAD0024;

        hasher.update(std.mem.asBytes(&[_]u64{ l2, ffd.num_bins, bfd.num_bins }));
        for (ffd.assign) |b| hasher.update(std.mem.asBytes(&[_]u32{@intCast(b)}));
        for (bfd.assign) |b| hasher.update(std.mem.asBytes(&[_]u32{@intCast(b)}));
    }

    return hasher.final();
}
