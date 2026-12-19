const std = @import("std");
const dag_mod = @import("dag.zig");

var arena_buf: [1536 * 1024]u8 align(16) = undefined;

fn mixU64(hasher: *std.hash.Fnv1a_64, v: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, v, .little);
    hasher.update(&bytes);
}

fn buildLayeredBuildDag(alloc: std.mem.Allocator, seed: u64, layers: u32, width: u32) !dag_mod.CsrDag {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    const n = layers * width;

    // Permute vertex labels deterministically so lex-minimal order isn't trivial 0..n-1
    const perm = try alloc.alloc(u32, n);
    for (0..n) |i| perm[i] = @intCast(i);
    var i: usize = n;
    while (i > 1) {
        i -= 1;
        const j = rand.uintLessThan(usize, i + 1);
        const tmp = perm[i];
        perm[i] = perm[j];
        perm[j] = tmp;
    }

    var edges = std.ArrayList(dag_mod.RawDagEdge).empty;
    for (0..layers - 1) |l| {
        for (0..width) |w_idx| {
            const u = perm[l * width + w_idx];
            // Forward edges to next layer + skip-layer dependencies
            const fanout: usize = 2 + rand.uintLessThan(usize, 3);
            for (0..fanout) |k| {
                const target_layer = if (k == fanout - 1 and l + 2 < layers) l + 2 else l + 1;
                const target_col = (w_idx + k + rand.uintLessThan(usize, 3)) % width;
                const v = perm[target_layer * width + target_col];
                const c: u32 = 1 + rand.uintLessThan(u32, 25);
                try edges.append(alloc, .{ .u = u, .v = v, .cost = c });
            }
        }
    }

    return dag_mod.CsrDag.build(alloc, n, edges.items);
}

fn buildDiamondChainDag(alloc: std.mem.Allocator, seed: u64, stages: u32) !dag_mod.CsrDag {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    const n = stages * 4 + 1;
    const perm = try alloc.alloc(u32, n);
    for (0..n) |i| perm[i] = @intCast(i);
    var i: usize = n;
    while (i > 1) {
        i -= 1;
        const j = rand.uintLessThan(usize, i + 1);
        const tmp = perm[i];
        perm[i] = perm[j];
        perm[j] = tmp;
    }

    var edges = std.ArrayList(dag_mod.RawDagEdge).empty;
    for (0..stages) |s| {
        const base = s * 4;
        const root = perm[base];
        const b1 = perm[base + 1];
        const b2 = perm[base + 2];
        const b3 = perm[base + 3];
        const join = perm[base + 4];
        try edges.append(alloc, .{ .u = root, .v = b1, .cost = 3 + rand.uintLessThan(u32, 7) });
        try edges.append(alloc, .{ .u = root, .v = b2, .cost = 5 + rand.uintLessThan(u32, 9) });
        try edges.append(alloc, .{ .u = root, .v = b3, .cost = 2 + rand.uintLessThan(u32, 11) });
        try edges.append(alloc, .{ .u = b1, .v = join, .cost = 4 });
        try edges.append(alloc, .{ .u = b2, .v = join, .cost = 6 });
        try edges.append(alloc, .{ .u = b3, .v = join, .cost = 8 });
        if ((s & 1) == 0) {
            try edges.append(alloc, .{ .u = b1, .v = b2, .cost = 1 });
        }
    }
    return dag_mod.CsrDag.build(alloc, n, edges.items);
}

fn buildSparseRandomDag(alloc: std.mem.Allocator, seed: u64, n: u32, avg_deg: u32) !dag_mod.CsrDag {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    const perm = try alloc.alloc(u32, n);
    for (0..n) |i| perm[i] = @intCast(i);
    var i: usize = n;
    while (i > 1) {
        i -= 1;
        const j = rand.uintLessThan(usize, i + 1);
        const tmp = perm[i];
        perm[i] = perm[j];
        perm[j] = tmp;
    }

    var edges = std.ArrayList(dag_mod.RawDagEdge).empty;
    const total_edges = n * avg_deg;
    for (0..total_edges) |_| {
        const a = rand.uintLessThan(u32, n - 1);
        const span = @min(n - 1 - a, 1 + rand.uintLessThan(u32, 32));
        const b = a + span;
        try edges.append(alloc, .{
            .u = perm[a],
            .v = perm[b],
            .cost = 1 + rand.uintLessThan(u32, 50),
        });
    }
    return dag_mod.CsrDag.build(alloc, n, edges.items);
}

export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);

    for (0..4) |round| {
        fba.reset();
        const alloc = fba.allocator();
        const seed: u64 = 0x517cc1b727220a95 ^ (@as(u64, round) *% 0x9e3779b97f4a7c15);

        const d1 = buildLayeredBuildDag(alloc, seed, 24, 16) catch unreachable;
        const r1 = dag_mod.solveAndVerify(alloc, &d1) catch unreachable;
        mixU64(&hasher, r1.sink_paths_mod);
        mixU64(&hasher, r1.sink_paths_wrap);
        mixU64(&hasher, r1.critical_path);
        mixU64(&hasher, r1.order_hash);

        const d2 = buildDiamondChainDag(alloc, seed + 17, 64) catch unreachable;
        const r2 = dag_mod.solveAndVerify(alloc, &d2) catch unreachable;
        mixU64(&hasher, r2.sink_paths_mod);
        mixU64(&hasher, r2.critical_path);
        mixU64(&hasher, r2.order_hash);

        const d3 = buildSparseRandomDag(alloc, seed + 99, 512, 4) catch unreachable;
        const r3 = dag_mod.solveAndVerify(alloc, &d3) catch unreachable;
        mixU64(&hasher, r3.sink_paths_mod);
        mixU64(&hasher, r3.sink_paths_wrap);
        mixU64(&hasher, r3.critical_path);
        mixU64(&hasher, r3.order_hash);
    }

    return hasher.final();
}
