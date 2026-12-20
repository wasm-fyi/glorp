const std = @import("std");
const graph = @import("graph.zig");
const dw = @import("dreyfus_wagner.zig");

const Graph = graph.Graph;
const Edge = graph.Edge;
const INF_W = graph.INF_W;

fn findRoot(parent: []u16, x_in: u16) u16 {
    var x = x_in;
    while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
    }
    return x;
}

pub fn verifySteinerTree(
    alloc: std.mem.Allocator,
    g: Graph,
    terminals: []const u16,
    res: dw.SteinerResult,
) !bool {
    const n = g.n;
    const parent = try alloc.alloc(u16, n);
    for (0..n) |i| parent[i] = @intCast(i);

    var sum_w: u64 = 0;
    for (res.tree_edges) |e| {
        const gw = g.weight(e.u, e.v);
        if (gw >= INF_W or gw != e.w) return false;
        const ru = findRoot(parent, e.u);
        const rv = findRoot(parent, e.v);
        if (ru == rv) return false; // cycle detected
        parent[ru] = rv;
        sum_w += e.w;
    }

    if (sum_w != res.opt_weight) return false;

    if (terminals.len > 0) {
        const r0 = findRoot(parent, terminals[0]);
        for (terminals[1..]) |t| {
            if (findRoot(parent, t) != r0) return false;
        }
    }
    return true;
}

/// Exact brute-force Steiner tree oracle for small n <= 16:
/// enumerates every vertex subset containing all terminals and takes MST weight.
pub fn bruteForceSteinerWeight(
    alloc: std.mem.Allocator,
    g: Graph,
    terminals: []const u16,
) !u64 {
    const n = g.n;
    var term_mask: u32 = 0;
    for (terminals) |t| {
        term_mask |= @as(u32, 1) << @intCast(t);
    }

    const sorted_edges = try alloc.alloc(Edge, g.edges.len);
    @memcpy(sorted_edges, g.edges);
    std.sort.pdq(Edge, sorted_edges, {}, struct {
        fn cmp(_: void, a: Edge, b: Edge) bool {
            return a.w < b.w;
        }
    }.cmp);

    const parent = try alloc.alloc(u16, n);
    var best: u64 = std.math.maxInt(u64);
    const total_masks: u32 = @as(u32, 1) << @intCast(n);

    var mask: u32 = term_mask;
    while (mask < total_masks) : (mask += 1) {
        if ((mask & term_mask) != term_mask) continue;
        const target_nodes = @popCount(mask);
        for (0..n) |i| parent[i] = @intCast(i);

        var edges_used: u32 = 0;
        var w_sum: u64 = 0;
        for (sorted_edges) |e| {
            const bu = @as(u32, 1) << @intCast(e.u);
            const bv = @as(u32, 1) << @intCast(e.v);
            if ((mask & bu) == 0 or (mask & bv) == 0) continue;
            const ru = findRoot(parent, e.u);
            const rv = findRoot(parent, e.v);
            if (ru != rv) {
                parent[ru] = rv;
                w_sum += e.w;
                edges_used += 1;
                if (w_sum >= best) break;
            }
        }
        if (edges_used + 1 == target_nodes and w_sum < best) {
            best = w_sum;
        }
    }
    return best;
}
