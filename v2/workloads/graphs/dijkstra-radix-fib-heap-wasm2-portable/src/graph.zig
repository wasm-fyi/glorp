const std = @import("std");

pub const RawEdge = struct {
    u: u32,
    v: u32,
    w: u64,
};

pub const CsrGraph = struct {
    n: u32,
    source: u32,
    offsets: []u32,
    targets: []u32,
    weights: []u64,

    pub fn build(alloc: std.mem.Allocator, n: u32, source: u32, edges: []const RawEdge) !CsrGraph {
        const offsets = try alloc.alloc(u32, n + 1);
        @memset(offsets, 0);
        for (edges) |e| {
            offsets[e.u + 1] += 1;
        }
        for (0..n) |u| {
            offsets[u + 1] += offsets[u];
        }

        const targets = try alloc.alloc(u32, edges.len);
        const weights = try alloc.alloc(u64, edges.len);
        const cursor = try alloc.alloc(u32, n + 1);
        @memcpy(cursor, offsets);

        for (edges) |e| {
            const idx = cursor[e.u];
            cursor[e.u] = idx + 1;
            targets[idx] = e.v;
            weights[idx] = e.w;
        }

        return .{
            .n = n,
            .source = source,
            .offsets = offsets,
            .targets = targets,
            .weights = weights,
        };
    }
};

pub fn genRoadGridWithHighways(
    alloc: std.mem.Allocator,
    rows: u32,
    cols: u32,
    seed: u64,
) !CsrGraph {
    const n = rows * cols;
    var rng = std.Random.SplitMix64.init(seed);
    var edges: std.ArrayListUnmanaged(RawEdge) = .empty;
    try edges.ensureTotalCapacity(alloc, n * 6);

    for (0..rows) |r_u| {
        const r: u32 = @intCast(r_u);
        for (0..cols) |c_u| {
            const c: u32 = @intCast(c_u);
            const u = r * cols + c;
            if (c + 1 < cols) {
                const w = 10 + (rng.next() % 90);
                try edges.append(alloc, .{ .u = u, .v = u + 1, .w = w });
                try edges.append(alloc, .{ .u = u + 1, .v = u, .w = w + (rng.next() % 5) });
            }
            if (r + 1 < rows) {
                const w = 12 + (rng.next() % 85);
                const v = (r + 1) * cols + c;
                try edges.append(alloc, .{ .u = u, .v = v, .w = w });
                try edges.append(alloc, .{ .u = v, .v = u, .w = w + (rng.next() % 5) });
            }
            // Arterial diagonal/highway shortcuts every 4th intersection
            if ((r % 4 == 0) and (c % 4 == 0) and (r + 4 < rows) and (c + 4 < cols)) {
                const v = (r + 4) * cols + (c + 4);
                const hw_w = 45 + (rng.next() % 40);
                try edges.append(alloc, .{ .u = u, .v = v, .w = hw_w });
            }
        }
    }
    return CsrGraph.build(alloc, n, 0, edges.items);
}

pub fn genSparseRoadNetwork(
    alloc: std.mem.Allocator,
    n: u32,
    avg_deg: u32,
    seed: u64,
) !CsrGraph {
    var rng = std.Random.SplitMix64.init(seed);
    var edges: std.ArrayListUnmanaged(RawEdge) = .empty;
    try edges.ensureTotalCapacity(alloc, n * (avg_deg + 1));

    // Spanning backbone
    for (0..n - 1) |i_u| {
        const i: u32 = @intCast(i_u);
        const w = 5 + (rng.next() % 200);
        try edges.append(alloc, .{ .u = i, .v = i + 1, .w = w });
    }
    // Local + regional road links
    for (0..n) |u_u| {
        const u: u32 = @intCast(u_u);
        for (0..avg_deg) |_| {
            const span: u32 = if ((rng.next() & 7) == 0) n else 48;
            const offset: u32 = @intCast(rng.next() % span);
            const v: u32 = (u + 1 + offset) % n;
            if (v != u) {
                const w = 1 + (rng.next() % 10000);
                try edges.append(alloc, .{ .u = u, .v = v, .w = w });
            }
        }
    }
    return CsrGraph.build(alloc, n, 0, edges.items);
}
