const std = @import("std");
const graph = @import("graph.zig");

const Edge = graph.Edge;
const Graph = graph.Graph;

pub const Instance = struct {
    g: Graph,
    terminals: []u16,
    brute_force_check: bool,
};

const Rng = struct {
    s: u64,

    fn next(self: *Rng) u64 {
        self.s +%= 0x9e3779b97f4a7c15;
        var z = self.s;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    fn range(self: *Rng, lo: u32, hi: u32) u32 {
        return lo + @as(u32, @intCast(self.next() % (hi - lo + 1)));
    }
};

fn buildGridMesh(
    alloc: std.mem.Allocator,
    rows: usize,
    cols: usize,
    seed: u64,
    terms_in: []const u16,
    bf: bool,
) !Instance {
    var rng = Rng{ .s = seed };
    var edges: std.ArrayList(Edge) = .empty;

    for (0..rows) |r| {
        for (0..cols) |c| {
            const u: u16 = @intCast(r * cols + c);
            if (c + 1 < cols) {
                try edges.append(alloc, .{ .u = u, .v = u + 1, .w = rng.range(8, 35) });
            }
            if (r + 1 < rows) {
                try edges.append(alloc, .{ .u = u, .v = @intCast((r + 1) * cols + c), .w = rng.range(10, 40) });
            }
            if (r + 1 < rows and c + 1 < cols and ((r + c) & 1) == 0) {
                try edges.append(alloc, .{ .u = u, .v = @intCast((r + 1) * cols + c + 1), .w = rng.range(12, 48) });
            }
        }
    }

    const terms = try alloc.dupe(u16, terms_in);
    const g = try Graph.init(alloc, rows * cols, edges.items);
    return Instance{
        .g = g,
        .terminals = terms,
        .brute_force_check = bf,
    };
}

fn buildHierarchicalBackbone(alloc: std.mem.Allocator, seed: u64) !Instance {
    // 36 nodes: 6 core routers (0..5), 12 agg switches (6..17), 18 edge racks (18..35)
    var rng = Rng{ .s = seed };
    var edges: std.ArrayList(Edge) = .empty;

    // Core ring + chords
    for (0..6) |i| {
        try edges.append(alloc, .{ .u = @intCast(i), .v = @intCast((i + 1) % 6), .w = rng.range(15, 30) });
        if (i < 3) {
            try edges.append(alloc, .{ .u = @intCast(i), .v = @intCast(i + 3), .w = rng.range(22, 45) });
        }
    }
    // Agg to Core + intra-agg links
    for (0..12) |a| {
        const node: u16 = @intCast(6 + a);
        const c1: u16 = @intCast(a / 2);
        const c2: u16 = @intCast((a / 2 + 1) % 6);
        try edges.append(alloc, .{ .u = node, .v = c1, .w = rng.range(10, 26) });
        try edges.append(alloc, .{ .u = node, .v = c2, .w = rng.range(18, 36) });
        if ((a & 1) == 0) {
            try edges.append(alloc, .{ .u = node, .v = node + 1, .w = rng.range(9, 20) });
        }
    }
    // Edge racks to Agg + lateral shortcuts
    for (0..18) |e| {
        const node: u16 = @intCast(18 + e);
        const a1: u16 = @intCast(6 + (e * 2) / 3);
        const a2: u16 = @intCast(6 + ((e * 2) / 3 + 1) % 12);
        try edges.append(alloc, .{ .u = node, .v = a1, .w = rng.range(6, 22) });
        try edges.append(alloc, .{ .u = node, .v = a2, .w = rng.range(14, 34) });
        if (e + 1 < 18 and (e % 3) != 2) {
            try edges.append(alloc, .{ .u = node, .v = node + 1, .w = rng.range(11, 28) });
        }
    }

    const terms_arr = [_]u16{ 18, 20, 22, 24, 26, 28, 30, 32, 34, 35 };
    const terms = try alloc.dupe(u16, &terms_arr);
    const g = try Graph.init(alloc, 36, edges.items);
    return Instance{
        .g = g,
        .terminals = terms,
        .brute_force_check = false,
    };
}

fn buildSparseClusterGraph(alloc: std.mem.Allocator, n: usize, seed: u64) !Instance {
    var rng = Rng{ .s = seed };
    var edges: std.ArrayList(Edge) = .empty;

    // Spanning backbone ensures full connectivity
    for (1..n) |v| {
        const p = rng.range(0, @intCast(v - 1));
        try edges.append(alloc, .{ .u = @intCast(p), .v = @intCast(v), .w = rng.range(15, 65) });
    }
    // Cluster shortcuts + cross-cluster bridges
    for (0..n) |u| {
        for (1..4) |step| {
            const v = (u + step) % n;
            if (u < v) {
                try edges.append(alloc, .{ .u = @intCast(u), .v = @intCast(v), .w = rng.range(10, 55) });
            }
        }
        const jump = (u * 7 + 13) % n;
        if (u != jump) {
            const a: u16 = @intCast(@min(u, jump));
            const b: u16 = @intCast(@max(u, jump));
            try edges.append(alloc, .{ .u = a, .v = b, .w = rng.range(18, 70) });
        }
    }

    const terms_arr = [_]u16{ 1, 5, 9, 13, 17, 21, 25, 29, 34, 39 };
    const terms = try alloc.dupe(u16, &terms_arr);
    const g = try Graph.init(alloc, n, edges.items);
    return Instance{
        .g = g,
        .terminals = terms,
        .brute_force_check = false,
    };
}

pub fn buildSuite(alloc: std.mem.Allocator) ![4]Instance {
    // 1. Exact brute-force sanity instance: 2x5 grid (n=10, k=4)
    const t0 = [_]u16{ 0, 4, 6, 9 };
    const inst0 = try buildGridMesh(alloc, 2, 5, 0x1111222233334444, &t0, true);

    // 2. 4x7 weighted mesh with k=10 terminals (n=28, k=10)
    const t1 = [_]u16{ 0, 3, 6, 8, 12, 15, 19, 21, 24, 27 };
    const inst1 = try buildGridMesh(alloc, 4, 7, 0x5555666677778888, &t1, false);

    // 3. 36-node 3-tier datacenter topology with k=10 edge terminals
    const inst2 = try buildHierarchicalBackbone(alloc, 0x9999AAAABBBBCCCC);

    // 4. 42-node sparse multi-cluster graph with k=10 terminals
    const inst3 = try buildSparseClusterGraph(alloc, 42, 0xDDDDEEEEFFFF0001);

    return .{ inst0, inst1, inst2, inst3 };
}
