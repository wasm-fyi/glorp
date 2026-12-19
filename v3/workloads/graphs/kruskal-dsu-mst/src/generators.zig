const std = @import("std");
const mst = @import("mst.zig");

pub const Instance = struct {
    n: u32,
    edges: []mst.WeightedEdge,
    cross_check: bool,
};

pub fn genGridChords(alloc: std.mem.Allocator, seed: u64, rows: u32, cols: u32) !Instance {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    const n = rows * cols;
    var list = std.ArrayList(mst.WeightedEdge).empty;
    var id: u32 = 0;
    for (0..rows) |r| {
        for (0..cols) |c| {
            const u: u32 = @intCast(r * cols + c);
            if (c + 1 < cols) {
                try list.append(alloc, .{ .u = u, .v = u + 1, .w = 10 + rand.uintLessThan(u32, 900), .id = id });
                id += 1;
            }
            if (r + 1 < rows) {
                try list.append(alloc, .{ .u = u, .v = u + cols, .w = 10 + rand.uintLessThan(u32, 900), .id = id });
                id += 1;
            }
            if (r + 1 < rows and c + 1 < cols) {
                try list.append(alloc, .{ .u = u, .v = u + cols + 1, .w = 150 + rand.uintLessThan(u32, 1400), .id = id });
                id += 1;
            }
        }
    }
    return .{ .n = n, .edges = list.items, .cross_check = true };
}

pub fn genClusterForest(alloc: std.mem.Allocator, seed: u64, clusters: u32, cluster_size: u32) !Instance {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    const n = clusters * cluster_size;
    var list = std.ArrayList(mst.WeightedEdge).empty;
    var id: u32 = 0;
    for (0..clusters) |cl| {
        const base: u32 = @intCast(cl * cluster_size);
        for (0..cluster_size) |i| {
            const u = base + @as(u32, @intCast(i));
            for (0..4) |_| {
                const v = base + rand.uintLessThan(u32, cluster_size);
                if (u != v) {
                    try list.append(alloc, .{ .u = u, .v = v, .w = 1 + rand.uintLessThan(u32, 50000), .id = id });
                    id += 1;
                }
            }
        }
    }
    return .{ .n = n, .edges = list.items, .cross_check = false };
}

pub fn genHeavyTieExpander(alloc: std.mem.Allocator, seed: u64, n: u32, deg: u32) !Instance {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    var list = std.ArrayList(mst.WeightedEdge).empty;
    var id: u32 = 0;
    for (0..n) |u_i| {
        const u: u32 = @intCast(u_i);
        for (0..deg) |_| {
            const v = rand.uintLessThan(u32, n);
            if (u != v) {
                const bucket_w: u32 = (1 + rand.uintLessThan(u32, 16)) * 64;
                try list.append(alloc, .{ .u = u, .v = v, .w = bucket_w, .id = id });
                id += 1;
            }
        }
    }
    return .{ .n = n, .edges = list.items, .cross_check = true };
}

pub fn genWideWeightSparse(alloc: std.mem.Allocator, seed: u64, n: u32, m: u32) !Instance {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    var list = std.ArrayList(mst.WeightedEdge).empty;
    var id: u32 = 0;
    // Guarantee backbone plus random wide 32-bit weighted chords
    for (0..n - 1) |i| {
        const u: u32 = @intCast(i);
        try list.append(alloc, .{ .u = u, .v = u + 1, .w = 100000 + rand.uintLessThan(u32, 1 << 22), .id = id });
        id += 1;
    }
    for (0..m) |_| {
        const u = rand.uintLessThan(u32, n);
        const v = rand.uintLessThan(u32, n);
        if (u != v) {
            try list.append(alloc, .{ .u = u, .v = v, .w = rand.int(u32) & 0x3FFF_FFFF, .id = id });
            id += 1;
        }
    }
    return .{ .n = n, .edges = list.items, .cross_check = false };
}
