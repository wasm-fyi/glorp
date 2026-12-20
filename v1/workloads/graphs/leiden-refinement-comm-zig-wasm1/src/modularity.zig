const std = @import("std");
const graph = @import("graph.zig");
const WeightedGraph = graph.WeightedGraph;

const Vec4f = @Vector(4, f32);

/// Compute Newman-Girvan Modularity Q(gamma) of partition `comm[0..g.n]`.
pub fn computeModularity(g: *const WeightedGraph, comm: []const u32, gamma: f64, alloc: std.mem.Allocator) f64 {
    if (g.two_m <= 0.0) return 0.0;
    var max_c: u32 = 0;
    for (comm) |c| {
        if (c > max_c) max_c = c;
    }
    const nc = @as(usize, max_c) + 1;
    var tot_deg = alloc.alloc(f64, nc) catch unreachable;
    var in_w = alloc.alloc(f64, nc) catch unreachable;
    @memset(tot_deg, 0.0);
    @memset(in_w, 0.0);

    for (0..g.n) |u| {
        const cu = comm[u];
        tot_deg[cu] += g.strength[u];
        in_w[cu] += 2.0 * g.self_loops[u];
        for (g.offsets[u]..g.offsets[u + 1]) |ei| {
            const v = g.neighbors[ei];
            if (comm[v] == cu) {
                in_w[cu] += g.weights[ei];
            }
        }
    }

    var q: f64 = 0.0;
    for (0..nc) |c| {
        if (tot_deg[c] == 0.0) continue;
        const frac_in = in_w[c] / g.two_m;
        const frac_tot = tot_deg[c] / g.two_m;
        q += frac_in - gamma * (frac_tot * frac_tot);
    }
    return q;
}

/// SIMD128-accelerated summary norm over community degree profile.
pub fn simdCommunityProfileHash(comm_deg_f32: []const f32, nc: usize) u64 {
    var acc: Vec4f = @splat(0.0);
    var i: usize = 0;
    while (i + 4 <= nc) : (i += 4) {
        const v: Vec4f = comm_deg_f32[i..][0..4].*;
        acc += v * v;
    }
    var sum: f32 = @reduce(.Add, acc);
    while (i < nc) : (i += 1) {
        sum += comm_deg_f32[i] * comm_deg_f32[i];
    }
    const q: i64 = @intFromFloat(@round(sum * 100.0));
    return @bitCast(q);
}

/// Verify Leiden's core guarantee: EVERY community induces a single connected subgraph!
pub fn verifyAllCommunitiesConnected(g: *const WeightedGraph, comm: []const u32, alloc: std.mem.Allocator) bool {
    var max_c: u32 = 0;
    for (comm) |c| {
        if (c > max_c) max_c = c;
    }
    const nc = @as(usize, max_c) + 1;

    var c_size = alloc.alloc(u32, nc) catch unreachable;
    var c_seed = alloc.alloc(u32, nc) catch unreachable;
    @memset(c_size, 0);
    @memset(c_seed, std.math.maxInt(u32));

    for (0..g.n) |u| {
        const c = comm[u];
        c_size[c] += 1;
        if (c_seed[c] == std.math.maxInt(u32)) c_seed[c] = @intCast(u);
    }

    var vis = alloc.alloc(u8, g.n) catch unreachable;
    @memset(vis, 0);
    var queue = alloc.alloc(u32, g.n) catch unreachable;

    for (0..nc) |c| {
        if (c_size[c] <= 1) continue;
        const start_u = c_seed[c];
        var head: usize = 0;
        var tail: usize = 0;
        vis[start_u] = 1;
        queue[tail] = start_u;
        tail += 1;

        while (head < tail) {
            const u = queue[head];
            head += 1;
            for (g.offsets[u]..g.offsets[u + 1]) |ei| {
                const v = g.neighbors[ei];
                if (comm[v] == @as(u32, @intCast(c)) and vis[v] == 0) {
                    vis[v] = 1;
                    queue[tail] = v;
                    tail += 1;
                }
            }
        }
        if (tail != c_size[c]) {
            return false;
        }
    }
    return true;
}
