const std = @import("std");

pub const Edge = struct {
    u: u32,
    v: u32,
};

pub const AdjEntry = struct {
    to: u32,
    edge_id: u32,
};

pub const Graph = struct {
    n: u32,
    edges: std.ArrayListUnmanaged(Edge) = .empty,
    head: []u32,
    adj: []AdjEntry,

    pub fn build(alloc: std.mem.Allocator, n: u32, edge_list: []const Edge) !Graph {
        var edges: std.ArrayListUnmanaged(Edge) = .empty;
        try edges.ensureTotalCapacity(alloc, edge_list.len);
        for (edge_list) |e| {
            try edges.append(alloc, e);
        }

        const deg = try alloc.alloc(u32, n);
        @memset(deg, 0);
        for (edges.items) |e| {
            if (e.u != e.v) {
                deg[e.u] += 1;
                deg[e.v] += 1;
            }
        }

        const head = try alloc.alloc(u32, n + 1);
        head[0] = 0;
        for (0..n) |i| {
            head[i + 1] = head[i] + deg[i];
        }

        const adj = try alloc.alloc(AdjEntry, head[n]);
        const cursor = try alloc.alloc(u32, n);
        @memcpy(cursor, head[0..n]);

        for (edges.items, 0..) |e, eid| {
            if (e.u != e.v) {
                const pos_u = cursor[e.u];
                cursor[e.u] += 1;
                adj[pos_u] = .{ .to = e.v, .edge_id = @intCast(eid) };

                const pos_v = cursor[e.v];
                cursor[e.v] += 1;
                adj[pos_v] = .{ .to = e.u, .edge_id = @intCast(eid) };
            }
        }

        return .{
            .n = n,
            .edges = edges,
            .head = head,
            .adj = adj,
        };
    }

    pub fn neighbors(self: *const Graph, u: u32) []const AdjEntry {
        return self.adj[self.head[u]..self.head[u + 1]];
    }
};

pub fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

pub fn generateClusteredBiconnectedGraph(
    alloc: std.mem.Allocator,
    num_clusters: u32,
    cluster_size: u32,
    seed: u64,
) !Graph {
    var rng = seed;
    const n = num_clusters * cluster_size;
    var edges: std.ArrayListUnmanaged(Edge) = .empty;

    for (0..num_clusters) |c_idx| {
        const base: u32 = @intCast(c_idx * cluster_size);
        // Base cycle inside cluster so it's 2-connected
        for (0..cluster_size) |i| {
            const u = base + @as(u32, @intCast(i));
            const v = base + @as(u32, @intCast((i + 1) % cluster_size));
            try edges.append(alloc, .{ .u = u, .v = v });
        }
        // Extra random chords inside cluster
        const chords = cluster_size + 2;
        for (0..chords) |_| {
            const a = @as(u32, @intCast(splitmix64(&rng) % cluster_size));
            const b = @as(u32, @intCast(splitmix64(&rng) % cluster_size));
            if (a != b) {
                try edges.append(alloc, .{ .u = base + a, .v = base + b });
            }
        }
    }

    // Connect clusters in a tree + occasional cross-cycle via either bridge edges or shared cut vertices
    for (1..num_clusters) |c_idx| {
        const parent_c = @as(u32, @intCast(splitmix64(&rng) % c_idx));
        const u_off = @as(u32, @intCast(splitmix64(&rng) % cluster_size));
        const v_off = @as(u32, @intCast(splitmix64(&rng) % cluster_size));
        const u = parent_c * cluster_size + u_off;
        const v = @as(u32, @intCast(c_idx)) * cluster_size + v_off;
        try edges.append(alloc, .{ .u = u, .v = v });

        // Every 3rd link adds a second edge to create a larger 2-edge-connected mega-block with cut vertex
        if ((c_idx % 3) == 0 and c_idx >= 2) {
            const w_off = @as(u32, @intCast(splitmix64(&rng) % cluster_size));
            const w = @as(u32, @intCast(c_idx)) * cluster_size + w_off;
            try edges.append(alloc, .{ .u = u, .v = w });
        }
    }

    // Add a couple of global shortcut bridges/cycles between distant clusters
    if (num_clusters >= 6) {
        const a = 0 * cluster_size + 1;
        const b = (num_clusters / 2) * cluster_size + 1;
        try edges.append(alloc, .{ .u = a, .v = b });
    }

    return Graph.build(alloc, n, edges.items);
}
